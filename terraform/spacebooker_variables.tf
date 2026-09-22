# ── Spacebooker app ───────────────────────────────────────────────────────────

variable "spacebooker_src_dir" {
  description = "Absolute local path to the spacebooker repo root (where package.json lives)"
  type        = string
  # Update this once you know where the code lives:
  # default = "/home/dean/Code/repos/spacebooker"
}

variable "spacebooker_port" {
  description = "Port nginx will listen on for the spacebooker app"
  type        = number
  default     = 3001
}

variable "spacebooker_app_root" {
  description = "Path on the server where nginx serves the spacebooker build"
  type        = string
  default     = "/var/www/spacebooker"
}

variable "spacebooker_api_port" {
  description = "Internal, loopback-only port the spacebooker API (Node/Express) listens on; nginx proxies /api/ to it"
  type        = number
  default     = 4001
}

variable "spacebooker_api_root" {
  description = "Path on the server where the spacebooker API (server.js + api/) is deployed"
  type        = string
  default     = "/var/www/spacebooker-api"
}

variable "spacebooker_brevo_api_key" {
  description = "Brevo (Sendinblue) SMTP API key used by spacebooker for verification/notification emails"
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
  description = "From-address for spacebooker's outgoing emails"
  type        = string
  default     = ""
}

variable "spacebooker_app_url" {
  description = "Public URL spacebooker uses to build links in emails"
  type        = string
  default     = ""
}

variable "spacebooker_db_name" {
  description = "PostgreSQL database name for spacebooker"
  type        = string
  default     = "spacebooker"
}

variable "spacebooker_db_user" {
  description = "PostgreSQL user for spacebooker"
  type        = string
  default     = "spacebooker_user"
}

variable "spacebooker_db_password" {
  description = "Password for the spacebooker PostgreSQL user"
  type        = string
  sensitive   = true
}
