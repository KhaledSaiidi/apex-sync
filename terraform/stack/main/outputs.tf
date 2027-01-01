output "kubeconfig_path" {
  description = "Local Kind admin kubeconfig path."
  value       = local.kubeconfig_path
}

output "oidc_kubeconfig_path" {
  description = "Credential-free kubectl OIDC configuration path."
  value       = local.kubernetes_api_oidc_kubeconfig_path
}
