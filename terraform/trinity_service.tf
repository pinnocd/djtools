locals {
  trinity_service_unit = templatefile("${path.module}/templates/trinity-api.service.tpl", {
    ops_user = var.ops_user
    api_root = var.trinity_api_root
  })
  trinity_env_file = templatefile("${path.module}/templates/trinity-api.env.tpl", {
    db_user     = var.trinity_db_user
    db_password = var.trinity_db_password
    db_name     = var.trinity_db_name
    api_port    = var.trinity_api_port
    admin_key   = var.trinity_admin_key
  })
}

resource "null_resource" "trinity_api_deploy" {
  depends_on = [
    hostinger_vps.djtools,
    null_resource.trinity_postgres_setup,
  ]

  triggers = {
    vps_id       = hostinger_vps.djtools.id
    service_unit = sha256(local.trinity_service_unit)
    env_hash     = sha256(local.trinity_env_file)
    backend_hash = sha256(join("", [
      filesha256("${var.trinity_src_dir}/server.js"),
      filesha256("${var.trinity_src_dir}/api/_db.js"),
      filesha256("${var.trinity_src_dir}/api/sermons.js"),
      filesha256("${var.trinity_src_dir}/api/events.js"),
      filesha256("${var.trinity_src_dir}/package.json"),
      filesha256("${var.trinity_src_dir}/package-lock.json"),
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
      "sudo mkdir -p ${var.trinity_api_root} && sudo chown ${var.ops_user}:${var.ops_user} ${var.trinity_api_root}",
    ]
  }

  # ── 2. Rsync backend source (no node_modules/dist) ──────────────────────────
  provisioner "local-exec" {
    command = <<-EOT
      rsync -az --delete \
        --include="api/***" \
        --include="db/***" \
        --include="server.js" \
        --include="package.json" \
        --include="package-lock.json" \
        --exclude="*" \
        -e "ssh -i ${var.ssh_private_key_path} -o StrictHostKeyChecking=no" \
        ${var.trinity_src_dir}/ \
        ${var.ops_user}@${local.server_ip}:${var.trinity_api_root}/
    EOT
  }

  # ── 3. Install production deps ──────────────────────────────────────────────
  provisioner "remote-exec" {
    inline = [
      "cd ${var.trinity_api_root} && npm ci --omit=dev",
    ]
  }

  # ── 4. Push env file + systemd unit ─────────────────────────────────────────
  provisioner "file" {
    content     = local.trinity_env_file
    destination = "/tmp/trinity-api.env"
  }

  provisioner "file" {
    content     = local.trinity_service_unit
    destination = "/tmp/trinity-api.service"
  }

  provisioner "remote-exec" {
    inline = [
      "sudo mv /tmp/trinity-api.env /etc/trinity-api.env",
      "sudo chown root:root /etc/trinity-api.env",
      "sudo chmod 600 /etc/trinity-api.env",
      "sudo mv /tmp/trinity-api.service /etc/systemd/system/trinity-api.service",
      "sudo systemctl daemon-reload",
      "sudo systemctl enable trinity-api",
      "sudo systemctl restart trinity-api",
      "sleep 1",
      "sudo systemctl is-active trinity-api",
    ]
  }
}
