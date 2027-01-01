#!/usr/bin/env bash
# Sourced by bootstrap, destroy and the remote entry point.
set -euo pipefail
umask 077

REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)"
CONFIG_DIR="$REPO_ROOT/override-config"
ENV_FILE="$REPO_ROOT/.env.bootstrap"
PLAN_DIR=""

fail() {
  echo "$*" >&2
  exit 1
}

require_commands() {
  for command in "$@"; do
    command -v "$command" >/dev/null || fail "Missing required command: $command"
  done
}

cleanup_plan() {
  if [[ -n "$PLAN_DIR" ]]; then
    rm -f -- "$PLAN_DIR/operation.tfplan"
    rmdir -- "$PLAN_DIR"
  fi
}

load_deployment() {
  require_commands terraform yq jq flock
  exec 9>/tmp/apex-sync-terraform.lock
  flock -n 9 || fail "Another Apex-Sync operation is already running."
  trap cleanup_plan EXIT

  # Remote execution supplies its own credentials and never reads a local env file.
  if [[ "${APEX_SYNC_REMOTE_BOOTSTRAP:-0}" == 1 ]]; then
    export APEX_SYNC_SKIP_ENV_FILE=1
  fi
  if [[ -f "$ENV_FILE" ]] && [[ "${APEX_SYNC_SKIP_ENV_FILE:-0}" != "1" ]]; then
    echo "Loading bootstrap environment from $ENV_FILE"
    # shellcheck source=/dev/null
    source "$ENV_FILE"
  elif [[ "${APEX_SYNC_SKIP_ENV_FILE:-0}" == "1" ]]; then
    echo "Skipping local bootstrap environment file for CI execution."
  else
    echo "Bootstrap environment file not found; using the current process environment."
  fi

  # The S3 backend consumes the standard AWS variables, while the existing
  # Terraform/Ansible bootstrap consumes their TF_VAR_* equivalents. Populate
  # whichever form is missing so local and CI execution behave consistently.
  if [[ -z "${AWS_ACCESS_KEY_ID:-}" ]] && [[ -n "${TF_VAR_aws_access_key_id:-}" ]]; then
    export AWS_ACCESS_KEY_ID="$TF_VAR_aws_access_key_id"
  fi
  if [[ -z "${AWS_SECRET_ACCESS_KEY:-}" ]] && [[ -n "${TF_VAR_aws_secret_access_key:-}" ]]; then
    export AWS_SECRET_ACCESS_KEY="$TF_VAR_aws_secret_access_key"
  fi
  if [[ -z "${TF_VAR_aws_access_key_id:-}" ]] && [[ -n "${AWS_ACCESS_KEY_ID:-}" ]]; then
    export TF_VAR_aws_access_key_id="$AWS_ACCESS_KEY_ID"
  fi
  if [[ -z "${TF_VAR_aws_secret_access_key:-}" ]] && [[ -n "${AWS_SECRET_ACCESS_KEY:-}" ]]; then
    export TF_VAR_aws_secret_access_key="$AWS_SECRET_ACCESS_KEY"
  fi

  shopt -s nullglob
  CONFIG_FILES=("$CONFIG_DIR"/*.yaml "$CONFIG_DIR"/*.yml)
  shopt -u nullglob

  if [[ "${#CONFIG_FILES[@]}" -eq 0 ]]; then
    echo "No config YAML files found in: $CONFIG_DIR"
    exit 1
  fi

  for config_file in "${CONFIG_FILES[@]}"; do
    if ! config_entries="$(yq -r '
        to_entries[]
        | select(.key == "cluster_type" or (.value != null and (.value | type != "object") and (.value | type != "array")))
        | "\(.key)=\(.value)"
      ' "$config_file")"; then
      echo "Failed to read bootstrap config: $config_file" >&2
      exit 1
    fi

    while IFS='=' read -r key value; do
      if [[ -n "$key" ]]; then
        export "TF_VAR_${key}=${value}"
      fi
    done <<< "$config_entries"
  done

  cluster_type="${TF_VAR_cluster_type-kind}"
  init_args=(-input=false)
  case "${APEX_SYNC_TARGET:-local}" in
    local)
      [[ "${APEX_SYNC_REMOTE_BOOTSTRAP:-0}" != 1 ]] || fail "Remote bootstrap requires an explicit target."
      ;;
    kind)
      [[ "$cluster_type" == kind ]] || fail "The Kind target requires cluster_type: kind."
      ;;
    talos)
      # The isolated target uses a dedicated checkout, bucket and state key.
      # Use these same inputs when operating on the lab from its host.
      cluster_type=talos
      export TF_VAR_cluster_name=apex-sync-talos
      if [[ "${APEX_SYNC_REMOTE_BOOTSTRAP:-0}" == 1 ]]; then
        export TF_VAR_talos_gitops_target_revision="$EXPECTED_COMMIT"
      fi
      export TF_WORKSPACE=default
      export TF_DATA_DIR="$REPO_ROOT/terraform/stack/talos/.terraform-lab"
      export TF_VAR_talos_base_domain="${APEX_SYNC_TALOS_BASE_DOMAIN:?Missing isolated Talos domain}"
      export TF_VAR_talos_public_gateway_dns_target="${APEX_SYNC_TALOS_SERVER:?Missing isolated Talos address}"
      bucket="${APEX_SYNC_TALOS_STATE_BUCKET:?Missing isolated Talos state bucket}"
      [[ "$bucket" =~ ^[a-z0-9][a-z0-9.-]+[a-z0-9]$ ]] || fail "Invalid Talos state bucket."
      [[ "$bucket" != "$(awk -F'"' '/^[[:space:]]*bucket[[:space:]]*=/{print $2}' "$REPO_ROOT/terraform/stack/main/backend.tf")" ]] ||
        fail "The Talos lab requires a separate state bucket."
      [[ "$TF_VAR_talos_base_domain" =~ ^[a-zA-Z0-9.-]+\.[a-zA-Z]+$ &&
         "$TF_VAR_talos_base_domain" != "$TF_VAR_base_domain" ]] || fail "Use a separate Talos DNS zone."
      [[ "$TF_VAR_talos_public_gateway_dns_target" =~ ^[a-zA-Z0-9.-]+$ &&
         "$TF_VAR_talos_public_gateway_dns_target" != "$TF_VAR_public_gateway_dns_target" ]] ||
        fail "Use a separate Talos host."
      init_args+=(-reconfigure "-backend-config=bucket=$bucket" -backend-config=key=talos/terraform.tfstate)
      ;;
    *) fail "APEX_SYNC_TARGET must be local, kind or talos." ;;
  esac

  case "$cluster_type" in
    kind)  TERRAFORM_DIR="$REPO_ROOT/terraform/stack/main"; other_module=talos_libvirt ;;
    talos) TERRAFORM_DIR="$REPO_ROOT/terraform/stack/talos"; other_module=kind ;;
    *) fail "cluster_type must be kind or talos." ;;
  esac
  export TF_VAR_cluster_type="$cluster_type"
  cluster_name="${TF_VAR_cluster_name:-apex-sync}"
  [[ "$cluster_name" =~ ^[a-z0-9]([a-z0-9-]{0,50}[a-z0-9])?$ ]] || fail "Invalid cluster name."
  other_module_pattern="^module\\.${other_module}(\\[|\\.|$)"
  required_vars=(
    TF_VAR_github_app_id
    TF_VAR_github_app_installation_id
    TF_VAR_github_app_private_key
    TF_VAR_aws_access_key_id
    TF_VAR_aws_secret_access_key
    AWS_ACCESS_KEY_ID
    AWS_SECRET_ACCESS_KEY
  )
  missing_vars=()
  for required_var in "${required_vars[@]}"; do
    if [[ -z "${!required_var:-}" ]]; then
      missing_vars+=("$required_var")
    fi
  done
  if [[ "${#missing_vars[@]}" -gt 0 ]]; then
    echo "Missing required bootstrap environment variables:"
    printf '  - %s\n' "${missing_vars[@]}"
    exit 1
  fi

  unset TF_LOG TF_LOG_PATH TF_LOG_CORE TF_LOG_PROVIDER ANSIBLE_LOG_PATH
  export ANSIBLE_CONFIG="$REPO_ROOT/ansible.cfg"
  [[ -z "${TF_CLI_ARGS:-}${TF_CLI_ARGS_plan:-}${TF_CLI_ARGS_apply:-}${TF_CLI_ARGS_init:-}" ]] ||
    fail "Remove custom Terraform CLI flags before running a managed operation."
  cd "$TERRAFORM_DIR"
}

# Only public progress fields enter logs. Terraform diagnostics and provisioner
# output may include credentials, so keep the full stream out of CI and files.
terraform_step() {
  local step="$1"
  shift
  echo "Terraform $step ($cluster_type, $cluster_name)" >&2
  if ! terraform "$step" -json "$@" 2>&1 | jq -Rr '
    fromjson? | select(type == "object") |
    if .type == "change_summary" then
      "Changes: \\(.changes.add) add, \\(.changes.change) change, \\(.changes.remove) remove"
    elif .type == "apply_start" or .type == "apply_complete" then
      "\\(.hook.action) \\(.hook.resource.addr) (\\(.type))"
    elif .type == "diagnostic" then
      "Terraform \\(.diagnostic.severity) at \\(.diagnostic.range.filename // "operation")"
    else empty end
  ' >&2; then
    fail "Terraform $step failed for $cluster_type. Inspect the selected stack and host prerequisites."
  fi
}

check_state() {
  local operation="$1"
  # An empty state is valid for a first bootstrap. Reject a different backend
  # or owner before planning, including legacy unindexed Kind addresses.
  terraform state pull | jq -es --arg other "$other_module_pattern" \
    --arg cluster "$cluster_name" --arg backend "$cluster_type" --arg operation "$operation" \
    --arg artifacts "$TERRAFORM_DIR/artifacts/$workspace/$cluster_name" '
    [ .[] | .resources[]? | select(.mode == "managed") ] as $resources |
    all($resources[]; ((.module // "") | test($other) | not)) and
    all($resources[] | select(.type == "kind_cluster" or .type == "libvirt_pool") | .instances[];
        .attributes.name == (if $backend == "talos" then $cluster + "-talos" else $cluster end)) and
    all($resources[] | select(.type == "terraform_data" and .name == "pxe_directory") | .instances[];
        .attributes.input == $cluster) and
    all($resources[] | select(.type == "terraform_data" and .name == "artifacts") | .instances[];
        .attributes.input == $artifacts) and
    all($resources[] | select(.type == "libvirt_network") | .instances[];
        .attributes.name == $cluster + "-talos") and
    all($resources[] | select(.type == "libvirt_domain") | .instances[];
        .attributes.name | startswith($cluster + "-cp-") or startswith($cluster + "-worker-")) and
    all($resources[] | select(.type == "libvirt_volume") | .instances[];
        .attributes.pool == $cluster + "-talos" and (.attributes.name | startswith($cluster + "-"))) and
    ($operation != "destroy" or any($resources[];
        if $backend == "talos" then
          .type == "libvirt_pool" or (.type == "terraform_data" and .name == "pxe_directory")
        else .type == "kind_cluster" end))
  ' >/dev/null || fail "State is unavailable, belongs to a different deployment, or has no cluster to destroy."
}

plan_operation() {
  local operation="$1"
  local args=(-input=false -lock-timeout=10m "-var=cluster_type=$cluster_type")
  PLAN_DIR="$(mktemp -d "${TMPDIR:-/tmp}/apex-sync-plan.XXXXXXXX")"
  plan_file="$PLAN_DIR/operation.tfplan"
  if [[ "$operation" == destroy ]]; then
    args+=(-destroy)
  fi
  terraform_step plan "${args[@]}" "-out=$plan_file"

  if ! terraform show -json "$plan_file" | jq -e \
    --arg backend "$cluster_type" --arg other "$other_module_pattern" \
    --arg operation "$operation" --arg cluster "$cluster_name" '
      .variables.cluster_type.value == $backend and .variables.cluster_name.value == $cluster and
      all((.resource_changes[]?, .resource_drift[]?);
        .mode != "managed" or (.address | test($other) | not)) and
      all(.resource_changes[]? | select(.mode == "managed");
        if $operation == "destroy" then
          (.change.actions == ["delete"] or .change.actions == ["no-op"]) and
          (if $backend == "talos" then
             (.address | test("^module\\.talos_libvirt\\.(libvirt_(domain|network|pool|volume)|terraform_data)\\.")) or
             (.address | test("^(local_file|local_sensitive_file|terraform_data)\\."))
           else
             (.address | test("^module\\.(kind|argocd|bootstrap_ansible)(\\[0\\])?\\.")) or
             .address == "null_resource.artifacts_dir"
           end)
        else
          .type != "kind_cluster" or .change.actions != ["delete"]
        end)
    ' >/dev/null; then
    fail "The saved $operation plan does not match the selected deployment."
  fi
}

run_operation() {
  local operation="$1"
  load_deployment
  terraform_step init "${init_args[@]}"
  workspace="$(terraform workspace show)"
  [[ "$workspace" =~ ^[a-zA-Z0-9_-]+$ ]] || fail "Invalid Terraform workspace."
  check_state "$operation"

  if [[ "$cluster_type" == kind ]]; then
    require_commands docker
    docker info >/dev/null || fail "Cannot reach the Docker daemon."
    if [[ "$operation" == destroy ]]; then
      # Older state predates these outputs. Keep its configured admin path
      # and remove only the known, generated public file in that case.
      KUBECONFIG_PATH="$(terraform state pull | jq -r '.outputs.kubeconfig_path.value // empty')"
      OIDC_PATH="$TERRAFORM_DIR/artifacts/kubectl-oidc-kubeconfig.yaml"
    fi
  else
    artifacts_dir="$TERRAFORM_DIR/artifacts/$workspace/$cluster_name"
    [[ ! -L "$TERRAFORM_DIR/artifacts" && ! -L "$TERRAFORM_DIR/artifacts/$workspace" && ! -L "$artifacts_dir" ]] ||
      fail "Refusing a symlinked deployment artifact directory."
    bash "$REPO_ROOT/scripts/lib/talos-host.sh" "$operation" "$artifacts_dir" "$cluster_name"
  fi

  plan_operation "$operation"
  terraform_step apply -input=false -lock-timeout=10m "$plan_file"
  if [[ "$operation" == destroy ]]; then
    if [[ "$cluster_type" == talos ]]; then
      ansible-playbook -i localhost, -c local "$REPO_ROOT/ansible/playbooks/cleanup-talos.yml" \
        --extra-vars "cluster_name=$cluster_name" >&2
      rm -rf --one-file-system -- "$artifacts_dir"
    else
      rm -f -- "$OIDC_PATH"
      if [[ "$KUBECONFIG_PATH" == /* ]]; then
        rm -f -- "${KUBECONFIG_PATH%/*}/kind-api-kubeconfig.yaml"
      fi
    fi
    echo "Destroyed $cluster_type deployment $cluster_name in workspace $workspace." >&2
    return
  fi

  KUBECONFIG_PATH="$(terraform output -raw kubeconfig_path)"
  OIDC_PATH="$(terraform output -raw oidc_kubeconfig_path)"
  [[ -s "$KUBECONFIG_PATH" && -s "$OIDC_PATH" ]] || fail "Bootstrap did not produce both kubeconfigs."
  echo "Bootstrapped $cluster_type deployment $cluster_name in workspace $workspace." >&2
  echo "Admin kubeconfig: $KUBECONFIG_PATH" >&2
  echo "OIDC kubeconfig: $OIDC_PATH" >&2
  if [[ "$cluster_type" == talos ]]; then
    echo "Talos network: $cluster_name-talos (${TF_VAR_talos_network_cidr})" >&2
    echo "Control-plane VMs: $TF_VAR_talos_control_plane_count, workers: $TF_VAR_talos_worker_count" >&2
  fi
}
