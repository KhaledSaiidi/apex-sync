locals {
  node_details = {
    for name, node in local.nodes : name => {
      name      = name
      ip        = node.ip
      mac       = node.mac
      domain_id = libvirt_domain.node[name].id
      root_disk = {
        volume_id   = libvirt_volume.root[name].id
        serial      = node.root_disk_serial
        device_path = "/dev/disk/by-id/virtio-${node.root_disk_serial}"
      }
      data_disk = var.node_groups[node.group].data_disk_count > 0 ? {
        volume_id   = libvirt_volume.data["${name}-data-1"].id
        serial      = node.data_disk_serial
        device_path = "/dev/disk/by-id/virtio-${node.data_disk_serial}"
      } : null
    }
  }
}

output "control_plane_nodes" {
  description = "Control-plane VM metadata in reservation order."
  value       = [for node in local.active_nodes.control_plane : local.node_details[node.name]]
}

output "worker_nodes" {
  description = "Worker VM metadata in reservation order."
  value       = [for node in local.active_nodes.worker : local.node_details[node.name]]
}

output "network" {
  description = "NAT network and the address range reserved for MetalLB."
  value = {
    name                   = libvirt_network.talos.name
    cidr                   = local.network_cidr
    gateway_ip             = local.gateway_ip
    load_balancer_first_ip = cidrhost(var.network.cidr, var.network.load_balancer.first)
    load_balancer_last_ip  = cidrhost(var.network.cidr, var.network.load_balancer.last)
  }
}

output "release" {
  description = "Matching Talos installer and client release pins for the Ansible handoff."
  value = {
    talos_version      = var.release.talos_version
    kubernetes_version = var.release.kubernetes_version
    installer_image    = local.installer_image
    talosctl_url       = "${local.release_url}/talosctl-linux-amd64"
    talosctl_sha256    = var.release.talosctl_sha256
  }
}
