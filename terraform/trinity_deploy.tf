resource "null_resource" "trinity_build_and_deploy" {
  depends_on = [
    null_resource.trinity_nginx_setup,
    null_resource.trinity_api_deploy,
  ]

  triggers = {
    vps_id = hostinger_vps.djtools.id
    src_hash = sha256(join("", [
      for f in sort(fileset(var.trinity_src_dir, "src/**")) : filesha256("${var.trinity_src_dir}/${f}")
    ]))
  }

  # ── 1. Build the React app locally ──────────────────────────────────────────
  provisioner "local-exec" {
    working_dir = var.trinity_src_dir
    command     = "npm ci && npm run build"
  }

  connection {
    type        = "ssh"
    user        = var.ops_user
    private_key = file(var.ssh_private_key_path)
    host        = local.server_ip
    timeout     = "5m"
  }

  provisioner "remote-exec" {
    inline = ["sudo mkdir -p ${var.trinity_app_root} && sudo chown -R ${var.ops_user}:${var.ops_user} ${var.trinity_app_root}"]
  }

  # ── 2. Rsync dist/ to the server ────────────────────────────────────────────
  provisioner "local-exec" {
    command = <<-EOT
      rsync -az --delete \
        -e "ssh -i ${var.ssh_private_key_path} -o StrictHostKeyChecking=no" \
        ${var.trinity_src_dir}/dist/ \
        ${var.ops_user}@${local.server_ip}:${var.trinity_app_root}/
    EOT
  }

  # ── 3. Fix permissions and reload nginx ─────────────────────────────────────
  provisioner "remote-exec" {
    inline = [
      "sudo chown -R www-data:www-data ${var.trinity_app_root}",
      "sudo chmod -R 755 ${var.trinity_app_root}",
      "sudo systemctl reload nginx",
      "echo 'Trinity London live at https://${local.server_ip}:${var.trinity_port}'",
    ]
  }
}
