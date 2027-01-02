# Apex-Sync

`apex-sync` bootstraps a Kubernetes platform and hands steady-state management
to Argo CD.

The repo is organized around a short bootstrap phase and a longer GitOps phase:

1. Prepare Docker for Kind or libvirt and HAProxy for Talos.
2. Review the tracked baseline values in `override-config/`.
3. Create `.env.bootstrap` for sensitive bootstrap inputs.
4. Run `scripts/bootstrap.sh`.
5. Terraform provisions Kind or Talos and prepares the admin kubeconfig.
6. Terraform renders Argo CD and Ansible artifacts.
7. Ansible installs Cilium, installs Argo CD, creates bootstrap secrets, and
   applies the root Argo CD application.
8. Argo CD reconciles the platform from `gitops/`.
9. Argo CD Config Management Plugins render environment-specific values and
   Helm chart versions during sync.

The local Kubernetes cluster is part of the active Terraform bootstrap. The
Kind module creates three control-plane nodes and three workers by default, disables the
default CNI and kube-proxy, and writes the kubeconfig to the configured
`kubeconfig_path`. Cilium is then installed as both the CNI and kube-proxy
replacement. Do not run the old manual `kind create cluster` command before
bootstrapping. Cluster topology now lives in `terraform/modules/kind/main.tf`;

## What This Repo Manages

Bootstrap creates and installs:

- A Terraform-managed Kind cluster
- Cilium as CNI and kube-proxy replacement
- Argo CD as the GitOps control plane
- Argo CD CMP sidecars for environment substitution
- Argo CD repository credentials backed by a GitHub App
- Route53 credentials used by cert-manager and reflected to external-dns

GitOps then manages:

- cert-manager with a Route53 ACME `ClusterIssuer`
- Reflector for controlled secret reflection
- MetalLB with a configurable address pool
- OpenEBS LocalPV hostpath storage and storage class
- Istio base, Istiod, Gateway API, public gateway, and Kiali
- Kyverno and baseline policies
- external-dns for Route53 DNS records
- Garage object storage with S3 routing and bootstrap jobs
- Percona operators for MySQL and PostgreSQL
- Percona MySQL and PostgreSQL resources, connection-secret reflection, and S3
  backup settings
- Keycloak and its declarative realm configuration
- The Testkube sample API and web application
- Argo CD HTTPRoute through the Istio public gateway
- Observability foundation and backends:
  - Prometheus Operator CRDs
  - Grafana Operator
  - OpenTelemetry Operator
  - kube-state-metrics
  - Mimir, Loki, and Tempo
  - Grafana Alloy gateway and node collectors in separate namespaces
  - Grafana instance and datasources
  - Declarative ServiceMonitors, Grafana folders, and Grafana dashboards

## Repository Layout

- `scripts/bootstrap.sh`: main bootstrap entrypoint; runs Terraform apply.
- `scripts/destroy.sh`: destroys the selected deployment and removes its generated files.
- `override-config/`: tracked baseline configuration values used by bootstrap.
- `terraform/stack/main` and `terraform/stack/talos`: Kind and Talos Terraform roots.
- `terraform/modules/kind`: creates the local Kind cluster and kubeconfig.
- `terraform/modules/argocd`: renders Argo CD Helm values and root app.
- `terraform/modules/bootstrap_ansible`: renders Ansible inventory/vars and runs Ansible.
- `ansible/playbooks/bootstrap.yml`: local bootstrap playbook.
- `ansible/roles/`: Cilium, Argo CD, tooling, and root-app bootstrap roles.
- `gitops/argo-apps`: Argo CD app-of-apps definitions.
- `gitops/apps`: rendered application content.
- `gitops/apps/observability/obs-foundation`: observability CRDs and operators.
- `gitops/apps/observability/obs-backends`: observability storage, Alloy gateway,
  Grafana, and datasources.
- `gitops/apps/observability/obs-alloy-nodes`: Alloy node collector in `alloy-nodes`.
- `gitops/apps/observability/obs-config`: declarative ServiceMonitors and
  Grafana folder/dashboard resources.
- `gitops/apps/testkube-sample`: Testkube sample Helm release overrides and
  namespace configuration.
- `cmp-build/`: custom Argo CD CMP image source.
- `.github/workflows/build-cmp-envsubst.yml`: GHCR image publish workflow.
- `example.env.bootstrap`: example secret bootstrap env file.

## Prerequisites

Install or have available:

- Terraform `>= 1.10.0`
- Docker with a running daemon for the Terraform Kind provider
- `yq`
- `jq`
- `ansible-playbook`
- `ansible-galaxy`

Talos requires `kubectl` before machine installation. The Ansible bootstrap can install `kubectl` for Kind and Helm for either backend on
supported Debian or RedHat hosts. On other OS families, install them manually.

You also need:

- Internet access for Terraform providers, Ansible collections, images, Helm charts, and remote manifests.
- A GitHub App that Argo CD can use to read this repository.
- AWS credentials with Route53 access for the hosted zone used by cert-manager and external-dns.

## Configuration Inputs

The scripts load two sources of configuration:

- `.env.bootstrap` for sensitive Terraform variables.
- `override-config/*.yaml` for non-secret platform settings.

Review and edit:

- `override-config/ansible.yaml`
- `override-config/argocd.yaml`
- `override-config/cilium.yaml`
- `override-config/gitops.yaml`
- `override-config/observability.yaml`
- `override-config/replication.yaml`
- `override-config/resources.yaml`
- `override-config/testkube-sample.yaml`

For local execution, create `.env.bootstrap` from the example:

```bash
cp example.env.bootstrap .env.bootstrap
```

At minimum, provide:

- `TF_VAR_github_app_id`
- `TF_VAR_github_app_installation_id`
- `TF_VAR_github_app_private_key`
- `TF_VAR_aws_access_key_id`
- `TF_VAR_aws_secret_access_key`

Example:

```bash
export TF_VAR_github_app_id="xxxxxx"
export TF_VAR_github_app_installation_id="xxxxxx"
export TF_VAR_github_app_private_key="$(cat /path/to/argocd-github-app.pem)"
export TF_VAR_aws_access_key_id="AKIA..."
export TF_VAR_aws_secret_access_key="..."
```

`.env.bootstrap` is optional when the required values already exist in the
process environment. It is ignored by Git and should not be committed. The
bootstrap script maps `TF_VAR_aws_access_key_id` and
`TF_VAR_aws_secret_access_key` to the standard AWS environment variables used
by the S3 Terraform backend.

## Important Config Values

The main values to review before bootstrapping are:

- `override-config/ansible.yaml` selects Talos by default. To use Kind, comment
  out `cluster_type: talos` and uncomment the adjacent `cluster_type: kind` line.
  A missing selector falls back to Kind.
- Both backends default to three control-plane nodes and three workers. Set
  `kind_control_plane_count` and `kind_worker_count` in `override-config/ansible.yaml`,
  or `talos_control_plane_count` and `talos_worker_count` in `override-config/talos.yaml`.
  Use positive whole numbers. A one-control-plane, one-worker profile is available
  for smaller labs. Choose an odd control-plane count for etcd quorum.
- Choose the counts before provisioning. Bootstrap refuses plans that replace
  an existing Kind cluster or delete Talos disks. For a Kind topology change,
  back up the data and use an explicitly authorized teardown and rebuild.
- Kind discovers the control planes for HAProxy API access and uses all nodes
  for the public gateway. Cilium uses the Kind load balancer for multiple
  control planes and the single control plane otherwise. Set
  `cilium_k8s_service_host` in `override-config/cilium.yaml` to override this.
- `cluster_name` (optional; defaults to `apex-sync`)
- `kubeconfig_path`
- `kubernetes_node_image` (Kind node image; pin this to select the Kubernetes version)
- `gitops_root_app_repo_url`
- `gitops_root_app_target_revision`
- `gitops_root_app_path`
- `argocd_chart_version`
- `argocd_cmp_image`
- `argocd_server_service_type`
- `metallb_addresses_start`
- `metallb_addresses_end`
- `base_domain`
- `kubernetes_api_subdomain` (combined with `base_domain` for the direct Kubernetes API endpoint)
- `cert_manager_acme_email`
- `cert_manager_route53_region`
- `cert_manager_route53_hosted_zone_id`
- `external_dns_txt_owner_id`

Platform chart versions are externalized in `override-config/gitops.yaml`,
including:

- `cert_manager_version`
- `external_dns_version`
- `gateway_api_version`
- `garage_version`
- `grafana_operator_version`
- `istio_main_version`
- `kiali_version`
- `keycloak_operator_version`
- `kube_state_metrics_version`
- `kyverno_version`
- `loki_version`
- `metallb_version`
- `mimir_version`
- `openebs_version`
- `opentelemetry_operator_version`
- `percona_version`
- `percona_pg_version`
- `prometheus_operator_crds_version`
- `alloy_version`
- `grafana_exploretraces_plugin_version`
- `reflector_version`
- `tempo_version`

Replication and sizing values live in `override-config/replication.yaml`.
Shared platform resource requests and limits live in
`override-config/resources.yaml` and are passed through Terraform as
`resource_*` environment values.
Testkube sample settings live in `override-config/testkube-sample.yaml`. That
file separates developer-owned settings, such as database identity and
application images, from platform-owned settings, such as the chart version,
namespace, replicas, database secret integration, PDBs, routing, and the
application's resource requests and limits.
Observability runtime tuning, such as datasource refresh periods, scrape
intervals, retention windows, and collector batch settings, lives in
`override-config/observability.yaml` and is passed through Terraform as
`observability_*` environment values.

## Bootstrap Flow

`scripts/bootstrap.sh` does the following:

1. Checks for Terraform, `yq`, `jq`, and `flock` and takes a host operation lock.
2. Loads `.env.bootstrap` when it exists and CI has not disabled local env loading.
3. Validates the required GitHub App and AWS variables.
4. Requires at least one YAML file in `override-config/`.
5. Exports each YAML key as a `TF_VAR_*` variable.
6. Selects the stack from `cluster_type` in `override-config/ansible.yaml`.
   A missing selector defaults to Kind. Both wrappers use the same selection.
7. Checks the existing state for a different backend or cluster name. Kind
   requires Docker. Talos runs the libvirt host preflight.
8. Saves and checks a private plan, applies that plan, and reports the
   deployment and kubeconfig paths. Progress output excludes raw Terraform
   diagnostics, provisioner output and state.

For Kind, Terraform then:

1. Reads and merges `override-config/*.yaml`.
2. Creates the Kind cluster through `terraform/modules/kind` and writes the
   generated kubeconfig to `kubeconfig_path`.
3. Renders Argo CD Helm values into `terraform/stack/main/artifacts/`.
4. Renders the root Argo CD application manifest.
5. Renders the local Ansible inventory and vars file.
6. Installs Ansible collections into `.ansible/collections`.
7. Runs `ansible/playbooks/bootstrap.yml` after the Kind cluster exists.

Ansible then:

1. Validates the kubeconfig path.
2. Ensures `kubectl` and Helm are available.
3. Installs Cilium via Helm if the release is missing.
4. Installs Argo CD via Helm using Terraform-rendered values if the release is missing.
5. Creates the Argo CD GitHub App repository secret.
6. Creates the `route53-credentials-secret` in `cert-manager`.
7. Applies the Terraform-rendered root Argo CD application.

### Local Talos bring-up

With `cluster_type: talos` selected in `override-config/ansible.yaml`, review
[`override-config/talos.yaml`](override-config/talos.yaml), and run the normal
`scripts/bootstrap.sh` entry point on an isolated libvirt host with a separate
Terraform workspace. The entry point uses `terraform/stack/talos` for Talos and
`terraform/stack/main` for Kind. Both roots use the same S3 backend settings so
bootstrap can reject a backend switch against occupied state. Along with the
[libvirt module prerequisites](terraform/modules/talos_libvirt/README.md), the
Talos host needs Ansible, kubectl, HAProxy, and the `kubernetes`, `PyYAML`, and
`jsonpatch` packages for the configured Ansible Python interpreter. Configure
the GitHub App and AWS inputs as for Kind. Use at least one worker for the
platform workloads.

Use an AMD64 host with `/dev/kvm`, system libvirt, `virsh`, OVMF, iPXE,
`xsltproc`, `curl`, `sha256sum`, and an installed HAProxy service. The bootstrap
account needs access to `qemu:///system` and noninteractive sudo for HAProxy
and PXE staging. Create the storage base directory first. The preflight
checks the configured VM totals against host CPU, RAM and available disk,
including dedicated data disks. It verifies the deployment's private
`talosctl` against the pinned version and digest, downloading it on first use.
The default six VMs request 18 vCPUs, 48 GiB of RAM plus host overhead,
and 840 GiB of virtual disks. For a smaller lab, set both counts to one
for six vCPUs, 16 GiB of RAM plus host overhead and 280 GiB of virtual disks.

The Talos play installs the control plane and workers, bootstraps etcd, and
verifies the admin kubeconfig through the private HAProxy listener on libvirt's
bridge address at port `7443`. The Terraform output `kubeconfig_path` points to
the admin kubeconfig. The shared platform play then installs Cilium with the
[Talos chart values](gitops/apps/cilium-talos/values.yaml), checks node readiness
and DNS, and installs Argo CD as a `ClusterIP` service. The Talos root
Application uses the [Talos overlay](gitops/argo-apps/overlays/talos/root)
to reconcile the shared platform with Talos-specific Cilium, storage and OIDC
settings. Set `talos_gitops_target_revision` to a published branch, tag, or
commit containing these manifests, or leave it empty to inherit
`gitops_root_app_target_revision`.

Both backends use the same domain and gateway address.
Configure `base_domain`, `public_gateway_dns_target` and `kubernetes_api_subdomain` in
`override-config/gitops.yaml`. The control-plane guests need DNS and HTTPS
access to the public Keycloak issuer through the gateway. HAProxy forwards
TCP/80 and TCP/443 to Istio NodePorts `30080` and `30443` on the Talos VMs.
The public API listener on TCP/6443 uses all control-plane VMs. The private
listener on the bridge stays on TCP/7443.

MetalLB uses the reserved libvirt range, by default
`10.10.45.200–10.10.45.230`. Each Talos VM gets a 30 GiB root disk and a
110 GiB data disk by default. The six-VM profile gives OpenEBS 660 GiB of
raw data disk capacity. LocalPV volumes use space on their individual nodes.
Set the control-plane and worker
`*_root_disk_gib`, `*_data_disk_gib` and `*_data_disk_count` in
[override-config/talos.yaml](override-config/talos.yaml). Both groups require
at least one data disk. Talos selects the first by serial number, creates the
`u-openebs` volume and mounts it at `/var/mnt/openebs`. Additional disks remain
available for other uses. Bootstrap checks the mount before installing the
platform, and the OpenEBS setup checks that it is a separate filesystem.

These defaults are for a local lab. Size the disks for the workloads.
LocalPV data stays with its VM. Bootstrap refuses plans that delete or replace
Talos disks. For an existing cluster using root-disk PVCs, back up the data
and migrate it explicitly before changing the storage layout.

The optional two-VM lab uses one replica each for Garage, PostgreSQL, PgBouncer and
Keycloak. Garage stores one copy of each object, and MySQL and ProxySQL
replicas can share nodes. Use at least three VMs for the standard replication
settings.

Keep `machine-config/secrets.yaml`, `talosconfig`, and the bootstrap markers in
the private deployment directory under `terraform/stack/talos/artifacts/`.
Re-running bootstrap after a partial install rechecks disk and node identity.
If Talos accepted an etcd bootstrap request and the result is uncertain, the
next run reconciles the existing membership. If it cannot confirm progress,
inspect Talos etcd membership and the saved request before recovery. To rerun
the Talos play alone, use the `ansible-vars.yaml` generated for that deployment
as `--extra-vars @<path>` with `ansible/playbooks/bootstrap-talos.yml`.

Terraform runs [Talos OIDC activation](ansible/playbooks/enable-talos-oidc.yml)
as a separate step. After the shared RBAC application syncs, a short-lived
Job on each control plane checks Keycloak discovery and signing keys from the
guest network. The play applies Talos 1.15 `KubeAuthenticationConfig` one node
at a time and checks admin access before proceeding. Keep the private
`machine-config/oidc-requested` file so a retry can recognize an applied patch.
Rerun `scripts/bootstrap.sh` after resolving an issuer or network failure.
To retry just OIDC from the repository root, use the deployment directory
under `terraform/stack/talos/artifacts/<workspace>/<cluster>` as `deployment`.

```sh
ANSIBLE_COLLECTIONS_PATH="$deployment/ansible-collections" \
  ansible-playbook -i localhost, -c local ansible/playbooks/enable-talos-oidc.yml \
  --extra-vars "@$deployment/ansible-vars.yaml"
```

## GitOps Flow

The Kind root Argo CD application points at `gitops/argo-apps` and uses the
`envsubstappofapp` CMP plugin. It renders the app-of-apps layer with values from
Terraform, including repo URL, Git revision, domain, chart versions, replica
counts, and resource settings.

The main app-of-apps overlay is:

```text
gitops/argo-apps
`-- overlays/default/root
    `-- ../../../base
        `-- bootstrap (platform project and Cilium)
```

The base applications are synced in waves:

| Wave | Application |
| ---: | --- |
| -90 | `cilium` |
| -20 | `cert-manager`, `reflector` |
| -10 | `metallb`, `openebs` |
| 0 | `istio-main` |
| 1 | `argocd` |
| 5 | `kyverno` |
| 8 | `external-dns` |
| 10 | `garage`, `stateful-operator` |
| 20 | `stateful-resources` |
| 21 | `keycloak` |
| 22 | `keycloak-config` |
| 23 | `testkube-sample` |
| 25 | `observability` |

`istio-main` is itself a small app-of-apps layer that deploys:

- `istio-main-app`: Gateway API CRDs, Istio base, and Istiod.
- `public-gateway`: Istio Gateway API infrastructure, wildcard certificate,
  Gateway, and Envoy filters.
- `kiali`: Kiali in `istio-system`.

`observability` is also an app-of-apps layer:

- `obs-foundation` at wave 23:
  - `prometheus-operator-crds`
  - `grafana-operator`
  - `opentelemetry-operator`
- `obs-backends` at wave 26:
  - Mimir
  - Loki
  - Tempo
  - kube-state-metrics
  - Grafana Alloy gateway
  - Grafana instance and datasources
- `obs-alloy-nodes` at wave 27:
  - Alloy DaemonSet, ServiceMonitor and service account in `alloy-nodes`
- `obs-config` at wave 29:
  - Declarative ServiceMonitors for platform workloads and observability targets
  - Grafana folders for Kubernetes, Istio, storage, and observability dashboards
  - Grafana dashboards for Kubernetes, Istio, Argo CD, and Keycloak

Most child applications use the `envsubst` CMP plugin, then run
`kustomize build --enable-helm`.

## Observability Model

The observability stack uses four applications:

```text
obs-foundation
  CRDs and operators only

obs-backends
  storage backends, Alloy gateway, Grafana, and datasource config

obs-alloy-nodes
  node metrics and log collection

obs-config
  declarative scrape config, Grafana folders, and Grafana dashboards
```

Data flow:

- Applications can send OTLP metrics, logs, and traces to the Alloy gateway.
- The Alloy DaemonSet collects host metrics, kubelet stats, cAdvisor metrics,
  resource metrics, and container logs. Both backends isolate it in
  `alloy-nodes`, where Pod Security Admission permits its read-only host mounts.
  The `observability` namespace keeps the cluster default policy.
- The Alloy gateway discovers `ServiceMonitor` and `PodMonitor` resources and
  remote-writes scraped metrics to Mimir.
- The Alloy gateway exports OTLP metrics to Mimir, logs to Loki, and traces to
  Tempo.
- Kubernetes events are converted into logs and written to Loki.
- Grafana uses Mimir as the default metrics datasource.
- Loki and Tempo are configured for trace/log correlation.

Collector choices:

- No Promtail.
- No node-exporter.
- Grafana Alloy is the main telemetry collection path.
- OpenTelemetry Operator is installed for OpenTelemetry CRDs and future
  application instrumentation, while the current collection pipeline is Alloy.

ServiceMonitor model:

- Chart-created ServiceMonitors are disabled where practical.
- `obs-config` owns most ServiceMonitors declaratively so scrape intent lives in
  one GitOps layer. Operator-owned monitors are used when the owning CR exposes
  a first-class, versioned ServiceMonitor contract, such as Keycloak.
- Argo CD, Kyverno, and cert-manager monitors are split by component to avoid
  collapsing jobs under one generic label.
- ServiceMonitors avoid blanket `honorLabels` so target labels do not override
  collector labels unexpectedly.
- MetalLB monitor Services are declared alongside the MetalLB app because the
  chart normally creates them only when chart-managed ServiceMonitors are
  enabled.

Grafana model:

- The Grafana instance is selected by the `dashboards: grafana` label.
- Datasources are managed by `GrafanaDatasource` resources in `obs-backends`.
- Folders and dashboards are managed by `GrafanaFolder` and
  `GrafanaDashboard` resources in `obs-config`.
- The initial managed folders are `kubernetes`, `istio`, `observability`, and
  `storage`.
- The first managed dashboard is the Istio mesh dashboard, placed in the
  `istio` folder and mapped to the `Mimir` datasource.

Loki mode:

- Loki runs in `SimpleScalable` mode.
- `loki_read_replicas`, `loki_write_replicas`, and `loki_backend_replicas`
  define the active Loki topology.
- `loki_single_binary_replicas` stays `0` in this mode so the monolithic Loki
  deployment is not mixed with the read/write/backend deployment.

## Argo CD CMP Model

Argo CD is configured with two plugins:

- `envsubstappofapp`: runs `kustomize build .` and then `envsubst`.
- `envsubst`: copies the app into a temp directory, runs `envsubst` over YAML
  files, then runs `kustomize build --enable-helm`.

Both plugins run as repo-server sidecars from the custom image referenced by
`argocd_cmp_image`. The image is built from `cmp-build/`, based on
`quay.io/argoproj/argocd:v3.4.2`, and includes `envsubst` plus the plugin
scripts.

The image version is stored in `cmp-build/VERSION`. The GitHub Actions workflow
builds and publishes the image to GHCR when `cmp-build/**` changes on `main` or
when the workflow is run manually.

## How To Run

Prepare local bootstrap inputs:

```bash
cp example.env.bootstrap .env.bootstrap
```

Edit `override-config/*.yaml` and `.env.bootstrap`, then bootstrap:

```bash
./scripts/bootstrap.sh
```

## Automated Bootstrap

[Bootstrap Apex-Sync](.github/workflows/bootstrap.yml) stays paused unless
the repository variable `APEX_SYNC_BOOTSTRAP_ENABLED` is `true`. When enabled,
pushes to `main` that change `override-config/**` use `cluster_type` in
`override-config/ansible.yaml`. Manual dispatch defaults to that setting and
can select Kind or Talos for one run. A missing selector defaults to Kind.

Use one GitHub environment named `apex-sync` with `APEX_SYNC_SSH_PRIVATE_KEY`,
`APP_ID`, `APP_INSTALLATION_ID`, `APP_PRIVATE_KEY`, `AWS_ACCESS_KEY_ID` and
`AWS_SECRET_ACCESS_KEY` secrets. Set `APEX_SYNC_SSH_KNOWN_HOSTS` to the
verified host key entry. The AWS identity needs access to the state bucket,
lock file and configured Route53 hosted zone.

The runner connects to `public_gateway_dns_target` from `override-config/gitops.yaml`
and uses `/home/apex-sync/apex-sync` for both backends. The same file supplies
the base domain, API subdomain, hosted zone ID and ExternalDNS owner. The
existing wildcard DNS record routes both backends to that host. The selected
cluster configures its own HAProxy listeners, certificates and Keycloak issuer.
Remote Talos pins its GitOps revision to the triggering commit.

The remote wrapper checks the exact commit, bootstraps the selected stack and
uses Terraform's `kubeconfig_path` output for node and Argo CD verification.
It validates the generated OIDC file against the selected cluster, public CA,
endpoint and kubelogin configuration. Only that file is transferred to the
runner on success. Admin kubeconfigs, Talos credentials and state stay private.

## Remote Kubernetes API Access

Bootstrap derives the API hostname from `kubernetes_api_subdomain` and
`base_domain`. Kind includes this hostname
in the API server certificate, and Talos includes it in each control-plane
certificate. Bootstrap checks the public TLS name through HAProxy and uses the
selected kubeconfig context to identify the cluster. Kind writes
`kind-api-kubeconfig.yaml` next to the local kubeconfig. Talos writes
`remote-kubeconfig.yaml` and the credential-free `kubectl-oidc-kubeconfig.yaml`
in its deployment directory.

Ensure the derived API hostname resolves to the VM public IP (the existing
wildcard DNS record for `base_domain` may already do so) and allow inbound
TCP/6443 in the VM/cloud firewall before using the remote kubeconfig. HAProxy
is TCP passthrough: it does not add authentication. Treat the generated
kubeconfig as a cluster-admin credential and transfer it only by a secure
channel.

## Kubernetes OIDC Activation

On Kind, after Argo CD has deployed Keycloak and its public HTTPS route, the
`kubernetes-api-oidc` Argo CD application runs a DaemonSet sync hook on every
Kind control-plane node. Each pod verifies Keycloak OIDC discovery from its
node network, then atomically adds the Kubernetes API server OIDC arguments.
This preserves the required bootstrap order without a post-Argo Ansible phase.
The hook has no Kubernetes API credentials; its privileged host-path mount is
limited to the kubeadm static-pod manifest directory, and its script only
modifies the kube-apiserver manifest. Argo CD removes the hook after all pods are ready.

Both backends use the same Keycloak group bindings for cluster-wide RBAC:
`KubernetesReadOnly` uses the built-in `view` role (which excludes Secrets),
`KubernetesDeveloper` adds secret-read and selected workload-edit permissions,
and `KubernetesAdmin` uses `cluster-admin`.

The workflow publishes `kubectl-oidc-kubeconfig-<commit>` after successful
verification of the selected backend. For local bootstrap, use the file at
the reported OIDC kubeconfig path. The OIDC file is credential-free. Install the `kubelogin` plugin once
(the Krew plugin name is `oidc-login`), then use the OIDC kubeconfig:

```bash
KUBECONFIG=kubectl-oidc-kubeconfig.yaml kubectl get pods -A
```

The first command opens the Keycloak login flow; later commands reuse and
refresh the locally cached token.

```bash
kubectl --kubeconfig kind-api-kubeconfig.yaml get nodes
```

## Recovery and cleanup

Use `terraform output -raw kubeconfig_path` and
`terraform output -raw oidc_kubeconfig_path` in the selected Terraform root
with the same backend settings as bootstrap. The local Talos admin file is
`terraform/stack/talos/artifacts/<workspace>/<cluster>/kubeconfig`.

Keep encrypted backups of the state and private Talos deployment directory,
including `machine-config/secrets.yaml`, `talosconfig`, node configurations,
installation and etcd markers, `oidc-requested`, and the admin kubeconfigs.
Restore the matching directory and state together on the same libvirt host
before retrying. Keep the cluster name, workspace, VM disks and network
unchanged. The OIDC file alone cannot recover a cluster.

To destroy an authorized deployment, use the same checkout, target, credentials,
cluster name and workspace used during bootstrap. If manual dispatch overrode
the configured backend, set `APEX_SYNC_TARGET` to the deployed backend on the
host for cleanup.

```bash
./scripts/destroy.sh
```

The wrapper checks state ownership, saves a destroy plan and applies that
plan. Both backends remove their managed HAProxy listeners. Talos also
removes the managed VMs, volumes, pool, network, the PXE directory identified
by the deployment's state UUID, and its private artifacts. Other PXE directories, libvirt deployments,
Terraform lock files and shared caches remain in place. If HAProxy cleanup
fails after Terraform completes, rerun `ansible/playbooks/cleanup-proxy.yml`
with the original `cluster_type` and `cluster_name` on that host before removing its artifacts.

## Migrating from Kind to Talos

Only one backend serves the deployment at a time. A backend switch against
occupied state is refused. Back up the databases, object storage and PVC data
before an authorized teardown of the old cluster. Select the new backend,
bootstrap on the same host and restore the data. Verify gateway, storage and
admin and OIDC access. The configured domain, wildcard DNS and gateway address
stay the same.

## Current Caveats

- The default GitOps target revision in `override-config/gitops.yaml` points to
  the current development branch. Change it if you want Argo CD to follow another
  branch or tag.
- Grafana dashboards currently use `grafanaCom` references. For stricter
  offline GitOps, vendor dashboard JSON into the repo later.
