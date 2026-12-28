resource "terraform_data" "pxe_directory" {
  input            = var.deployment_name
  triggers_replace = var.deployment_name

  lifecycle {
    precondition {
      condition = alltrue(flatten([
        for position, allocation in local.network_allocations : [
          for other in slice(local.network_allocations, position + 1, length(local.network_allocations)) :
          allocation.last < other.first || other.last < allocation.first
        ]
      ]))
      error_message = "Control-plane, worker, DHCP, and load-balancer address ranges must be disjoint."
    }

    precondition {
      condition = alltrue([
        for group, slots in local.reservations : var.node_groups[group].count <= length(slots)
      ])
      error_message = "Each node count must fit inside its reserved address range."
    }
  }

  provisioner "local-exec" {
    when        = destroy
    interpreter = ["bash", "-euc"]

    environment = {
      DEPLOYMENT_NAME = self.input
      DIRECTORY_ID    = self.id
    }

    command = <<-BASH
      [[ "$DEPLOYMENT_NAME" =~ ^[a-z0-9]([a-z0-9-]{0,50}[a-z0-9])?$ ]]
      [[ "$DIRECTORY_ID" =~ ^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$ ]]
      sudo -n rm -rf --one-file-system -- "/var/lib/libvirt/pxe/apex-sync/$DEPLOYMENT_NAME-$DIRECTORY_ID"
    BASH
  }
}

resource "terraform_data" "pxe_assets" {
  triggers_replace = {
    directory     = local.pxe_dir
    boot_revision = local.boot_revision
    gateway_ip    = local.gateway_ip
    script        = filesha256("${path.module}/scripts/stage-pxe.sh")
    template      = filesha256("${path.module}/templates/talos.ipxe.tftpl")
  }

  provisioner "local-exec" {
    # Passing the path via the environment keeps checkout paths with spaces safe.
    command = "bash \"$PXE_STAGE_SCRIPT\""

    environment = {
      PXE_STAGE_SCRIPT = abspath("${path.module}/scripts/stage-pxe.sh")
      PXE_DIR          = local.pxe_dir
      RELEASE_URL      = local.release_url
      BOOT_REVISION    = local.boot_revision
      KERNEL_SHA256    = var.release.kernel_sha256
      INITRAMFS_SHA256 = var.release.initramfs_sha256
      IPXE_SCRIPT = templatefile("${path.module}/templates/talos.ipxe.tftpl", {
        gateway_ip    = local.gateway_ip
        boot_revision = local.boot_revision
      })
    }
  }
}
