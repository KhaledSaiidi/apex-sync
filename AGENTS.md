# Working in Apex-Sync

Apex-Sync provisions Kind or Talos with Terraform and Ansible, then hands ongoing reconciliation to Argo CD.

## Where to work

- **Bootstrap and cluster topology.** Start at `scripts/bootstrap.sh`. Kind uses `terraform/stack/main/`. Talos uses `terraform/stack/talos/` and `terraform/modules/talos_libvirt/`. Follow `ansible/playbooks/bootstrap.yml` for the shared platform bootstrap, `ansible/playbooks/bootstrap-talos.yml` for Talos machine installation and `ansible/playbooks/enable-talos-oidc.yml` for Talos OIDC activation.
- **Argo CD applications.** Kind uses `gitops/argo-apps` and Talos uses `gitops/argo-apps/overlays/talos/root`. Both share `base`. Start at the relevant Application under `base/`, then follow its `spec.source.path` into `gitops/apps/` or a nested app-of-apps. Check the actual `argocd.argoproj.io/sync-wave` annotations and keep CRDs, operators, prerequisites, and consumers in dependency order.
- **Platform inputs.** Use `override-config/gitops.yaml` for shared GitOps inputs and platform chart pins. Use `replication.yaml`, `resources.yaml`, `observability.yaml`, and `testkube-sample.yaml` for their respective settings. Bootstrap inputs for Ansible, Argo CD, and Cilium each have a dedicated YAML file.
- **Rendering.** `cmp-build/envsubstappofapp.sh` runs Kustomize before substitution for app-of-apps. `cmp-build/envsubst.sh` substitutes only `ARGOCD_ENV_*` variables in a temporary copy before running `kustomize build --enable-helm` for workloads. Check `cmp-build/VERSION` and `.github/workflows/build-cmp-envsubst.yml` when changing the image or plugin scripts.

## Trace changes through the handoff

- When adding or renaming a setting, trace it from `override-config/` through the stack inputs and applicable module variables into the consuming template or manifest. For GitOps, check `terraform/modules/argocd/templates/argocd_root_app.tpl`, any intermediate Application plugin `env` lists, and the workload placeholder. Argo CD prefixes plugin environment variables with `ARGOCD_ENV_` at each invocation.
- Cilium and Argo CD have both bootstrap Helm configuration and steady-state definitions under `gitops/apps/`. Talos renders the Ansible Helm values from `gitops/apps/cilium-talos/values.yaml`, which is also consumed by the Talos GitOps overlay. Edit Terraform templates or their inputs for generated bootstrap artifacts.
- Activate the repository root as `apex-sync` in Serena before symbol lookups. Use focused lookups for shell, Terraform, and YAML and targeted `rg` for template variables, Application paths, and sync waves.

## Local validation

Run the checks relevant to the files changed from the repository root.

```sh
git diff --check
git ls-files -z '*.sh' | xargs -0 -n1 bash -n
sh -n cmp-build/envsubst.sh
sh -n cmp-build/envsubstappofapp.sh
terraform fmt -check -recursive terraform
ansible-playbook -i 'localhost,' --syntax-check ansible/playbooks/bootstrap.yml
kustomize build gitops/argo-apps >/dev/null
```

For a rendered workload change, run the matching CMP script from the Application's source directory with representative, non-secret `ARGOCD_ENV_*` values. Helm-enabled renders can download chart dependencies. For Terraform provider validation, use a separate Terraform data directory initialized with `-backend=false` to avoid the deployment's S3 backend.

## Deployment and credentials

- `scripts/bootstrap.sh` checks the selected backend against state, verifies a saved Terraform plan, and applies that plan noninteractively. `scripts/destroy.sh` destroys the cluster and removes generated files. Get explicit approval before applying, destroying, or changing a live cluster. The workflow is paused unless `APEX_SYNC_BOOTSTRAP_ENABLED` is true. Pushes to `main` that change `override-config/**` use the configured backend. Manual dispatch can select Kind or Talos for the run. Obtain explicit authorization for any push.
- Use `example.env.bootstrap` for variable names. Keep `.env.bootstrap`, kubeconfigs, Terraform state, and rendered artifacts from both stacks out of commits and shared output. For authorized cluster checks, pass the intended `--kubeconfig` explicitly. Kind defaults to `kind-kubeconfig.yaml` at the repo root. Both stacks export `kubeconfig_path` and `oidc_kubeconfig_path`. The wrappers share `scripts/lib/deployment.sh`.
