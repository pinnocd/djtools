resource "null_resource" "trinity_postgres_setup" {
  depends_on = [hostinger_vps.djtools]

  triggers = {
    vps_id      = hostinger_vps.djtools.id
    db_name     = var.trinity_db_name
    db_user     = var.trinity_db_user
    db_password = sha256(var.trinity_db_password)
    schema_hash = filesha256("${var.trinity_src_dir}/db/schema.sql")
  }

  connection {
    type        = "ssh"
    user        = var.ops_user
    private_key = file(var.ssh_private_key_path)
    host        = local.server_ip
    timeout     = "10m"
  }

  # ── Install PostgreSQL if not already present ──────────────────────────────
  provisioner "remote-exec" {
    inline = [
      "if ! command -v psql &>/dev/null; then",
      "  sudo DEBIAN_FRONTEND=noninteractive apt-get install -y curl ca-certificates lsb-release",
      "  CODENAME=$(lsb_release -cs)",
      "  sudo install -d /usr/share/postgresql-common/pgdg",
      "  curl -fsSL https://www.postgresql.org/media/keys/ACCC4CF8.asc | sudo tee /usr/share/postgresql-common/pgdg/apt.postgresql.org.asc > /dev/null",
      "  if curl -fsSL --head https://apt.postgresql.org/pub/repos/apt/dists/$${CODENAME}-pgdg/Release > /dev/null 2>&1; then echo \"deb [signed-by=/usr/share/postgresql-common/pgdg/apt.postgresql.org.asc] https://apt.postgresql.org/pub/repos/apt $${CODENAME}-pgdg main\" | sudo tee /etc/apt/sources.list.d/pgdg.list; fi",
      "  sudo apt-get update -qq",
      "  sudo DEBIAN_FRONTEND=noninteractive apt-get install -y postgresql",
      "fi",
      "sudo systemctl enable postgresql",
      "sudo systemctl start postgresql",
    ]
  }

  # ── Create database and user ───────────────────────────────────────────────
  provisioner "remote-exec" {
    inline = [
      "sudo -u postgres PAGER=cat psql -c \"CREATE USER ${var.trinity_db_user} WITH PASSWORD '${var.trinity_db_password}';\" || true",
      "sudo -u postgres PAGER=cat psql -c \"CREATE DATABASE ${var.trinity_db_name} OWNER ${var.trinity_db_user};\" || true",
      "sudo -u postgres PAGER=cat psql -c \"GRANT ALL PRIVILEGES ON DATABASE ${var.trinity_db_name} TO ${var.trinity_db_user};\"",
      "sudo -u postgres PAGER=cat psql -d ${var.trinity_db_name} -c \"GRANT ALL ON SCHEMA public TO ${var.trinity_db_user};\"",
      # pg_hba entry for this user (localhost only — mirrors djtools/spacebooker)
      "PGVER=$(sudo -u postgres PAGER=cat psql -t -A -c 'SHOW server_version_num;' | cut -c1-2)",
      "grep -q 'host ${var.trinity_db_name} ${var.trinity_db_user}' /etc/postgresql/$${PGVER}/main/pg_hba.conf || echo 'host ${var.trinity_db_name} ${var.trinity_db_user} 127.0.0.1/32 md5' | sudo tee -a /etc/postgresql/$${PGVER}/main/pg_hba.conf",
      "sudo systemctl reload postgresql",
    ]
  }

  # ── Upload and apply schema + seed data ─────────────────────────────────────
  provisioner "file" {
    source      = "${var.trinity_src_dir}/db/schema.sql"
    destination = "/tmp/trinity_schema.sql"
  }

  provisioner "file" {
    source      = "${var.trinity_src_dir}/db/seed.sql"
    destination = "/tmp/trinity_seed.sql"
  }

  provisioner "remote-exec" {
    inline = [
      "PGPASSWORD='${var.trinity_db_password}' psql -h 127.0.0.1 -U ${var.trinity_db_user} -d ${var.trinity_db_name} -f /tmp/trinity_schema.sql",
      "PGPASSWORD='${var.trinity_db_password}' psql -h 127.0.0.1 -U ${var.trinity_db_user} -d ${var.trinity_db_name} -f /tmp/trinity_seed.sql",
      "rm -f /tmp/trinity_schema.sql /tmp/trinity_seed.sql",
      "echo 'Trinity London database ready'",
    ]
  }
}
