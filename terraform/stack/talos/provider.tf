terraform {
  required_version = ">= 1.10.0"

  required_providers {
    libvirt = {
      source = "dmacvicar/libvirt"
    }
    local = {
      source  = "hashicorp/local"
      version = "~> 2.5"
    }
  }
}

provider "libvirt" {
  uri = "qemu:///system"
}
