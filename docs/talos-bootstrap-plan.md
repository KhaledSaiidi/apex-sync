# Selectable Kind and Talos bootstrap

## Outcome

`cluster_type: kind` keeps the current Kind cluster and platform bootstrap. `cluster_type: talos` provisions libvirt VMs, PXE-boots them into Talos maintenance mode, and runs an additional Ansible play to install Talos and bootstrap Kubernetes. Both paths use Apex-Sync's Cilium, Argo CD, and GitOps stack.

The selector applies to a deployment. Changing it on a deployment that already owns a cluster must stop before any replacement or deletion. Validate Talos with separate Terraform state, artifact paths, and an isolated test host before making it available through remote deployment automation.

The source links below assume `apex-sync` and `OpenStack-Talos-Control` are sibling checkouts. The reference revision in OpenStack-Talos-Control is `ae66376e34eec1195e80d0ee74c0a60759574504`.

| Iteration | Outcome |
| --- | --- |
| 1 | Cluster selector and zero-replacement upgrade for existing Kind state |
| 2 | Reusable libvirt module with VMs reachable in Talos maintenance mode |
| 3 | Talos Ansible play that can resume installation and produce a kubeconfig |
| 4 | Cilium and Argo CD bootstrap working on Talos |
| 5 | Public gateway, storage, and OIDC parity |
| 6 | Local and remote operations, failure testing, and rollout |

## Iteration 1 — Add the selector and preserve Kind state

1. Add the flat YAML input `cluster_type` to `override-config/ansible.yaml`. The checked-in configuration selects Talos and includes Kind as a commented alternative. Add a Terraform string variable with default `kind` and validation for `kind` and `talos`. Keep the setting in the current config-loading path so existing `.env.bootstrap` files and YAML continue to work.
2. Make `module.kind` conditional and add an explicit Terraform `moved` block from `module.kind` to `module.kind[0]`. Keep the existing provider pin, node image, kubeconfig filenames, API certificate SANs, and shared bootstrap dependencies. Keep `talos` unavailable for deployment until the VM module and Talos play are wired together in iteration 3.
3. Add a backend-change check to the normal bootstrap entry point. Inspect the existing state for a cluster from the other backend and fail before apply. Use the historical Kind state address as well as the new one to identify an existing Kind deployment. Check and apply the same saved plan under the existing operation lock. Store the plan in a private temp location and keep its JSON out of logs. Keep explicit destroy as its own operation.

The default topology is three control planes and three workers for both backends.
Set Kind counts in `override-config/ansible.yaml` and Talos counts in
`override-config/talos.yaml`. Bootstrap must reject a plan that replaces an
existing Kind cluster when its topology changes.

**Done when** a missing selector and explicit `kind` produce the same cluster plan, bad values fail clearly, and a plan against representative existing Kind state reports the address move with zero cluster creates, replacements, or deletes. Test that selecting Talos against that state exits before apply. Use isolated state and a test cluster for these checks.

[Apex-Sync inputs](../override-config/ansible.yaml) · [Terraform stack](../terraform/stack/main/main.tf) · [Kind module](../terraform/modules/kind/main.tf) · [Bootstrap entry point](../scripts/bootstrap.sh) · [Terraform module address moves](https://developer.hashicorp.com/terraform/language/modules/develop/refactoring)

## Iteration 2 — Port libvirt VMs and PXE boot

1. Create `terraform/modules/talos_libvirt` by adapting the source libvirt resources and provider constraints. Reuse the storage pool, QCOW2 root and optional data disks, Q35 domains, OVMF firmware and NVRAM, and MAC/IP allocation. Keep the first topology on libvirt NAT. Define flat Talos inputs in `override-config/talos.yaml` for versions, node counts and sizing, storage, and network settings. Pin and test the libvirt provider against the source resource schema.
2. Port the dnsmasq DHCP/TFTP configuration, UEFI-to-iPXE chain, and Talos kernel/initramfs staging. Pin matching boot assets, installer image, and `talosctl` versions, and check them against the chosen Kubernetes version. Verify boot asset integrity and scope staged files to the deployment. Patch the source XSLT to prefer the root disk with PXE as the fallback for a blank disk. Keep the source's firmware and NIC handling where it works with that order.
3. Scope domain names, network, MAC allocation, pool, NVRAM, and PXE directories to the deployment. Validate unique addresses and avoid overlap between static leases, the dynamic DHCP range, the bridge, and planned load-balancer IPs. Return ordered control-plane and worker metadata with names, IPs, MACs, and root disk identity. Keep the module focused on host resources and leave machine configuration to Ansible.

**Done when** an isolated module fixture provisions one control-plane VM and one worker, both get their intended leases, and both answer the Talos maintenance API on port `50000`. Verify PXE on blank disks and check that an unchanged plan leaves the domains and disks in place. The installed-disk reboot test follows in iteration 3.

[Source libvirt, PXE, and disks](../../OpenStack-Talos-Control/terraform/talos-cluster-bootstrap/talos-k8s-infra.tf) · [Source IP and inventory logic](../../OpenStack-Talos-Control/terraform/talos-cluster-bootstrap/locals.tf) · [Source node outputs](../../OpenStack-Talos-Control/terraform/talos-cluster-bootstrap/outputs.tf) · [Source firmware helper](../../OpenStack-Talos-Control/scripts/detect_ovmf_bridge.sh) · [Source boot-order XSLT](../../OpenStack-Talos-Control/terraform/talos-cluster-bootstrap/templates/uefi-bootorder.xsl) · [Talos PXE guidance](https://docs.siderolabs.com/talos/v1.10/platform-specific-installations/bare-metal-platforms/pxe)

## Iteration 3 — Port the Talos bootstrap play and make retries safe

1. Wire the Talos module into the root stack and pass its metadata through the existing Terraform-to-Ansible vars template. Add a Talos-only localhost play before the existing platform play. Make the shared play depend on a usable kubeconfig at the configured path. Make the Talos play runnable by itself for isolated bring-up tests until Cilium is wired in iteration 4. Use a separate Talos artifact directory and keep the control-plane and worker configuration, `talosconfig`, cluster secrets, and admin kubeconfigs private.
2. **Configure cluster.** Port the source `configure-cluster` role. Generate cluster secrets once and render machine configs with those same secrets when inputs change. Treat missing secrets on an installed deployment as a recovery case. Verify the intended root disk identity before installing, remove the unconditional `wipe: true`, and pin the installer image. Disable Talos's default CNI and kube-proxy and enable KubePrism in the initial config so Cilium can take over in iteration 4.
3. **Apply control-plane and worker configs.** Port `apply-config` and `add-workers`. Probe per-node state. Use maintenance-mode apply only for a known fresh VM with the expected disk. Verify that the node comes back on the authenticated Talos API after installation. Skip an already installed node with the expected config. Stop on ambiguous state or a credentials mismatch. Keep destructive reinstall and upgrades outside the normal retry path.
4. **Bootstrap etcd and publish kubeconfig.** Port `bootstrap-cluster`. Set up a private Kubernetes API listener on the libvirt host using HAProxy TCP passthrough to the control-plane VM IPs. Reserve its address outside the lease pool and put the private endpoint and intended public DNS name in the API server certificate SANs. Use direct control-plane IPs for `talosctl` and target the designated first control-plane VM for etcd bootstrap. Bootstrap only on a confirmed uninitialized cluster. On a timeout or lost response, check etcd and API state before issuing another bootstrap request. Verify access to the Kubernetes API and atomically publish the kubeconfig. Check worker registration here, then wait for `Ready` after Cilium is installed.

**Done when** the Talos play produces a usable kubeconfig from blank VMs, installed nodes boot from disk after restart, and interruptions during install and immediately after etcd bootstrap can be resumed with the same cluster identity, secrets, and disks. A second run skips installation and etcd bootstrap. Until iteration 4 passes, use this path for isolated Talos testing.

[Source play and ordering](../../OpenStack-Talos-Control/ansible/roles/k8s-talos/site.yaml) · [Configure cluster](../../OpenStack-Talos-Control/ansible/roles/k8s-talos/configure-cluster/tasks/main.yaml) · [Apply control-plane config](../../OpenStack-Talos-Control/ansible/roles/k8s-talos/apply-config/tasks/main.yaml) · [Bootstrap etcd and fetch kubeconfig](../../OpenStack-Talos-Control/ansible/roles/k8s-talos/bootstrap-cluster/tasks/main.yaml) · [Add workers](../../OpenStack-Talos-Control/ansible/roles/k8s-talos/add-workers/tasks/main.yaml) · [Apex-Sync Ansible vars](../terraform/modules/bootstrap_ansible/templates/ansible_vars.tpl) · [Talos machine configuration](https://docs.siderolabs.com/talos/v1.10/reference/configuration/v1alpha1/config)

## Iteration 4 — Run the existing Cilium and Argo CD bootstrap on Talos

1. Branch the Cilium bootstrap settings by backend. For Talos, use KubePrism on `localhost:7445`, bypass the current Kind node-name probe, and set the cgroup mount and capabilities required by the pinned Cilium chart. Check CoreDNS resolution with the Talos host-DNS and Cilium routing settings. Keep the existing Kind settings.
2. Carry the same effective Cilium values through Terraform, the Ansible Helm install, the Argo CD root Application, and the Cilium child Application. Compare the bootstrap and GitOps manifests before sync so reconciliation preserves the settings that brought the cluster up.
3. Continue with the existing Argo CD install, bootstrap secret creation, and root Application. Reuse the four source Talos roles from iteration 3. Apex-Sync's Cilium and Argo CD roles cover the work handled by the source repo's Calico and Flux roles.

**Done when** the Talos nodes and CoreDNS are ready, pod-to-service traffic works, Argo CD starts, and the root Application can reconcile Cilium without changing its effective networking settings. Render and check the Kind and Talos profiles separately. Repeat the Kind bootstrap smoke test.

[Apex-Sync Cilium install](../ansible/roles/cilium_install/tasks/install.yml) · [Root Application template](../terraform/modules/argocd/templates/argocd_root_app.tpl) · [Cilium Application](../gitops/argo-apps/base/bootstrap/cilium.yaml) · [Kind Cilium values](../gitops/apps/cilium/values.yaml) · [Talos Cilium values](../gitops/apps/cilium-talos/values.yaml) · [Cilium on Talos](https://docs.cilium.io/en/stable/installation/k8s-install-talos-linux/)

## Iteration 5 — Adapt gateway, storage, and OIDC for Talos

1. Extend the API proxy role to use VM IPs supplied by Terraform in Talos mode. Keep Docker discovery in Kind mode. Derive the kubeconfig cluster key from the selected context before rewriting its public server address. Verify the public TLS name against the API certificate and keep the credential-free OIDC artifact at the existing workflow path.
2. Render the public HAProxy gateway backends from the Talos VM IPs and existing Istio NodePorts. Select a Talos MetalLB address pool reachable on the VM network and reserve it outside the DHCP allocation. Validate OpenEBS against Talos's writable host path and ensure PVC data survives pod and VM restarts. Configure an explicit Talos data mount if the selected storage layout needs one.
3. Keep the current Kind OIDC hook on the Kind path. Render shared OIDC RBAC on Talos and apply the API-server authentication settings through version-appropriate Talos machine configuration. Make this a separately retryable step after the Keycloak issuer is reachable. Verify discovery from the guest network and retain admin kubeconfig access throughout the change.

**Done when** an isolated Talos deployment serves a gateway route, provisions and remounts a PVC, and accepts remote API access with both the admin kubeconfig and a Keycloak user. On a three-control-plane deployment, verify API access continues with one control-plane VM unavailable.

[API proxy and kubeconfig generation](../ansible/roles/kubernetes_api_proxy/tasks/main.yml) · [Public HAProxy](../scripts/haproxy-public-gateway.cfg) · [MetalLB pool](../gitops/apps/metallb/metallb-pool.yaml) · [OpenEBS hostpath setup](../gitops/apps/openebs/scripts/setup-hostpath.sh) · [Kind OIDC hook](../gitops/apps/kubernetes-api-oidc/oidc-enable-hook.yaml) · [Talos OIDC activation](../ansible/playbooks/enable-talos-oidc.yml) · [Talos authentication configuration](https://docs.siderolabs.com/talos/v1.15/reference/configuration/kubernetes/kubeauthenticationconfig)

## Iteration 6 — Finish local and remote operations and rollout

1. Use the same backend selection and kubeconfig path in bootstrap, destroy, and remote verification. Run Docker checks for Kind. For Talos, check KVM/libvirt access, OVMF availability, PXE directory permissions, host capacity, and pinned `talosctl`. Use the existing Apex-Sync wrappers as entry points and borrow the source's preflight and output-summary patterns.
2. Use the configured backend for automatic bootstrap and allow manual selection. Select Talos in the checked-in configuration and retain Kind as the fallback for a missing selector. Both backends use the configured domain, wildcard DNS, gateway and hosted zone. Validate the lab in an isolated environment. Verify the OIDC artifact is published only from a successful run and that logs and artifacts exclude Talos secrets and admin kubeconfigs. Ensure an authorized Talos destroy removes only that deployment's managed VMs, disks, network, and per-deployment PXE files.
3. Complete the regression matrix and document backend selection, host prerequisites, recovery artifacts, and the supported migration path. Require an explicit migration with backup, authorized teardown and restore before switching an occupied deployment.

| Check | Pass condition |
| --- | --- |
| Existing Kind | Missing selector still works. Upgrade plan preserves the cluster. Local and remote smoke tests pass. |
| Fresh Talos | Blank disks PXE-boot, install, and reboot from disk. Test the one-control-plane, one-worker override, then the default three control planes and three workers. |
| Talos retry | Interrupt during a node install and after etcd bootstrap. Reapply with the same cluster identity and disks. Confirm an unavailable or untrusted node fails safely. |
| Platform | Verify networking and DNS, Argo CD sync, gateway routes, PVCs, and remote OIDC. Check external API failover on the three-control-plane profile. |
| Lifecycle | Refuse an in-place backend flip. Verify destroy against isolated state with a neighboring libvirt deployment present. |

**Done when** both paths pass on isolated hosts and the operator instructions cover bootstrap, retry, and cleanup. Enable Talos on a standing deployment only after review of its plan, backend state, and DNS target.

[Apex-Sync bootstrap](../scripts/bootstrap.sh) · [Destroy](../scripts/destroy.sh) · [Remote verification](../scripts/ci-remote-bootstrap.sh) · [Bootstrap workflow](../.github/workflows/bootstrap.yml) · [Source Talos wrapper](../../OpenStack-Talos-Control/scripts/bootstrap-talos.sh) · [Host preflight](../scripts/lib/talos-host.sh) · [Workflow setup](../README.md#automated-bootstrap) · [Recovery and cleanup](../README.md#recovery-and-cleanup) · [Migration](../README.md#migrating-from-kind-to-talos)
