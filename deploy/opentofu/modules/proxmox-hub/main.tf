# OpenTofu / Terraform module: Provision a lean 1 vCPU / 1 GB RAM / 12 GB disk `acr hub` VM on Proxmox VE
terraform {
  required_version = ">= 1.6.0"
  required_providers {
    proxmox = {
      source  = "bpg/proxmox"
      version = ">= 0.66.0"
    }
  }
}

variable "node_name" {
  description = "Proxmox VE node name"
  type        = string
}

variable "vm_name" {
  description = "VM name for the lean acr hub controller"
  type        = string
  default     = "acr-hub"
}

variable "vm_id" {
  description = "Proxmox VM ID"
  type        = number
  default     = 209
}

variable "template_vm_id" {
  description = "Cloud-init Debian/Ubuntu template VM ID on Proxmox"
  type        = number
}

variable "datastore_id" {
  description = "Proxmox LVM/ZFS storage pool ID"
  type        = string
  default     = "local-lvm"
}

variable "bridge" {
  description = "Isolated Proxmox bridge for ops/controller traffic"
  type        = string
  default     = "vmbr0"
}

variable "ipv4_cidr" {
  description = "Static LAN/VLAN IPv4 CIDR for the Hub VM (e.g. 192.168.1.50/24)"
  type        = string
}

variable "gateway" {
  description = "Default gateway IPv4"
  type        = string
}

variable "ssh_public_keys" {
  description = "Operator SSH public keys injected via cloud-init"
  type        = list(string)
}

resource "proxmox_virtual_environment_vm" "acr_hub" {
  name      = var.vm_name
  node_name = var.node_name
  vm_id     = var.vm_id
  tags      = ["acr", "ci-controller", "zero-local-ci"]

  clone {
    vm_id = var.template_vm_id
  }

  # Right-sized controller-only footprint: 1 vCPU / 1 GB RAM / 12 GB disk (0 local CI slots)
  cpu {
    cores = 1
    type  = "host"
  }

  memory {
    dedicated = 1024
  }

  disk {
    datastore_id = var.datastore_id
    interface    = "scsi0"
    size         = 12
    discard      = "on"
    ssd          = true
  }

  network_device {
    bridge   = var.bridge
    firewall = true
  }

  initialization {
    ip_config {
      ipv4 {
        address = var.ipv4_cidr
        gateway = var.gateway
      }
    }
    user_account {
      username = "acr"
      keys     = var.ssh_public_keys
    }
  }
}

output "hub_ipv4" {
  value = split("/", var.ipv4_cidr)[0]
}

output "hub_url" {
  value = "https://${split("/", var.ipv4_cidr)[0]}:8443"
}
