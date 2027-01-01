# OpenTofu / Terraform module: Tailscale enrollment keys for `acr hub` and N home Spokes
terraform {
  required_version = ">= 1.6.0"
  required_providers {
    tailscale = {
      source  = "tailscale/tailscale"
      version = ">= 0.17.0"
    }
  }
}

variable "hub_tag" {
  type    = string
  default = "tag:acr-hub"
}

variable "spoke_tag" {
  type    = string
  default = "tag:acr-spoke"
}

resource "tailscale_tailnet_key" "hub" {
  reusable      = false
  ephemeral     = false
  preauthorized = true
  tags          = [var.hub_tag]
  description   = "Action-Runner (acr) Hub enrollment key"
}

resource "tailscale_tailnet_key" "spokes" {
  reusable      = true
  ephemeral     = false
  preauthorized = true
  tags          = [var.spoke_tag]
  description   = "Action-Runner (acr) N-node Spoke enrollment key"
}

output "hub_auth_key" {
  value     = tailscale_tailnet_key.hub.key
  sensitive = true
}

output "spoke_auth_key" {
  value     = tailscale_tailnet_key.spokes.key
  sensitive = true
}
