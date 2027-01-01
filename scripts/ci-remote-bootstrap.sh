#!/usr/bin/env bash
set -euo pipefail

source "$(dirname -- "${BASH_SOURCE[0]}")/lib/deployment.sh"
EXPECTED_COMMIT="${1:-}"
export APEX_SYNC_TARGET="${2:-kind}"
export APEX_SYNC_REMOTE_BOOTSTRAP=1
export APEX_SYNC_SKIP_ENV_FILE=1
export TF_IN_AUTOMATION=1

# Reserve stdout for the validated OIDC file. All progress goes to stderr.
exec 3>&1 1>&2

if [[ ! "$EXPECTED_COMMIT" =~ ^[0-9a-fA-F]{40}$ ]]; then
  echo "Invalid expected commit SHA."
  exit 1
fi

ACTUAL_COMMIT="$(git -C "$REPO_ROOT" rev-parse HEAD)"
if [[ "$ACTUAL_COMMIT" != "$EXPECTED_COMMIT" ]]; then
  echo "Remote repository is at $ACTUAL_COMMIT, expected $EXPECTED_COMMIT."
  exit 1
fi

read_payload_value() {
  local variable_name="$1"
  local variable_value

  if ! IFS= read -r -d '' variable_value; then
    echo "Failed to read required secret payload for $variable_name."
    exit 1
  fi

  printf -v "$variable_name" '%s' "$variable_value"
  export "${variable_name?}"
}

read_payload_value TF_VAR_github_app_id
read_payload_value TF_VAR_github_app_installation_id
read_payload_value TF_VAR_github_app_private_key
read_payload_value AWS_ACCESS_KEY_ID
read_payload_value AWS_SECRET_ACCESS_KEY
export TF_VAR_aws_access_key_id="$AWS_ACCESS_KEY_ID"
export TF_VAR_aws_secret_access_key="$AWS_SECRET_ACCESS_KEY"

if [[ "$APEX_SYNC_TARGET" == talos ]]; then
  read_payload_value APEX_SYNC_TALOS_SERVER
  read_payload_value APEX_SYNC_TALOS_BASE_DOMAIN
  read_payload_value APEX_SYNC_TALOS_STATE_BUCKET
fi

echo "Starting Apex-Sync bootstrap for commit $EXPECTED_COMMIT"
run_operation bootstrap

echo "Verifying Kubernetes and Argo CD"
kube=(kubectl --kubeconfig "$KUBECONFIG_PATH")
"${kube[@]}" wait --for=condition=Ready nodes --all --timeout=5m
"${kube[@]}" -n argocd get application app-of-apps -o name
for app in cilium kubernetes-api-oidc; do
  "${kube[@]}" -n argocd wait --for=create "application/$app" --timeout=30m
  "${kube[@]}" -n argocd wait --for=jsonpath='{.status.sync.status}'=Synced "application/$app" --timeout=20m
  "${kube[@]}" -n argocd wait --for=jsonpath='{.status.health.status}'=Healthy "application/$app" --timeout=20m
done

domain="$TF_VAR_base_domain"
if [[ "$cluster_type" == talos ]]; then
  domain="$TF_VAR_talos_base_domain"
else
  # A synced Kind hook may precede the replacement static pod becoming ready.
  issuer="https://keycloak.$domain/realms/oidc"
  for attempt in {1..60}; do
    if "${kube[@]}" -n kube-system get pods -l component=kube-apiserver -o json |
      jq -e --arg issuer "$issuer" '
        (.items | length > 0) and all(.items[];
          any(.status.conditions[]?; .type == "Ready" and .status == "True") and
          any(.spec.containers[].command[]?; . == "--oidc-issuer-url=" + $issuer))
      ' >/dev/null; then
      break
    fi
    [[ "$attempt" != 60 ]] || fail "The Kind API server has not activated OIDC."
    sleep 5
  done
fi

# Compare the public certificate to the selected admin context without
# exporting the admin file or its users. Serialize only the permitted fields.
"${kube[@]}" config view --minify --flatten --raw -o 'jsonpath={.clusters[0].name}{"\n"}{.clusters[0].cluster.certificate-authority-data}' |
  python3 "$REPO_ROOT/scripts/lib/oidc-artifact.py" "$OIDC_PATH" "$domain" "$TF_VAR_kubernetes_api_subdomain" >&3
echo "Apex-Sync bootstrap and verification completed successfully."
