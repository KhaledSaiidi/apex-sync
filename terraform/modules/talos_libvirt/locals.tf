locals {
  bytes_per_gib = 1024 * 1024 * 1024
  network_cidr  = "${cidrhost(var.network.cidr, 0)}/${split("/", var.network.cidr)[1]}"
  gateway_ip    = cidrhost(var.network.cidr, 1)
  mac_prefix    = "02:${join(":", regexall("..", substr(sha256(var.deployment_name), 0, 6)))}"
  pool_name     = "${var.deployment_name}-talos"

  role_definitions = {
    control_plane = { label = "cp", mac_group = 0, range = var.network.control_plane }
    worker        = { label = "worker", mac_group = 1, range = var.network.worker }
  }

  # Reserve the configured slots up front. Node counts can change within these
  # ranges without changing the network XML or existing nodes' addresses.
  reservations = {
    for group, role in local.role_definitions : group => [
      for slot in range(role.range.last - role.range.first + 1) : {
        name = format("%s-%s-%d", var.deployment_name, role.label, slot + 1)
        ip   = cidrhost(var.network.cidr, role.range.first + slot)
        mac  = format("%s:%02x:%02x", local.mac_prefix, role.mac_group, slot + 1)
      }
    ]
  }

  active_nodes = {
    for group, reservations in local.reservations : group => [
      for slot, reservation in reservations : reservation if slot < var.node_groups[group].count
    ]
  }

  nodes = merge([
    for group, nodes in local.active_nodes : {
      for node in nodes : node.name => merge(node, {
        group            = group
        root_disk_serial = "apex-${substr(sha256(node.name), 0, 15)}"
        data_disk_serial = "apex-${substr(sha256("${node.name}-data-1"), 0, 15)}"
      })
    }
  ]...)

  data_disks = merge([
    for name, node in local.nodes : {
      for disk in range(var.node_groups[node.group].data_disk_count) :
      "${name}-data-${disk + 1}" => var.node_groups[node.group].data_disk_gib
    }
  ]...)

  network_allocations = [var.network.control_plane, var.network.worker, var.network.dhcp, var.network.load_balancer]
  dhcp_first_ip       = cidrhost(var.network.cidr, var.network.dhcp.first)
  dhcp_last_ip        = cidrhost(var.network.cidr, var.network.dhcp.last)

  pxe_dir     = "/var/lib/libvirt/pxe/apex-sync/${var.deployment_name}-${terraform_data.pxe_directory.id}"
  release_url = "https://github.com/siderolabs/talos/releases/download/${var.release.talos_version}"
  boot_revision = substr(sha256(jsonencode({
    release_url = local.release_url
    kernel      = var.release.kernel_sha256
    initramfs   = var.release.initramfs_sha256
  })), 0, 20)

  # Image Factory's empty schematic matches the stock boot assets.
  installer_image = "factory.talos.dev/metal-installer/376567988ad370138ad8b2698212367b8edcb69b5fd68c80be1f2ec7d603b4ba:${var.release.talos_version}@sha256:${var.release.installer_sha256}"
}
