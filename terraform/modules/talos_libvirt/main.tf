data "external" "ovmf" {
  program = ["bash", "${path.module}/scripts/find-ovmf.sh"]
}

resource "libvirt_pool" "talos" {
  name = local.pool_name
  type = "dir"

  target {
    path = "${trimsuffix(var.storage_base_path, "/")}/${local.pool_name}"
  }
}

resource "libvirt_volume" "root" {
  for_each = local.nodes

  name   = "${each.key}-root.qcow2"
  pool   = libvirt_pool.talos.name
  format = "qcow2"
  size   = var.node_groups[each.value.group].root_disk_gib * local.bytes_per_gib
}

resource "libvirt_volume" "data" {
  for_each = local.data_disks

  name   = "${each.key}.qcow2"
  pool   = libvirt_pool.talos.name
  format = "qcow2"
  size   = each.value * local.bytes_per_gib
}

resource "libvirt_network" "talos" {
  name      = "${var.deployment_name}-talos"
  mode      = "nat"
  addresses = [local.network_cidr]
  autostart = true

  dhcp {
    enabled = true
  }

  dns {
    enabled = true
  }

  # Native DHCP reservations and TFTP keep libvirt's lease tracking and its
  # dnsmasq confinement aware of the network's boot files.
  xml {
    xslt = templatefile("${path.module}/templates/network-pxe.xsl.tftpl", {
      pxe_dir      = local.pxe_dir
      first_ip     = local.dhcp_first_ip
      last_ip      = local.dhcp_last_ip
      reservations = concat(local.reservations.control_plane, local.reservations.worker)
    })
  }

  dnsmasq_options {
    options {
      option_name  = "dhcp-match"
      option_value = "set:efi,option:client-arch,7"
    }
    options {
      option_name  = "dhcp-match"
      option_value = "set:efi,option:client-arch,9"
    }
    options {
      option_name  = "dhcp-userclass"
      option_value = "set:ipxe,iPXE"
    }
    options {
      option_name  = "dhcp-match"
      option_value = "set:ipxe,175"
    }
    options {
      option_name  = "dhcp-boot"
      option_value = "tag:efi,tag:!ipxe,ipxe.efi,,${local.gateway_ip}"
    }
    options {
      option_name  = "dhcp-boot"
      option_value = "tag:ipxe,talos.ipxe,,${local.gateway_ip}"
    }
  }

  depends_on = [terraform_data.pxe_assets]
}

resource "libvirt_domain" "node" {
  for_each = local.nodes

  name      = each.key
  arch      = "x86_64"
  machine   = "q35"
  firmware  = data.external.ovmf.result.code
  vcpu      = var.node_groups[each.value.group].vcpus
  memory    = var.node_groups[each.value.group].memory_mib
  autostart = true
  running   = true

  cpu {
    mode = "host-passthrough"
  }

  nvram {
    file     = "/var/lib/libvirt/qemu/nvram/${each.key}_VARS.fd"
    template = data.external.ovmf.result.vars
  }

  disk {
    volume_id = libvirt_volume.root[each.key].id
  }

  dynamic "disk" {
    for_each = range(var.node_groups[each.value.group].data_disk_count)

    content {
      volume_id = libvirt_volume.data["${each.key}-data-${disk.value + 1}"].id
    }
  }

  network_interface {
    network_id     = libvirt_network.talos.id
    mac            = each.value.mac
    wait_for_lease = true
  }

  xml {
    xslt = templatefile("${path.module}/templates/uefi-bootorder.xsl.tftpl", {
      root_disk_serial = each.value.root_disk_serial
      data_disk_serial = each.value.data_disk_serial
    })
  }

  graphics {
    type           = "vnc"
    listen_type    = "address"
    listen_address = "127.0.0.1"
    autoport       = true
  }

  console {
    type        = "pty"
    target_type = "serial"
    target_port = "0"
  }
}
