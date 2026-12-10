# Internal network that lives entirely on the Proxmox host, so guest addresses
# survive the server moving to a different LAN. The host is the gateway and
# SNATs guest traffic out through its own uplink.

resource "proxmox_sdn_zone_simple" "internal" {
  id    = "internal"
  nodes = [var.proxmox_node]
}

resource "proxmox_sdn_vnet" "internal" {
  id   = "intnet"
  zone = proxmox_sdn_zone_simple.internal.id
}

resource "proxmox_sdn_subnet" "internal" {
  vnet    = proxmox_sdn_vnet.internal.id
  cidr    = var.internal_cidr
  gateway = var.internal_gateway
  snat    = true
}

resource "proxmox_sdn_applier" "internal" {
  depends_on = [
    proxmox_sdn_zone_simple.internal,
    proxmox_sdn_vnet.internal,
    proxmox_sdn_subnet.internal,
  ]
}
