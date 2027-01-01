# Example OpenTofu / Terraform stack: 1c/1G Proxmox Hub VM + optional Cloudflare One or Tailscale overlay
terraform {
  required_version = ">= 1.6.0"
}

variable "proxmox_node" { type = string }
variable "template_vm_id" { type = number }
variable "hub_ipv4_cidr" { type = string }
variable "hub_gateway" { type = string }
variable "ssh_public_keys" { type = list(string) }

module "acr_hub" {
  source          = "../../modules/proxmox-hub"
  node_name       = var.proxmox_node
  template_vm_id  = var.template_vm_id
  ipv4_cidr       = var.hub_ipv4_cidr
  gateway         = var.hub_gateway
  ssh_public_keys = var.ssh_public_keys
}

output "acr_hub_url" {
  description = "Pass this URL to your Ansible inventory / Spoke acr.toml"
  value       = module.acr_hub.hub_url
}
