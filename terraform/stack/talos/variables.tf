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

variable "github_app_id" {
  type = string
}

variable "github_app_installation_id" {
  type = string
}

variable "github_app_private_key" {
  type      = string
  sensitive = true
}

variable "aws_access_key_id" {
  type      = string
  sensitive = true
}

variable "aws_secret_access_key" {
  type      = string
  sensitive = true
}

variable "talos_base_domain" {
  description = "Optional isolated Talos DNS zone."
  type        = string
  default     = ""
}

variable "talos_public_gateway_dns_target" {
  description = "Optional isolated Talos gateway address."
  type        = string
  default     = ""
}

variable "talos_gitops_target_revision" {
  description = "Talos GitOps revision. An empty value inherits the shared revision."
  type        = string
  default     = ""
}
