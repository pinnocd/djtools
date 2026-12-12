resource "random_password" "db" {
  for_each = toset(["djtools", "spacebooker", "trinity"])

  length  = 32
  special = false # interpolated into SQL and env files
}

locals {
  databases = {
    for db, pw in random_password.db : db => {
      user     = "${db}_user"
      password = pw.result
    }
  }

  postgres_setup_script = templatefile("${path.module}/scripts/postgres_setup.sh.tpl", {
    databases   = local.databases
    postgres_ip = var.ips.postgres
    webapps_ip  = var.ips.webapps
  })
}

resource "null_resource" "postgres_setup" {
  depends_on = [null_resource.adguard_setup] # AdGuard is this guest's resolver

  triggers = {
    vm_id  = proxmox_virtual_environment_vm.vm["postgres"].id
    script = sha256(local.postgres_setup_script)
  }

  connection {
    type        = "ssh"
    user        = var.ops_user
    private_key = local.ssh_private_key
    host        = var.ips.postgres
    # Hop via the host so provisioning needs no laptop route to the internal SDN.
    bastion_host        = local.proxmox_host
    bastion_user        = "root"
    bastion_private_key = local.ssh_private_key
    timeout             = "10m"
  }

  # Home dir (not /tmp) — the script embeds DB passwords.
  provisioner "file" {
    content     = local.postgres_setup_script
    destination = "/home/${var.ops_user}/postgres_setup.sh"
  }

  provisioner "remote-exec" {
    inline = [
      "sudo bash /home/${var.ops_user}/postgres_setup.sh",
      "rm -f /home/${var.ops_user}/postgres_setup.sh",
    ]
  }
}

# Trinity ships its own schema + idempotent seed; apply them as the app role so
# it owns the tables. Spacebooker creates its schema itself on first request.
resource "null_resource" "trinity_schema" {
  depends_on = [null_resource.postgres_setup]

  triggers = {
    vm_id       = proxmox_virtual_environment_vm.vm["postgres"].id
    schema_hash = filesha256("${var.trinity_src_dir}/db/schema.sql")
    seed_hash   = filesha256("${var.trinity_src_dir}/db/seed.sql")
  }

  connection {
    type        = "ssh"
    user        = var.ops_user
    private_key = local.ssh_private_key
    host        = var.ips.postgres
    # Hop via the host so provisioning needs no laptop route to the internal SDN.
    bastion_host        = local.proxmox_host
    bastion_user        = "root"
    bastion_private_key = local.ssh_private_key
    timeout             = "5m"
  }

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
      "(echo 'SET ROLE ${local.databases.trinity.user};'; cat /tmp/trinity_schema.sql /tmp/trinity_seed.sql) | sudo -u postgres psql -v ON_ERROR_STOP=1 -q -d trinity",
      "rm -f /tmp/trinity_schema.sql /tmp/trinity_seed.sql",
      "echo 'Trinity schema applied'",
    ]
  }
}
