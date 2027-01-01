locals {
  artifacts_dir                       = abspath("${path.root}/artifacts")
  repo_root                           = abspath("${path.root}/../../../")
  custom_config_files                 = sort(fileset(local.repo_root, "override-config/*.y*ml"))
  custom_config                       = merge([for file in local.custom_config_files : yamldecode(file("${local.repo_root}/${file}"))]...)
  resource_env                        = { for key, value in local.custom_config : key => tostring(value) if startswith(key, "resource_") }
  observability_env                   = { for key, value in local.custom_config : key => tostring(value) if startswith(key, "observability_") }
  testkube_sample_env                 = { for key, value in local.custom_config : key => tostring(value) if startswith(key, "testkube_sample_") }
  kubeconfig_path                     = startswith(pathexpand(var.kubeconfig_path), "/") ? pathexpand(var.kubeconfig_path) : abspath("${path.root}/${pathexpand(var.kubeconfig_path)}")
  kind_api_host                       = var.kind_control_plane_count > 1 ? "${var.cluster_name}-external-load-balancer" : "${var.cluster_name}-control-plane"
  cilium_k8s_service_host             = coalesce(var.cilium_k8s_service_host, local.kind_api_host)
  kubernetes_api_dns_name             = "${var.kubernetes_api_subdomain}.${var.base_domain}"
  kubernetes_api_kubeconfig_path      = "${dirname(local.kubeconfig_path)}/kind-api-kubeconfig.yaml"
  kubernetes_api_oidc_kubeconfig_path = "${local.artifacts_dir}/kubectl-oidc-kubeconfig.yaml"
  kubernetes_api_oidc_issuer_url      = "https://keycloak.${var.base_domain}/realms/oidc"
  bootstrap_sources_files             = sort(concat(["ansible.cfg"], tolist(fileset(local.repo_root, "ansible/**/*.yml")), tolist(fileset(local.repo_root, "ansible/**/*.yaml"))))
  bootstrap_sources_sha256            = sha256(join("", [for file in local.bootstrap_sources_files : filesha256("${local.repo_root}/${file}")]))
  bootstrap_artifacts_sha256 = sha256(join("", [
    module.argocd.argocd_values_sha256,
    module.argocd.argocd_root_app_sha256
  ]))
}
resource "null_resource" "artifacts_dir" {
  provisioner "local-exec" {
    command = "mkdir -p '${local.artifacts_dir}'"
  }
}

module "kind" {
  count                   = var.cluster_type == "kind" ? 1 : 0
  source                  = "../../modules/kind"
  cluster_name            = var.cluster_name
  kubeconfig_path         = local.kubeconfig_path
  kubernetes_api_dns_name = local.kubernetes_api_dns_name
  node_image              = var.kubernetes_node_image
  control_plane_count     = var.kind_control_plane_count
  worker_count            = var.kind_worker_count
}

moved {
  from = module.kind
  to   = module.kind[0]
}

module "argocd" {
  source = "../../modules/argocd"

  artifacts_dir                                    = local.artifacts_dir
  project_name                                     = var.project_name
  argocd_reconciliation_timeout                    = var.argocd_reconciliation_timeout
  argocd_exec_timeout                              = var.argocd_exec_timeout
  argocd_repo_server_timeout_secs                  = var.argocd_repo_server_timeout_secs
  argocd_server_service_type                       = var.argocd_server_service_type
  argocd_chart_version                             = var.argocd_chart_version
  cilium_chart_version                             = var.cilium_chart_version
  cilium_image_pull_policy                         = var.cilium_image_pull_policy
  cilium_ipam_mode                                 = var.cilium_ipam_mode
  cilium_k8s_service_host                          = local.cilium_k8s_service_host
  cilium_k8s_service_port                          = var.cilium_k8s_service_port
  cilium_kube_proxy_replacement                    = var.cilium_kube_proxy_replacement
  cilium_socket_lb_host_namespace_only             = var.cilium_socket_lb_host_namespace_only
  cilium_cni_exclusive                             = var.cilium_cni_exclusive
  cilium_hubble_enabled                            = var.cilium_hubble_enabled
  cilium_hubble_relay_enabled                      = var.cilium_hubble_relay_enabled
  cilium_hubble_ui_enabled                         = var.cilium_hubble_ui_enabled
  gitops_root_app_repo_url                         = var.gitops_root_app_repo_url
  gitops_root_app_target_revision                  = var.gitops_root_app_target_revision
  gitops_root_app_path                             = var.gitops_root_app_path
  metallb_addresses_start                          = var.metallb_addresses_start
  metallb_addresses_end                            = var.metallb_addresses_end
  argocd_cmp_image                                 = var.argocd_cmp_image
  cert_manager_acme_email                          = var.cert_manager_acme_email
  cert_manager_acme_server                         = var.cert_manager_acme_server
  cert_manager_route53_region                      = var.cert_manager_route53_region
  cert_manager_route53_hosted_zone_id              = var.cert_manager_route53_hosted_zone_id
  base_domain                                      = var.base_domain
  public_gateway_dns_target                        = var.public_gateway_dns_target
  cert_manager_version                             = var.cert_manager_version
  external_dns_version                             = var.external_dns_version
  external_dns_txt_owner_id                        = var.external_dns_txt_owner_id
  istio_main_version                               = var.istio_main_version
  gateway_api_version                              = var.gateway_api_version
  kiali_version                                    = var.kiali_version
  kyverno_version                                  = var.kyverno_version
  metallb_version                                  = var.metallb_version
  openebs_version                                  = var.openebs_version
  reflector_version                                = var.reflector_version
  percona_pxc_operator_version                     = var.percona_pxc_operator_version
  percona_pxc_version                              = var.percona_pxc_version
  percona_pg_version                               = var.percona_pg_version
  stateful_resources_pg_database_name              = var.stateful_resources_pg_database_name
  stateful_resources_pg_app_user                   = var.stateful_resources_pg_app_user
  stateful_resources_pg_app_secret_name            = var.stateful_resources_pg_app_secret_name
  stateful_resources_pg_app_reflection_namespaces  = var.stateful_resources_pg_app_reflection_namespaces
  stateful_resources_pg_backup_bucket              = var.stateful_resources_pg_backup_bucket
  stateful_resources_pg_backup_key_name            = var.stateful_resources_pg_backup_key_name
  stateful_resources_pg_backup_secret_name         = var.stateful_resources_pg_backup_secret_name
  stateful_resources_pg_backup_schedule_full       = var.stateful_resources_pg_backup_schedule_full
  stateful_resources_pg_backup_retention_full      = var.stateful_resources_pg_backup_retention_full
  stateful_resources_pg_backup_retention_full_type = var.stateful_resources_pg_backup_retention_full_type
  garage_version                                   = var.garage_version
  kyverno_admission_controller_replicas            = var.kyverno_admission_controller_replicas
  kyverno_background_controller_replicas           = var.kyverno_background_controller_replicas
  kyverno_cleanup_controller_replicas              = var.kyverno_cleanup_controller_replicas
  kyverno_reports_controller_replicas              = var.kyverno_reports_controller_replicas
  reflector_min_replicas                           = var.reflector_min_replicas
  reflector_max_replicas                           = var.reflector_max_replicas
  stateful_operator_replicas                       = var.stateful_operator_replicas
  stateful_operator_pg_replicas                    = var.stateful_operator_pg_replicas
  garage_replication_factor                        = var.garage_replication_factor
  garage_replicas                                  = var.garage_replicas
  istiod_replicas                                  = var.istiod_replicas
  openebs_localpv_replicas                         = var.openebs_localpv_replicas
  public_gateway_replicas                          = var.public_gateway_replicas
  public_gateway_min_replicas                      = var.public_gateway_min_replicas
  public_gateway_max_replicas                      = var.public_gateway_max_replicas
  cert_manager_replicas                            = var.cert_manager_replicas
  cert_manager_webhook_replicas                    = var.cert_manager_webhook_replicas
  cert_manager_cainjector_replicas                 = var.cert_manager_cainjector_replicas
  kiali_replicas                                   = var.kiali_replicas
  stateful_resources_pxc_replicas                  = var.stateful_resources_pxc_replicas
  stateful_resources_proxysql_replicas             = var.stateful_resources_proxysql_replicas
  stateful_resources_pg_replicas                   = var.stateful_resources_pg_replicas
  stateful_resources_pgbouncer_replicas            = var.stateful_resources_pgbouncer_replicas
  grafana_operator_replicas                        = var.grafana_operator_replicas
  opentelemetry_operator_replicas                  = var.opentelemetry_operator_replicas
  grafana_replicas                                 = var.grafana_replicas
  alloy_gateway_replicas                           = var.alloy_gateway_replicas
  kube_state_metrics_replicas                      = var.kube_state_metrics_replicas
  loki_backend_replicas                            = var.loki_backend_replicas
  loki_chunks_cache_replicas                       = var.loki_chunks_cache_replicas
  loki_gateway_replicas                            = var.loki_gateway_replicas
  loki_read_replicas                               = var.loki_read_replicas
  loki_results_cache_replicas                      = var.loki_results_cache_replicas
  loki_write_replicas                              = var.loki_write_replicas
  loki_single_binary_replicas                      = var.loki_single_binary_replicas
  mimir_alertmanager_replicas                      = var.mimir_alertmanager_replicas
  mimir_chunks_cache_replicas                      = var.mimir_chunks_cache_replicas
  mimir_compactor_replicas                         = var.mimir_compactor_replicas
  mimir_distributor_replicas                       = var.mimir_distributor_replicas
  mimir_gateway_replicas                           = var.mimir_gateway_replicas
  mimir_index_cache_replicas                       = var.mimir_index_cache_replicas
  mimir_ingester_replicas                          = var.mimir_ingester_replicas
  mimir_metadata_cache_replicas                    = var.mimir_metadata_cache_replicas
  mimir_overrides_exporter_replicas                = var.mimir_overrides_exporter_replicas
  mimir_querier_replicas                           = var.mimir_querier_replicas
  mimir_query_frontend_replicas                    = var.mimir_query_frontend_replicas
  mimir_query_scheduler_replicas                   = var.mimir_query_scheduler_replicas
  mimir_results_cache_replicas                     = var.mimir_results_cache_replicas
  mimir_ruler_replicas                             = var.mimir_ruler_replicas
  mimir_store_gateway_replicas                     = var.mimir_store_gateway_replicas
  tempo_compactor_replicas                         = var.tempo_compactor_replicas
  tempo_distributor_replicas                       = var.tempo_distributor_replicas
  tempo_gateway_replicas                           = var.tempo_gateway_replicas
  tempo_ingester_replicas                          = var.tempo_ingester_replicas
  tempo_memcached_replicas                         = var.tempo_memcached_replicas
  tempo_querier_replicas                           = var.tempo_querier_replicas
  tempo_query_frontend_replicas                    = var.tempo_query_frontend_replicas
  keycloak_replicas                                = var.keycloak_replicas
  keycloak_operator_replicas                       = var.keycloak_operator_replicas
  resource_env                                     = local.resource_env
  observability_env                                = local.observability_env
  testkube_sample_env                              = local.testkube_sample_env
  mimir_version                                    = var.mimir_version
  loki_version                                     = var.loki_version
  tempo_version                                    = var.tempo_version
  prometheus_operator_crds_version                 = var.prometheus_operator_crds_version
  alloy_version                                    = var.alloy_version
  kube_state_metrics_version                       = var.kube_state_metrics_version
  grafana_exploretraces_plugin_version             = var.grafana_exploretraces_plugin_version
  grafana_operator_version                         = var.grafana_operator_version
  opentelemetry_operator_version                   = var.opentelemetry_operator_version
  keycloak_operator_version                        = var.keycloak_operator_version
  depends_on = [
    null_resource.artifacts_dir,
    module.kind
  ]
}

module "bootstrap_ansible" {
  source                               = "../../modules/bootstrap_ansible"
  artifacts_dir                        = local.artifacts_dir
  argocd_root_app_path                 = module.argocd.argocd_root_app_path
  argocd_values_path                   = module.argocd.argocd_values_path
  kubeconfig_path                      = local.kubeconfig_path
  kubernetes_api_dns_name              = local.kubernetes_api_dns_name
  kubernetes_api_kubeconfig_path       = local.kubernetes_api_kubeconfig_path
  kubernetes_api_oidc_kubeconfig_path  = local.kubernetes_api_oidc_kubeconfig_path
  kubernetes_api_oidc_issuer_url       = local.kubernetes_api_oidc_issuer_url
  ansible_python_interpreter           = var.ansible_python_interpreter
  project_name                         = var.project_name
  cluster_name                         = var.cluster_name
  gitops_root_app_repo_url             = var.gitops_root_app_repo_url
  github_app_id                        = var.github_app_id
  github_app_installation_id           = var.github_app_installation_id
  github_app_private_key               = var.github_app_private_key
  aws_access_key_id                    = var.aws_access_key_id
  aws_secret_access_key                = var.aws_secret_access_key
  argocd_chart_version                 = var.argocd_chart_version
  cilium_chart_version                 = var.cilium_chart_version
  cilium_image_pull_policy             = var.cilium_image_pull_policy
  cilium_ipam_mode                     = var.cilium_ipam_mode
  cilium_k8s_service_host              = local.cilium_k8s_service_host
  cilium_k8s_service_port              = var.cilium_k8s_service_port
  cilium_kube_proxy_replacement        = var.cilium_kube_proxy_replacement
  cilium_socket_lb_host_namespace_only = var.cilium_socket_lb_host_namespace_only
  cilium_cni_exclusive                 = var.cilium_cni_exclusive
  cilium_hubble_enabled                = var.cilium_hubble_enabled
  cilium_hubble_relay_enabled          = var.cilium_hubble_relay_enabled
  cilium_hubble_ui_enabled             = var.cilium_hubble_ui_enabled
  requirements_path                    = "${local.repo_root}/ansible/requirements.yml"
  playbook_path                        = "${local.repo_root}/ansible/playbooks/bootstrap.yml"
  bootstrap_sources_sha256             = local.bootstrap_sources_sha256
  bootstrap_artifacts_sha256           = local.bootstrap_artifacts_sha256
  working_directory                    = local.repo_root
  depends_on = [
    module.kind
  ]
}
