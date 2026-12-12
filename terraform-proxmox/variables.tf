# ── Proxmox ───────────────────────────────────────────────────────────────────

variable "proxmox_endpoint" {
  description = "Proxmox VE API endpoint"
  type        = string
  default     = "https://192.168.0.100:8006/"
}

variable "proxmox_api_token" {
  description = "API token in the form 'user@realm!tokenid=secret'"
  type        = string
  sensitive   = true
}

variable "proxmox_node" {
  description = "Proxmox node to create the guests on"
  type        = string
  default     = "trinityhub"
}

variable "vm_datastore" {
  description = "Storage for guest disks (must allow 'images' and 'rootdir')"
  type        = string
  default     = "local-lvm"
}

variable "image_datastore" {
  description = "Storage for downloaded cloud images and LXC templates (must allow 'import' and 'vztmpl')"
  type        = string
  default     = "local"
}

variable "bridge" {
  description = "Host LAN bridge for the public guests' second NIC"
  type        = string
  default     = "vmbr0"
}

# ── Networking ────────────────────────────────────────────────────────────────

variable "internal_cidr" {
  description = "Internal SDN subnet all guests share (host-local, unaffected by relocating the server)"
  type        = string
  default     = "10.10.10.0/24"
}

variable "internal_gateway" {
  description = "Host-side gateway address on the internal subnet (SNATs out via the host)"
  type        = string
  default     = "10.10.10.1"
}

variable "ips" {
  description = "Static internal IPv4 address per guest"
  type        = map(string)
  default = {
    webapps  = "10.10.10.101"
    postgres = "10.10.10.102"
    mediamtx = "10.10.10.103"
    adguard  = "10.10.10.104"
  }
}

variable "public_guests" {
  description = "Guests that also get a DHCP NIC on the host's LAN bridge for outside access"
  type        = set(string)
  default     = ["webapps", "mediamtx"]
}

variable "public_dns" {
  description = "Resolvers AdGuard forwards to (and uses itself) — public so they work at any location"
  type        = list(string)
  default     = ["1.1.1.1", "9.9.9.9"]
}

variable "domain" {
  description = "Local DNS suffix served by AdGuard (apps become djtools.<domain>, spacebooker.<domain>, trinity.<domain>)"
  type        = string
  default     = "lan"
}

# ── Access ────────────────────────────────────────────────────────────────────

variable "ssh_public_key_path" {
  description = "SSH public key installed for the ops user (VMs) and root (LXCs)"
  type        = string
  default     = "~/.ssh/id_ed25519.pub"
}

variable "ssh_private_key_path" {
  description = "Matching private key used by provisioners and rsync"
  type        = string
  default     = "~/.ssh/id_ed25519"
}

variable "ops_user" {
  description = "Sudo user cloud-init creates on the VMs"
  type        = string
  default     = "ops"
}

# ── Apps ──────────────────────────────────────────────────────────────────────

variable "spacebooker_src_dir" {
  description = "Absolute local path to the spacebooker repo"
  type        = string
  default     = "/home/dean/Code/repos/spacebooker"
}

variable "trinity_src_dir" {
  description = "Absolute local path to the trinitylondon repo"
  type        = string
  default     = "/home/dean/Code/repos/trinitylondon"
}

variable "spacebooker_brevo_api_key" {
  description = "Brevo SMTP API key for spacebooker emails"
  type        = string
  sensitive   = true
  default     = ""
}

variable "spacebooker_brevo_user" {
  description = "Brevo SMTP username"
  type        = string
  default     = ""
}

variable "spacebooker_from_email" {
  description = "From-address for spacebooker emails"
  type        = string
  default     = ""
}

variable "trinity_admin_key" {
  description = "Shared secret required in the x-admin-key header to write sermons/events"
  type        = string
  sensitive   = true
}

# ── Services ──────────────────────────────────────────────────────────────────

variable "mediamtx_version" {
  description = "MediaMTX release tag"
  type        = string
  default     = "v1.21.2"
}

variable "adguard_version" {
  description = "AdGuard Home release tag"
  type        = string
  default     = "v0.107.79"
}

variable "adguard_admin_user" {
  description = "AdGuard Home web UI username"
  type        = string
  default     = "admin"
}

variable "tv_control_pin" {
  description = "PIN for the TV control page; a random 6-digit one is used when unset"
  type        = string
  default     = null
  sensitive   = true
}
