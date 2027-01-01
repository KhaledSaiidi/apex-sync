locals {
  config_files = sort(fileset(local.repo_root, "override-config/*.y*ml"))
  config       = merge([for file in local.config_files : yamldecode(file("${local.repo_root}/${file}"))]...)

  # Garage requires a distinct node per replica. The two-VM lab cannot
  # provide three failure domains for Garage or Percona.
  two_node_lab = local.custom_config.talos_control_plane_count + local.custom_config.talos_worker_count == 2
  lab_config = local.two_node_lab ? {
    garage_replicas                       = "1"
    garage_replication_factor             = "1"
    stateful_resources_pg_replicas        = "1"
    stateful_resources_pgbouncer_replicas = "1"
    keycloak_replicas                     = "1"
  } : {}

  # Talos starts with neither Flannel nor kube-proxy. Cilium reaches the API
  # through the node-local KubePrism listener configured by the Talos play.
  platform_config = merge(local.config, local.lab_config, {
    base_domain                      = coalesce(var.talos_base_domain, local.config.base_domain)
    public_gateway_dns_target        = coalesce(var.talos_public_gateway_dns_target, local.config.public_gateway_dns_target)
    external_dns_txt_owner_id        = var.talos_base_domain != "" ? var.cluster_name : local.config.external_dns_txt_owner_id
    stateful_resources_anti_affinity = local.two_node_lab ? "none" : "kubernetes.io/hostname"
    cilium_ipam_mode                 = "kubernetes"
    cilium_k8s_service_host          = "localhost"
    cilium_k8s_service_port          = "7445"
    cilium_kube_proxy_replacement    = "true"
    argocd_server_service_type       = "ClusterIP"
    metallb_addresses_start          = module.talos_libvirt.network.load_balancer_first_ip
    metallb_addresses_end            = module.talos_libvirt.network.load_balancer_last_ip
    gitops_root_app_path             = "gitops/argo-apps/overlays/talos/root"
    gitops_root_app_target_revision  = coalesce(var.talos_gitops_target_revision, local.config.talos_gitops_target_revision, local.config.gitops_root_app_target_revision)
  })

  cilium_values_template = file("${local.repo_root}/gitops/apps/cilium-talos/values.yaml")
  argocd_templates       = "${path.root}/../../modules/argocd/templates"
}

resource "local_file" "cilium_values" {
  filename        = "${terraform_data.artifacts.output}/cilium-values.yaml"
  file_permission = "0600"
  content = templatestring(local.cilium_values_template, {
    for key, value in local.platform_config : "ARGOCD_ENV_${key}" => value if startswith(key, "cilium_")
  })
}

resource "local_file" "argocd_values" {
  filename        = "${terraform_data.artifacts.output}/argocd-values.yaml"
  file_permission = "0600"
  content = templatefile("${local.argocd_templates}/argocd_values.tpl", merge(local.platform_config, {
    argocd_namespace = "argocd"
  }))
}

resource "local_file" "argocd_root_app" {
  filename        = "${terraform_data.artifacts.output}/argocd-root-app.yaml"
  file_permission = "0600"
  content = templatefile("${local.argocd_templates}/argocd_root_app.tpl", merge(local.platform_config, {
    argocd_namespace                      = "argocd"
    gitops_root_app_name                  = "app-of-apps"
    gitops_root_app_project               = "default"
    gitops_root_app_destination_server    = "https://kubernetes.default.svc"
    gitops_root_app_destination_namespace = "argocd"
    resource_env                          = { for key, value in local.platform_config : key => tostring(value) if startswith(key, "resource_") }
    observability_env                     = { for key, value in local.platform_config : key => tostring(value) if startswith(key, "observability_") }
    testkube_sample_env                   = { for key, value in local.platform_config : key => tostring(value) if startswith(key, "testkube_sample_") }
  }))
}

resource "local_sensitive_file" "platform_vars" {
  filename        = "${terraform_data.artifacts.output}/platform-vars.yaml"
  file_permission = "0600"
  content = templatefile("${path.root}/../../modules/bootstrap_ansible/templates/ansible_vars.tpl", merge(local.platform_config, {
    kubeconfig_local_path               = local.kubeconfig_path
    kubernetes_api_dns_name             = local.talos_bootstrap.public_api_dns_name
    kubernetes_api_kubeconfig_path      = "${local.artifacts_dir}/remote-kubeconfig.yaml"
    kubernetes_api_oidc_kubeconfig_path = local.oidc_kubeconfig_path
    kubernetes_api_oidc_issuer_url      = local.talos_bootstrap.oidc_issuer_url
    cluster_name                        = var.cluster_name
    argocd_values_local_path            = local_file.argocd_values.filename
    gitops_root_app_manifest_path       = local_file.argocd_root_app.filename
    github_app_id                       = var.github_app_id
    github_app_installation_id          = var.github_app_installation_id
    github_app_private_key              = var.github_app_private_key
    aws_access_key_id                   = var.aws_access_key_id
    aws_secret_access_key               = var.aws_secret_access_key
  }))
}
