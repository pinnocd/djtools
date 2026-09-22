# ── Trinity London app ──────────────────────────────────────────────────────

variable "trinity_src_dir" {
  description = "Absolute local path to the trinitylondon repo root (where package.json lives)"
  type        = string
  default     = "/home/dean/Code/repos/trinitylondon"
}

variable "trinity_port" {
  description = "Public port nginx will listen on (HTTPS) for the Trinity London app"
  type        = number
  default     = 3002
}

variable "trinity_api_port" {
  description = "Internal, loopback-only port the Trinity API (Node/Express) listens on; nginx proxies /api/ to it"
  type        = number
  default     = 4002
}

variable "trinity_app_root" {
  description = "Path on the server where nginx serves the Trinity London frontend build"
  type        = string
  default     = "/var/www/trinity"
}

variable "trinity_api_root" {
  description = "Path on the server where the Trinity API (server.js + api/) is deployed"
  type        = string
  default     = "/var/www/trinity-api"
}

variable "trinity_db_name" {
  description = "PostgreSQL database name for Trinity London"
  type        = string
  default     = "trinity"
}

variable "trinity_db_user" {
  description = "PostgreSQL user for Trinity London"
  type        = string
  default     = "trinity_user"
}

variable "trinity_db_password" {
  description = "Password for the Trinity London PostgreSQL user"
  type        = string
  sensitive   = true
}

variable "trinity_admin_key" {
  description = "Shared-secret key required in the x-admin-key header to write sermons/events via the API"
  type        = string
  sensitive   = true
}
