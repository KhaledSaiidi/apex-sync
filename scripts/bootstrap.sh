#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd -- "$SCRIPT_DIR/.." && pwd)"

CONFIG_DIR="$REPO_ROOT/override-config"
ENV_FILE="$REPO_ROOT/.env.bootstrap"
LOCKFILE="/tmp/apex-sync-terraform.lock"

LOG_DIR="${TMPDIR:-/tmp}/apex-sync"
LOG_TIMESTAMP="$(date +"%Y-%m-%d_%H-%M-%S")"
LOG_FILE="$LOG_DIR/terraform-apply-$LOG_TIMESTAMP.log"
PLAN_DIR=""

cleanup() {
  if [[ -n "$PLAN_DIR" ]] && ! (rm -f -- "$PLAN_DIR/bootstrap.tfplan" && rmdir -- "$PLAN_DIR"); then
    echo "Could not clean up the private Terraform plan directory: $PLAN_DIR" >&2
  fi

  if [[ -f "$LOCKFILE" ]] && [[ "$(cat "$LOCKFILE")" == "$$" ]]; then
    echo "Cleaning up lockfile"
    rm -f "$LOCKFILE"
  fi
}

for required_command in terraform yq jq; do
  if ! command -v "$required_command" >/dev/null 2>&1; then
    echo "$required_command is not installed or not in PATH." >&2
    exit 1
  fi
done

if [[ ! -d "$CONFIG_DIR" ]]; then
  echo "Config directory not found: $CONFIG_DIR"
  exit 1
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

if ! (set -o noclobber; echo "$$" > "$LOCKFILE") 2>/dev/null; then
  echo "Another terraform operation is already running."
  exit 1
fi

trap cleanup EXIT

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
case "$cluster_type" in
  kind)
    TERRAFORM_DIR="$REPO_ROOT/terraform/stack/main"
    other_cluster_type=talos
    other_module=talos_libvirt
    ;;
  talos)
    TERRAFORM_DIR="$REPO_ROOT/terraform/stack/talos"
    other_cluster_type=kind
    other_module=kind
    ;;
  *)
    echo "cluster_type must be kind or talos." >&2
    exit 1
    ;;
esac

if [[ "$cluster_type" == "talos" && "${APEX_SYNC_REMOTE_BOOTSTRAP:-0}" == "1" ]]; then
  echo 'Talos currently supports local Kubernetes bring-up. The remote platform workflow requires cluster_type: kind.' >&2
  exit 1
fi

if [[ "$cluster_type" == "kind" ]]; then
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
fi

# Match both the original module address and indexed instances after the move.
other_module_pattern="^module\\.${other_module}(\\[|\\.|$)"

mkdir -p "$LOG_DIR"

echo "Running Terraform bootstrap in $TERRAFORM_DIR"
echo "Logging to $LOG_FILE"

cd "$TERRAFORM_DIR"

terraform init -input=false 2>&1 | tee "$LOG_FILE"

# An unused backend has no snapshot. Slurping its empty output yields no resources.
if ! has_other_backend="$(
  terraform state pull | jq -rs --arg pattern "$other_module_pattern" '
    any(.[] | .resources[]; .mode == "managed" and ((.module // "") | test($pattern)))
  '
)"; then
  echo "Could not check the existing Terraform state for a cluster backend change." >&2
  exit 1
fi

if [[ "$has_other_backend" == "true" ]]; then
  echo "This Terraform state already manages a $other_cluster_type deployment. Use separate state for $cluster_type." >&2
  exit 1
fi

# The saved plan can contain credentials. Keep it in a private directory and
# send the JSON only to jq, outside the Terraform log pipeline.
PLAN_DIR="$(mktemp -d "${TMPDIR:-/tmp}/apex-sync-plan.XXXXXXXX")"
plan_file="$PLAN_DIR/bootstrap.tfplan"
terraform plan -input=false -lock-timeout=10m -var="cluster_type=$cluster_type" -out="$plan_file" 2>&1 | tee -a "$LOG_FILE"

if ! terraform show -json "$plan_file" | jq -e \
  --arg cluster_type "$cluster_type" --arg pattern "$other_module_pattern" '
    .variables.cluster_type.value == $cluster_type and
    all((.resource_changes[]?, .resource_drift[]?);
      .mode != "managed" or (.address | test($pattern) | not)) and
    all(.resource_changes[]?;
      .type != "kind_cluster" or .change.actions != ["delete"])
  ' >/dev/null; then
  echo "Could not verify that the saved Terraform plan is safe for cluster_type=$cluster_type." >&2
  exit 1
fi

terraform apply -input=false -lock-timeout=10m "$plan_file" 2>&1 | tee -a "$LOG_FILE"
