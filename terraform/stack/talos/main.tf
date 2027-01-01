module "talos_libvirt" {
  source = "../../modules/talos_libvirt"

  deployment_name   = var.cluster_name
  storage_base_path = local.custom_config.talos_storage_base_path

  release = {
    talos_version      = local.custom_config.talos_version
    kubernetes_version = local.custom_config.talos_kubernetes_version
    kernel_sha256      = local.custom_config.talos_kernel_sha256
    initramfs_sha256   = local.custom_config.talos_initramfs_sha256
    talosctl_sha256    = local.custom_config.talosctl_sha256
    installer_sha256   = local.custom_config.talos_installer_sha256
  }

  network = merge({ cidr = local.custom_config.talos_network_cidr }, {
    for allocation in ["control_plane", "worker", "dhcp", "load_balancer"] : allocation => {
      first = local.custom_config["talos_${allocation}_first_host"]
      last  = local.custom_config["talos_${allocation}_last_host"]
    }
  })

  node_groups = {
    for group in ["control_plane", "worker"] : group => {
      count           = local.custom_config["talos_${group}_count"]
      vcpus           = local.custom_config["talos_${group}_vcpus"]
      memory_mib      = local.custom_config["talos_${group}_memory_mib"]
      root_disk_gib   = local.custom_config["talos_${group}_root_disk_gib"]
      data_disk_count = local.custom_config["talos_${group}_data_disk_count"]
      data_disk_gib   = local.custom_config["talos_${group}_data_disk_gib"]
    }
  }
}

locals {
  repo_root            = abspath("${path.root}/../../../")
  custom_config        = yamldecode(file("${local.repo_root}/override-config/talos.yaml"))
  artifacts_dir        = abspath("${path.root}/artifacts/${terraform.workspace}/${var.cluster_name}")
  kubeconfig_path      = "${local.artifacts_dir}/kubeconfig"
  oidc_kubeconfig_path = "${local.artifacts_dir}/kubectl-oidc-kubeconfig.yaml"

  talos_bootstrap = {
    cluster_name        = var.cluster_name
    state_dir           = "${local.artifacts_dir}/machine-config"
    kubeconfig_path     = local.kubeconfig_path
    api_host            = module.talos_libvirt.network.gateway_ip
    api_port            = 7443
    public_api_dns_name = "${local.config.kubernetes_api_subdomain}.${local.platform_config.base_domain}"
    oidc_issuer_url     = "https://keycloak.${local.platform_config.base_domain}/realms/oidc"
    cilium_values_path  = local_file.cilium_values.filename
    control_plane       = module.talos_libvirt.control_plane_nodes
    workers             = module.talos_libvirt.worker_nodes
    release             = module.talos_libvirt.release
  }
}
