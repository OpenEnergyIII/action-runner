# OpenTofu / Terraform module: Cloudflare One (Zero Trust WARP + Private Route) for `acr hub`
# Exposes ZERO public DNS records; routes private LAN/VLAN CIDR over outbound cloudflared tunnel.
terraform {
  required_version = ">= 1.6.0"
  required_providers {
    cloudflare = {
      source  = "cloudflare/cloudflare"
      version = ">= 4.40.0"
    }
  }
}

variable "account_id" {
  type = string
}

variable "tunnel_name" {
  type    = string
  default = "acr-home-private"
}

variable "tunnel_secret_b64" {
  type      = string
  sensitive = true
}

variable "private_cidr" {
  description = "Private LAN/VLAN CIDR advertised to Cloudflare WARP (e.g. 192.168.1.0/24)"
  type        = string
}

resource "cloudflare_zero_trust_tunnel_cloudflared" "acr" {
  account_id = var.account_id
  name       = var.tunnel_name
  secret     = var.tunnel_secret_b64
  config_src = "cloudflare"
}

resource "cloudflare_zero_trust_tunnel_route" "acr_lan" {
  account_id = var.account_id
  tunnel_id  = cloudflare_zero_trust_tunnel_cloudflared.acr.id
  network    = var.private_cidr
  comment    = "Action-Runner (acr) private Hub/Spoke routing over WARP"
}

output "tunnel_id" {
  value = cloudflare_zero_trust_tunnel_cloudflared.acr.id
}
