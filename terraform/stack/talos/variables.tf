variable "cluster_type" {
  type     = string
  default  = "talos"
  nullable = false

  validation {
    condition     = var.cluster_type == "talos"
    error_message = "This Terraform root manages Talos. Run scripts/bootstrap.sh to select the Kind stack."
  }
}

variable "cluster_name" {
  type    = string
  default = "apex-sync"
}
