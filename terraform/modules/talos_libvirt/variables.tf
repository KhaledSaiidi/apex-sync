variable "deployment_name" {
  description = "Unique deployment name on the local libvirt host."
  type        = string
  nullable    = false

  validation {
    condition     = can(regex("^[a-z0-9]([a-z0-9-]{0,50}[a-z0-9])?$", var.deployment_name))
    error_message = "The deployment name must be a lowercase DNS label of at most 52 characters so VM names fit the DNS label limit."
  }
}

variable "storage_base_path" {
  description = "Absolute host directory containing the deployment's libvirt storage pool."
  type        = string
  default     = "/var/lib/libvirt/images"
  nullable    = false

  validation {
    condition = (
      startswith(var.storage_base_path, "/") &&
      trim(var.storage_base_path, "/") != "" &&
      !contains(split("/", var.storage_base_path), "..")
    )
    error_message = "The storage base path must be an absolute directory below the filesystem root."
  }
}

variable "release" {
  description = "Talos and Kubernetes version pins and SHA-256 digests for the AMD64 assets."
  type = object({
    talos_version      = string
    kubernetes_version = string
    kernel_sha256      = string
    initramfs_sha256   = string
    talosctl_sha256    = string
    installer_sha256   = string
  })
  nullable = false

  validation {
    condition = (
      can(regex("^v[0-9]+\\.[0-9]+\\.[0-9]+$", var.release.talos_version)) &&
      can(regex("^[0-9]+\\.[0-9]+\\.[0-9]+$", var.release.kubernetes_version))
    )
    error_message = "Use exact release versions such as v1.15.0 for Talos and 1.36.4 for Kubernetes."
  }

  validation {
    condition = alltrue([
      for digest in [var.release.kernel_sha256, var.release.initramfs_sha256, var.release.talosctl_sha256, var.release.installer_sha256] :
      can(regex("^[0-9a-f]{64}$", digest))
    ])
    error_message = "Every Talos SHA-256 digest must contain exactly 64 lowercase hexadecimal characters."
  }
}

variable "network" {
  description = "IPv4 NAT subnet and disjoint inclusive ranges of host offsets. Offset 1 belongs to the libvirt bridge."
  type = object({
    cidr          = string
    control_plane = object({ first = number, last = number })
    worker        = object({ first = number, last = number })
    dhcp          = object({ first = number, last = number })
    load_balancer = object({ first = number, last = number })
  })
  nullable = false

  validation {
    condition     = can(cidrnetmask(var.network.cidr))
    error_message = "The NAT network CIDR must be IPv4."
  }

  validation {
    condition = alltrue([
      for allocation in [var.network.control_plane, var.network.worker, var.network.dhcp, var.network.load_balancer] :
      allocation.first == floor(allocation.first) && allocation.last == floor(allocation.last) &&
      allocation.first >= 2 && allocation.first <= allocation.last &&
      try(cidrhost(var.network.cidr, allocation.last) != cidrhost(var.network.cidr, -1), false)
    ])
    error_message = "Each address range must use ordered whole-number offsets inside the subnet, excluding the network, bridge, and broadcast addresses."
  }

  validation {
    condition = alltrue([
      for allocation in [var.network.control_plane, var.network.worker] : allocation.last - allocation.first < 255
    ])
    error_message = "Each node reservation range supports up to 255 MAC addresses."
  }
}

variable "node_groups" {
  description = "VM sizing and counts for the control_plane and worker groups."
  type = map(object({
    count           = number
    vcpus           = number
    memory_mib      = number
    root_disk_gib   = number
    data_disk_count = optional(number, 0)
    data_disk_gib   = optional(number, 64)
  }))
  nullable = false

  validation {
    condition     = toset(keys(var.node_groups)) == toset(["control_plane", "worker"])
    error_message = "The node groups must be control_plane and worker."
  }

  validation {
    condition = alltrue([
      for group, profile in var.node_groups :
      profile.count == floor(profile.count) && profile.count >= (group == "control_plane" ? 1 : 0) &&
      profile.data_disk_count == floor(profile.data_disk_count) && profile.data_disk_count >= 0 &&
      alltrue([for size in [profile.vcpus, profile.memory_mib, profile.root_disk_gib, profile.data_disk_gib] : size >= 1 && size == floor(size)])
    ])
    error_message = "VM and data disk counts must be nonnegative integers, with at least one control-plane VM. CPU, memory, and disk sizes must be positive integers."
  }
}
