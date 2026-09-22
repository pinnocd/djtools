locals {
  spacebooker_service_unit = templatefile("${path.module}/templates/spacebooker-api.service.tpl", {
    ops_user = var.ops_user
    api_root = var.spacebooker_api_root
  })
  spacebooker_env_file = templatefile("${path.module}/templates/spacebooker-api.env.tpl", {
    db_user       = var.spacebooker_db_user
    db_password   = var.spacebooker_db_password
    db_name       = var.spacebooker_db_name
    api_port      = var.spacebooker_api_port
    app_url       = var.spacebooker_app_url
    brevo_api_key = var.spacebooker_brevo_api_key
    brevo_user    = var.spacebooker_brevo_user
    from_email    = var.spacebooker_from_email
  })
}

resource "null_resource" "spacebooker_api_deploy" {
  depends_on = [
    hostinger_vps.djtools,
    null_resource.spacebooker_postgres_setup,
  ]

  triggers = {
    vps_id       = hostinger_vps.djtools.id
    service_unit = sha256(local.spacebooker_service_unit)
    env_hash     = sha256(local.spacebooker_env_file)
    backend_hash = sha256(join("", [
      for f in sort(fileset(var.spacebooker_src_dir, "api/**")) : filesha256("${var.spacebooker_src_dir}/${f}")
    ]))
  }

  connection {
    type        = "ssh"
    user        = var.ops_user
    private_key = file(var.ssh_private_key_path)
    host        = local.server_ip
    timeout     = "10m"
  }

  # ── 1. Install Node.js if missing ───────────────────────────────────────────
  provisioner "remote-exec" {
    inline = [
      "if ! command -v node &>/dev/null; then",
      "  curl -fsSL https://deb.nodesource.com/setup_22.x | sudo -E bash -",
      "  sudo DEBIAN_FRONTEND=noninteractive apt-get install -y nodejs",
      "fi",
      "node -v",
      "sudo mkdir -p ${var.spacebooker_api_root} && sudo chown -R ${var.ops_user}:${var.ops_user} ${var.spacebooker_api_root}",
    ]
  }

  # ── 2. Rsync backend source (no node_modules/dist/.env.local) ───────────────
  provisioner "local-exec" {
    command = <<-EOT
      rsync -az --delete \
        --include="api/***" \
        --include="server.js" \
        --include="package.json" \
        --include="package-lock.json" \
        --exclude="*" \
        -e "ssh -i ${var.ssh_private_key_path} -o StrictHostKeyChecking=no" \
        ${var.spacebooker_src_dir}/ \
        ${var.ops_user}@${local.server_ip}:${var.spacebooker_api_root}/
    EOT
  }

  # ── 3. Install deps ──────────────────────────────────────────────────────────
  # `npm ci` is refused here: the lockfile was generated with a newer npm than
  # the VPS ships (nodesource 22.x -> npm 10.9.8), which resolves some optional
  # deps (e.g. picomatch) differently and fails ci's strict lockfile check.
  # Full install (not --omit=dev): server.js imports `dotenv`, which this repo
  # lists as a devDependency even though the production entrypoint needs it.
  provisioner "remote-exec" {
    inline = [
      "cd ${var.spacebooker_api_root} && npm install --no-audit --no-fund",
    ]
  }

  # ── 4. Push env file + systemd unit ─────────────────────────────────────────
  provisioner "file" {
    content     = local.spacebooker_env_file
    destination = "/tmp/spacebooker-api.env"
  }

  provisioner "file" {
    content     = local.spacebooker_service_unit
    destination = "/tmp/spacebooker-api.service"
  }

  provisioner "remote-exec" {
    inline = [
      "sudo mv /tmp/spacebooker-api.env /etc/spacebooker-api.env",
      "sudo chown root:root /etc/spacebooker-api.env",
      "sudo chmod 600 /etc/spacebooker-api.env",
      "sudo mv /tmp/spacebooker-api.service /etc/systemd/system/spacebooker-api.service",
      "sudo systemctl daemon-reload",
      "sudo systemctl enable spacebooker-api",
      "sudo systemctl restart spacebooker-api",
      "sleep 1",
      "sudo systemctl is-active spacebooker-api",
    ]
  }
}
