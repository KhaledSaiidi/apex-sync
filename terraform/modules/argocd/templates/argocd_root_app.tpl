apiVersion: argoproj.io/v1alpha1
kind: Application
metadata:
  name: ${gitops_root_app_name}
  namespace: ${argocd_namespace}
  labels:
    app.kubernetes.io/managed-by: terraform
    app.kubernetes.io/part-of: gitops-bootstrap
spec:
  project: ${gitops_root_app_project}
  source:
    repoURL: ${gitops_root_app_repo_url}
    targetRevision: ${gitops_root_app_target_revision}
    path: ${gitops_root_app_path}
    plugin:
      name: envsubstappofapp
      env:
        - name: argocd_chart_version
          value: "${argocd_chart_version}"
        - name: argocd_server_service_type
          value: "${argocd_server_service_type}"
        - name: argocd_reconciliation_timeout
          value: "${argocd_reconciliation_timeout}"
        - name: argocd_exec_timeout
          value: "${argocd_exec_timeout}"
        - name: argocd_repo_server_timeout_secs
          value: "${argocd_repo_server_timeout_secs}"
        - name: argocd_cmp_image
          value: "${argocd_cmp_image}"
        - name: cilium_chart_version
          value: "${cilium_chart_version}"
        - name: cilium_image_pull_policy
          value: "${cilium_image_pull_policy}"
        - name: cilium_ipam_mode
          value: "${cilium_ipam_mode}"
        - name: cilium_k8s_service_host
          value: "${cilium_k8s_service_host}"
        - name: cilium_k8s_service_port
          value: "${cilium_k8s_service_port}"
        - name: cilium_kube_proxy_replacement
          value: "${cilium_kube_proxy_replacement}"
        - name: cilium_socket_lb_host_namespace_only
          value: "${cilium_socket_lb_host_namespace_only}"
        - name: cilium_cni_exclusive
          value: "${cilium_cni_exclusive}"
        - name: cilium_hubble_enabled
          value: "${cilium_hubble_enabled}"
        - name: cilium_hubble_relay_enabled
          value: "${cilium_hubble_relay_enabled}"
        - name: cilium_hubble_ui_enabled
          value: "${cilium_hubble_ui_enabled}"
        - name: metallb_config_addresses_start
          value: "${metallb_addresses_start}"
        - name: metallb_config_addresses_end
          value: "${metallb_addresses_end}"
        - name: gitops_root_app_repo_url
          value: "${gitops_root_app_repo_url}"
        - name: gitops_root_app_target_revision
          value: "${gitops_root_app_target_revision}"
        - name: cert_manager_acme_email
          value: "${cert_manager_acme_email}"
        - name: cert_manager_acme_server
          value: "${cert_manager_acme_server}"
        - name: cert_manager_route53_region
          value: "${cert_manager_route53_region}"
        - name: cert_manager_route53_hosted_zone_id
          value: "${cert_manager_route53_hosted_zone_id}"
        - name: base_domain
          value: "${base_domain}"
        - name: public_gateway_dns_target
          value: "${public_gateway_dns_target}"
        - name: cert_manager_version
          value: "${cert_manager_version}"
        - name: external_dns_version
          value: "${external_dns_version}"
        - name: external_dns_txt_owner_id
          value: "${external_dns_txt_owner_id}"
        - name: istio_main_version
          value: "${istio_main_version}"
        - name: gateway_api_version
          value: "${gateway_api_version}"
        - name: kiali_version
          value: "${kiali_version}"
        - name: kyverno_version
          value: "${kyverno_version}"
        - name: metallb_version
          value: "${metallb_version}"
        - name: openebs_version
          value: "${openebs_version}"
        - name: reflector_version
          value: "${reflector_version}"
        - name: percona_pxc_operator_version
          value: "${percona_pxc_operator_version}"
        - name: percona_pxc_version
          value: "${percona_pxc_version}"
        - name: percona_pg_version
          value: "${percona_pg_version}"
        - name: stateful_resources_pg_database_name
          value: "${stateful_resources_pg_database_name}"
        - name: stateful_resources_pg_app_user
          value: "${stateful_resources_pg_app_user}"
        - name: stateful_resources_pg_app_secret_name
          value: "${stateful_resources_pg_app_secret_name}"
        - name: stateful_resources_pg_app_reflection_namespaces
          value: "${stateful_resources_pg_app_reflection_namespaces}"
        - name: stateful_resources_pg_backup_bucket
          value: "${stateful_resources_pg_backup_bucket}"
        - name: stateful_resources_pg_backup_key_name
          value: "${stateful_resources_pg_backup_key_name}"
        - name: stateful_resources_pg_backup_secret_name
          value: "${stateful_resources_pg_backup_secret_name}"
        - name: stateful_resources_pg_backup_schedule_full
          value: "${stateful_resources_pg_backup_schedule_full}"
        - name: stateful_resources_pg_backup_retention_full
          value: "${stateful_resources_pg_backup_retention_full}"
        - name: stateful_resources_pg_backup_retention_full_type
          value: "${stateful_resources_pg_backup_retention_full_type}"
        - name: garage_version
          value: "${garage_version}"
        - name: kyverno_admission_controller_replicas
          value: "${kyverno_admission_controller_replicas}"
        - name: kyverno_background_controller_replicas
          value: "${kyverno_background_controller_replicas}"
        - name: kyverno_cleanup_controller_replicas
          value: "${kyverno_cleanup_controller_replicas}"
        - name: kyverno_reports_controller_replicas
          value: "${kyverno_reports_controller_replicas}"
        - name: reflector_min_replicas
          value: "${reflector_min_replicas}"
        - name: reflector_max_replicas
          value: "${reflector_max_replicas}"
        - name: stateful_operator_replicas
          value: "${stateful_operator_replicas}"
        - name: stateful_operator_pg_replicas
          value: "${stateful_operator_pg_replicas}"
        - name: garage_replication_factor
          value: "${garage_replication_factor}"
        - name: garage_replicas
          value: "${garage_replicas}"
        - name: istiod_replicas
          value: "${istiod_replicas}"
        - name: openebs_localpv_replicas
          value: "${openebs_localpv_replicas}"
        - name: public_gateway_replicas
          value: "${public_gateway_replicas}"
        - name: public_gateway_min_replicas
          value: "${public_gateway_min_replicas}"
        - name: public_gateway_max_replicas
          value: "${public_gateway_max_replicas}"
        - name: cert_manager_replicas
          value: "${cert_manager_replicas}"
        - name: cert_manager_webhook_replicas
          value: "${cert_manager_webhook_replicas}"
        - name: cert_manager_cainjector_replicas
          value: "${cert_manager_cainjector_replicas}"
        - name: kiali_replicas
          value: "${kiali_replicas}"
        - name: stateful_resources_anti_affinity
          value: "${stateful_resources_anti_affinity}"
        - name: stateful_resources_pxc_replicas
          value: "${stateful_resources_pxc_replicas}"
        - name: stateful_resources_proxysql_replicas
          value: "${stateful_resources_proxysql_replicas}"
        - name: stateful_resources_pg_replicas
          value: "${stateful_resources_pg_replicas}"
        - name: stateful_resources_pgbouncer_replicas
          value: "${stateful_resources_pgbouncer_replicas}"
        - name: grafana_operator_replicas
          value: "${grafana_operator_replicas}"
        - name: opentelemetry_operator_replicas
          value: "${opentelemetry_operator_replicas}"
        - name: grafana_replicas
          value: "${grafana_replicas}"
        - name: alloy_gateway_replicas
          value: "${alloy_gateway_replicas}"
        - name: kube_state_metrics_replicas
          value: "${kube_state_metrics_replicas}"
        - name: loki_backend_replicas
          value: "${loki_backend_replicas}"
        - name: loki_chunks_cache_replicas
          value: "${loki_chunks_cache_replicas}"
        - name: loki_gateway_replicas
          value: "${loki_gateway_replicas}"
        - name: loki_read_replicas
          value: "${loki_read_replicas}"
        - name: loki_results_cache_replicas
          value: "${loki_results_cache_replicas}"
        - name: loki_write_replicas
          value: "${loki_write_replicas}"
        - name: loki_single_binary_replicas
          value: "${loki_single_binary_replicas}"
        - name: mimir_alertmanager_replicas
          value: "${mimir_alertmanager_replicas}"
        - name: mimir_chunks_cache_replicas
          value: "${mimir_chunks_cache_replicas}"
        - name: mimir_compactor_replicas
          value: "${mimir_compactor_replicas}"
        - name: mimir_distributor_replicas
          value: "${mimir_distributor_replicas}"
        - name: mimir_gateway_replicas
          value: "${mimir_gateway_replicas}"
        - name: mimir_index_cache_replicas
          value: "${mimir_index_cache_replicas}"
        - name: mimir_ingester_replicas
          value: "${mimir_ingester_replicas}"
        - name: mimir_metadata_cache_replicas
          value: "${mimir_metadata_cache_replicas}"
        - name: mimir_overrides_exporter_replicas
          value: "${mimir_overrides_exporter_replicas}"
        - name: mimir_querier_replicas
          value: "${mimir_querier_replicas}"
        - name: mimir_query_frontend_replicas
          value: "${mimir_query_frontend_replicas}"
        - name: mimir_query_scheduler_replicas
          value: "${mimir_query_scheduler_replicas}"
        - name: mimir_results_cache_replicas
          value: "${mimir_results_cache_replicas}"
        - name: mimir_ruler_replicas
          value: "${mimir_ruler_replicas}"
        - name: mimir_store_gateway_replicas
          value: "${mimir_store_gateway_replicas}"
        - name: tempo_compactor_replicas
          value: "${tempo_compactor_replicas}"
        - name: tempo_distributor_replicas
          value: "${tempo_distributor_replicas}"
        - name: tempo_gateway_replicas
          value: "${tempo_gateway_replicas}"
        - name: tempo_ingester_replicas
          value: "${tempo_ingester_replicas}"
        - name: tempo_memcached_replicas
          value: "${tempo_memcached_replicas}"
        - name: tempo_querier_replicas
          value: "${tempo_querier_replicas}"
        - name: tempo_query_frontend_replicas
          value: "${tempo_query_frontend_replicas}"
        - name: keycloak_replicas
          value: "${keycloak_replicas}"
        - name: keycloak_operator_replicas
          value: "${keycloak_operator_replicas}"
        - name: mimir_version
          value: "${mimir_version}"
        - name: loki_version
          value: "${loki_version}"
        - name: tempo_version
          value: "${tempo_version}"
        - name: prometheus_operator_crds_version
          value: "${prometheus_operator_crds_version}"
        - name: alloy_version
          value: "${alloy_version}"
        - name: kube_state_metrics_version
          value: "${kube_state_metrics_version}"
        - name: grafana_exploretraces_plugin_version
          value: "${grafana_exploretraces_plugin_version}"
        - name: grafana_operator_version
          value: "${grafana_operator_version}"
        - name: opentelemetry_operator_version
          value: "${opentelemetry_operator_version}"
        - name: keycloak_operator_version
          value: "${keycloak_operator_version}"
%{ for name, value in testkube_sample_env ~}
        - name: ${name}
          value: "${value}"
%{ endfor ~}
%{ for name, value in resource_env ~}
        - name: ${name}
          value: "${value}"
%{ endfor ~}
%{ for name, value in observability_env ~}
        - name: ${name}
          value: "${value}"
%{ endfor ~}
  destination:
    server: ${gitops_root_app_destination_server}
    namespace: ${gitops_root_app_destination_namespace}
  ignoreDifferences:
    - group: argoproj.io
      kind: Application
      name: kyverno
      jsonPointers:
        - /metadata/finalizers
  syncPolicy:
    automated:
      prune: true
      selfHeal: true
    retry:
      limit: 10
      backoff:
        duration: 5s
        factor: 2
        maxDuration: 3m
    syncOptions:
      - CreateNamespace=true
