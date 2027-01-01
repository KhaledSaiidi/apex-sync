variable "project_name" {
  type = string
}

variable "argocd_reconciliation_timeout" {
  type = string
}

variable "argocd_exec_timeout" {
  type = string
}

variable "argocd_server_service_type" {
  type = string
}

variable "argocd_repo_server_timeout_secs" {
  type = string
}

variable "gitops_root_app_repo_url" {
  type = string
}
variable "gitops_root_app_target_revision" {
  type = string
}
variable "gitops_root_app_path" {
  type = string
}

variable "ansible_python_interpreter" {
  type = string
}

variable "kubeconfig_path" {
  type = string
}

variable "kubernetes_node_image" {
  type = string
}

variable "kind_control_plane_count" {
  type    = number
  default = 3
}

variable "kind_worker_count" {
  type    = number
  default = 3
}

variable "cluster_name" {
  type    = string
  default = "apex-sync"
}

variable "cluster_type" {
  description = "Cluster backend for this deployment."
  type        = string
  default     = "kind"
  nullable    = false

  validation {
    condition     = contains(["kind", "talos"], var.cluster_type)
    error_message = "cluster_type must be kind or talos."
  }

  validation {
    condition     = var.cluster_type == "kind"
    error_message = "This Terraform root manages Kind. Run scripts/bootstrap.sh to select the Talos stack."
  }
}

variable "github_app_id" {
  type = string
}

variable "github_app_installation_id" {
  type = string
}

variable "github_app_private_key" {
  type      = string
  sensitive = true
}

variable "aws_access_key_id" {
  type = string
}
variable "aws_secret_access_key" {
  type = string
}

variable "metallb_addresses_start" {
  type = string
}

variable "metallb_addresses_end" {
  type = string

}

variable "argocd_cmp_image" {
  type = string
}

variable "argocd_chart_version" {
  type = string
}

variable "cilium_chart_version" {
  type = string
}

variable "cilium_image_pull_policy" {
  type = string
}

variable "cilium_ipam_mode" {
  type = string
}

variable "cilium_k8s_service_host" {
  type = string
}

variable "cilium_k8s_service_port" {
  type = string
}

variable "cilium_kube_proxy_replacement" {
  type = string
}

variable "cilium_socket_lb_host_namespace_only" {
  type = string
}

variable "cilium_cni_exclusive" {
  type = string
}

variable "cilium_hubble_enabled" {
  type = string
}

variable "cilium_hubble_relay_enabled" {
  type = string
}

variable "cilium_hubble_ui_enabled" {
  type = string
}

variable "cert_manager_acme_email" {
  type = string
}

variable "cert_manager_acme_server" {
  type = string
}

variable "cert_manager_route53_region" {
  type = string
}

variable "cert_manager_route53_hosted_zone_id" {
  type = string
}

variable "base_domain" {
  type = string
}

variable "kubernetes_api_subdomain" {
  type = string

  validation {
    condition     = can(regex("^[a-z0-9]([a-z0-9-]*[a-z0-9])?$", var.kubernetes_api_subdomain))
    error_message = "kubernetes_api_subdomain must be a lowercase DNS label."
  }
}

variable "public_gateway_dns_target" {
  type = string
}

variable "cert_manager_version" {
  type = string
}

variable "external_dns_version" {
  type = string
}

variable "external_dns_txt_owner_id" {
  type = string
}

variable "istio_main_version" {
  type = string
}

variable "gateway_api_version" {
  type = string
}

variable "kiali_version" {
  type = string
}

variable "kyverno_version" {
  type = string
}

variable "metallb_version" {
  type = string
}

variable "openebs_version" {
  type = string
}

variable "reflector_version" {
  type = string
}

variable "percona_pxc_operator_version" {
  type = string
}

variable "percona_pxc_version" {
  type = string
}

variable "percona_pg_version" {
  type = string
}

variable "stateful_resources_pg_database_name" {
  type = string
}

variable "stateful_resources_pg_app_user" {
  type = string
}

variable "stateful_resources_pg_app_secret_name" {
  type = string
}

variable "stateful_resources_pg_app_reflection_namespaces" {
  type = string
}

variable "stateful_resources_pg_backup_bucket" {
  type = string
}

variable "stateful_resources_pg_backup_key_name" {
  type = string
}

variable "stateful_resources_pg_backup_secret_name" {
  type = string
}

variable "stateful_resources_pg_backup_schedule_full" {
  type = string
}

variable "stateful_resources_pg_backup_retention_full" {
  type = string
}

variable "stateful_resources_pg_backup_retention_full_type" {
  type = string
}

variable "garage_version" {
  type = string
}

variable "kyverno_admission_controller_replicas" {
  type = string
}

variable "kyverno_background_controller_replicas" {
  type = string
}

variable "kyverno_cleanup_controller_replicas" {
  type = string
}

variable "kyverno_reports_controller_replicas" {
  type = string
}

variable "reflector_min_replicas" {
  type = string
}

variable "reflector_max_replicas" {
  type = string
}

variable "stateful_operator_replicas" {
  type = string
}

variable "stateful_operator_pg_replicas" {
  type = string
}

variable "garage_replication_factor" {
  type = string
}

variable "garage_replicas" {
  type = string
}

variable "istiod_replicas" {
  type = string
}

variable "openebs_localpv_replicas" {
  type = string
}

variable "public_gateway_replicas" {
  type = string
}

variable "public_gateway_min_replicas" {
  type = string
}

variable "public_gateway_max_replicas" {
  type = string
}

variable "cert_manager_replicas" {
  type = string
}

variable "cert_manager_webhook_replicas" {
  type = string
}

variable "cert_manager_cainjector_replicas" {
  type = string
}

variable "kiali_replicas" {
  type = string
}

variable "stateful_resources_pxc_replicas" {
  type = string
}

variable "stateful_resources_proxysql_replicas" {
  type = string
}

variable "stateful_resources_pg_replicas" {
  type = string
}

variable "stateful_resources_pgbouncer_replicas" {
  type = string
}

variable "grafana_operator_replicas" {
  type = string
}
variable "opentelemetry_operator_replicas" {
  type = string
}

variable "grafana_replicas" {
  type = string
}

variable "alloy_gateway_replicas" {
  type = string
}

variable "kube_state_metrics_replicas" {
  type = string
}

variable "loki_backend_replicas" {
  type = string
}

variable "loki_chunks_cache_replicas" {
  type = string
}

variable "loki_gateway_replicas" {
  type = string
}

variable "loki_read_replicas" {
  type = string
}

variable "loki_results_cache_replicas" {
  type = string
}

variable "loki_write_replicas" {
  type = string
}

variable "loki_single_binary_replicas" {
  type = string
}

variable "mimir_alertmanager_replicas" {
  type = string
}

variable "mimir_chunks_cache_replicas" {
  type = string
}

variable "mimir_compactor_replicas" {
  type = string
}

variable "mimir_distributor_replicas" {
  type = string
}

variable "mimir_gateway_replicas" {
  type = string
}

variable "mimir_index_cache_replicas" {
  type = string
}

variable "mimir_ingester_replicas" {
  type = string
}

variable "mimir_metadata_cache_replicas" {
  type = string
}

variable "mimir_overrides_exporter_replicas" {
  type = string
}

variable "mimir_querier_replicas" {
  type = string
}

variable "mimir_query_frontend_replicas" {
  type = string
}

variable "mimir_query_scheduler_replicas" {
  type = string
}

variable "mimir_results_cache_replicas" {
  type = string
}

variable "mimir_ruler_replicas" {
  type = string
}

variable "mimir_store_gateway_replicas" {
  type = string
}

variable "tempo_compactor_replicas" {
  type = string
}

variable "tempo_distributor_replicas" {
  type = string
}

variable "tempo_gateway_replicas" {
  type = string
}

variable "tempo_ingester_replicas" {
  type = string
}

variable "tempo_memcached_replicas" {
  type = string
}

variable "tempo_querier_replicas" {
  type = string
}

variable "tempo_query_frontend_replicas" {
  type = string
}



variable "mimir_version" {
  type = string
}
variable "loki_version" {
  type = string
}
variable "tempo_version" {
  type = string
}
variable "prometheus_operator_crds_version" {
  type = string
}

variable "alloy_version" {
  type = string
}
variable "kube_state_metrics_version" {
  type = string
}
variable "grafana_exploretraces_plugin_version" {
  type = string
}
variable "grafana_operator_version" {
  type = string
}
variable "opentelemetry_operator_version" {
  type = string
}

variable "keycloak_replicas" {
  type = string
}
variable "keycloak_operator_replicas" {
  type = string
}
variable "keycloak_operator_version" {
  type = string
}
