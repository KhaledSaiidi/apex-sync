variable "cluster_name" {
  type = string
}

variable "kubeconfig_path" {
  type = string
}

variable "kubernetes_api_dns_name" {
  type = string
}

variable "node_image" {
  type = string
}

variable "control_plane_count" {
  type    = number
  default = 3

  validation {
    condition     = var.control_plane_count >= 1 && var.control_plane_count == floor(var.control_plane_count)
    error_message = "Kind control_plane_count must be a positive integer."
  }
}

variable "worker_count" {
  type    = number
  default = 3

  validation {
    condition     = var.worker_count >= 1 && var.worker_count == floor(var.worker_count)
    error_message = "Kind worker_count must be a positive integer."
  }
}
