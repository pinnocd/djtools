locals {
  # Every app gets its own hostname on 443; AdGuard resolves them all to the webapps VM.
  apps = {
    djtools = {
      description = "DJ Stems Studio"
      src         = abspath("${path.module}/..")
      api_port    = null
    }
    spacebooker = {
      description = "Spacebooker"
      src         = var.spacebooker_src_dir
      api_port    = 4001
    }
    trinity = {
      description = "Trinity London"
      src         = var.trinity_src_dir
      api_port    = 4002
    }
  }

  # Files whose changes trigger a rebuild/redeploy.
  frontend_globs = ["src/**", "public/**", "index.html", "package.json", "package-lock.json", "vite.config.js", "tailwind.config.js", "postcss.config.js"]
  backend_globs  = ["api/**", "server.js", "package.json", "package-lock.json"]

  app_hosts = { for name, _ in local.apps : name => "${name}.${var.domain}" }

  # Backend-specific deploy details (see the Hostinger terraform for why spacebooker
  # can't use `npm ci`, and needs dev deps for dotenv).
  apis = {
    spacebooker = {
      includes    = ["api/***", "server.js", "package.json", "package-lock.json"]
      npm_install = "npm install --no-audit --no-fund"
      env = templatefile("${path.module}/templates/spacebooker-api.env.tpl", {
        db_host       = var.ips.postgres
        db_name       = "spacebooker"
        db_user       = local.databases.spacebooker.user
        db_password   = local.databases.spacebooker.password
        api_port      = local.apps.spacebooker.api_port
        app_url       = "https://${local.app_hosts.spacebooker}"
        brevo_api_key = var.spacebooker_brevo_api_key
        brevo_user    = var.spacebooker_brevo_user
        from_email    = var.spacebooker_from_email
      })
    }
    trinity = {
      includes    = ["api/***", "db/***", "server.js", "package.json", "package-lock.json"]
      npm_install = "npm ci --omit=dev"
      env = templatefile("${path.module}/templates/trinity-api.env.tpl", {
        db_host     = var.ips.postgres
        db_name     = "trinity"
        db_user     = local.databases.trinity.user
        db_password = local.databases.trinity.password
        api_port    = local.apps.trinity.api_port
        admin_key   = var.trinity_admin_key
      })
    }
  }

  webapps_base_script = templatefile("${path.module}/scripts/webapps_base.sh.tpl", {
    cert_hosts = concat(["webapps.${var.domain}"], values(local.app_hosts))
    default_site = templatefile("${path.module}/templates/nginx_default.conf.tpl", {
      cert_name = "webapps.${var.domain}"
    })
  })

  rsync_ssh = "ssh -i ${pathexpand(var.ssh_private_key_path)} -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null"
}

# ── Base: packages, certs, catch-all nginx, firewall ──────────────────────────

resource "null_resource" "webapps_base" {
  depends_on = [null_resource.adguard_setup] # AdGuard is this guest's resolver

  triggers = {
    vm_id  = proxmox_virtual_environment_vm.vm["webapps"].id
    script = sha256(local.webapps_base_script)
  }

  connection {
    type        = "ssh"
    user        = var.ops_user
    private_key = local.ssh_private_key
    host        = var.ips.webapps
    # Hop via the host so provisioning needs no laptop route to the internal SDN.
    bastion_host        = local.proxmox_host
    bastion_user        = "root"
    bastion_private_key = local.ssh_private_key
    timeout             = "10m"
  }

  provisioner "file" {
    content     = local.webapps_base_script
    destination = "/tmp/webapps_base.sh"
  }

  provisioner "remote-exec" {
    inline = [
      "sudo bash /tmp/webapps_base.sh",
      "rm -f /tmp/webapps_base.sh",
    ]
  }
}

# ── nginx server block per hostname ───────────────────────────────────────────

resource "null_resource" "app_nginx" {
  for_each   = local.apps
  depends_on = [null_resource.webapps_base]

  triggers = {
    vm_id = proxmox_virtual_environment_vm.vm["webapps"].id
    conf = sha256(templatefile("${path.module}/templates/nginx_site.conf.tpl", {
      server_name = local.app_hosts[each.key]
      app_root    = "/var/www/${each.key}"
      api_port    = each.value.api_port
    }))
  }

  connection {
    type        = "ssh"
    user        = var.ops_user
    private_key = local.ssh_private_key
    host        = var.ips.webapps
    # Hop via the host so provisioning needs no laptop route to the internal SDN.
    bastion_host        = local.proxmox_host
    bastion_user        = "root"
    bastion_private_key = local.ssh_private_key
    timeout             = "5m"
  }

  provisioner "file" {
    content = templatefile("${path.module}/templates/nginx_site.conf.tpl", {
      server_name = local.app_hosts[each.key]
      app_root    = "/var/www/${each.key}"
      api_port    = each.value.api_port
    })
    destination = "/tmp/${each.key}.nginx.conf"
  }

  provisioner "remote-exec" {
    inline = [
      "sudo mkdir -p /var/www/${each.key}",
      "sudo mv /tmp/${each.key}.nginx.conf /etc/nginx/sites-available/${each.key}",
      "sudo ln -sf /etc/nginx/sites-available/${each.key} /etc/nginx/sites-enabled/${each.key}",
      "sudo nginx -t",
      "sudo systemctl reload nginx",
    ]
  }
}

# ── Frontend: build locally, rsync dist/ ──────────────────────────────────────

resource "null_resource" "app_frontend" {
  for_each   = local.apps
  depends_on = [null_resource.webapps_base]

  triggers = {
    vm_id = proxmox_virtual_environment_vm.vm["webapps"].id
    src_hash = sha256(join("", [
      for f in sort(distinct(flatten([for p in local.frontend_globs : fileset(each.value.src, p)]))) :
      filesha256("${each.value.src}/${f}")
    ]))
  }

  provisioner "local-exec" {
    working_dir = each.value.src
    command     = "npm ci && npm run build"
  }

  connection {
    type        = "ssh"
    user        = var.ops_user
    private_key = local.ssh_private_key
    host        = var.ips.webapps
    # Hop via the host so provisioning needs no laptop route to the internal SDN.
    bastion_host        = local.proxmox_host
    bastion_user        = "root"
    bastion_private_key = local.ssh_private_key
    timeout             = "5m"
  }

  provisioner "remote-exec" {
    inline = ["sudo mkdir -p /var/www/${each.key} && sudo chown -R ${var.ops_user}:${var.ops_user} /var/www/${each.key}"]
  }

  provisioner "local-exec" {
    command = "rsync -az --delete -e '${local.rsync_ssh}' ${each.value.src}/dist/ ${var.ops_user}@${var.ips.webapps}:/var/www/${each.key}/"
  }

  provisioner "remote-exec" {
    inline = [
      "sudo chown -R www-data:www-data /var/www/${each.key}",
      "sudo chmod -R 755 /var/www/${each.key}",
      "echo '${each.value.description} live at https://${local.app_hosts[each.key]}'",
    ]
  }
}

# ── Backend: rsync source, install deps, env + systemd ────────────────────────

resource "null_resource" "app_api" {
  for_each = local.apis
  depends_on = [
    null_resource.webapps_base,
    null_resource.postgres_setup,
    null_resource.trinity_schema,
  ]

  triggers = {
    vm_id = proxmox_virtual_environment_vm.vm["webapps"].id
    env   = sha256(each.value.env)
    unit = sha256(templatefile("${path.module}/templates/app-api.service.tpl", {
      name        = each.key
      description = "${local.apps[each.key].description} API"
      ops_user    = var.ops_user
      api_root    = "/var/www/${each.key}-api"
    }))
    backend_hash = sha256(join("", [
      for f in sort(distinct(flatten([for p in local.backend_globs : fileset(local.apps[each.key].src, p)]))) :
      filesha256("${local.apps[each.key].src}/${f}")
    ]))
  }

  connection {
    type        = "ssh"
    user        = var.ops_user
    private_key = local.ssh_private_key
    host        = var.ips.webapps
    # Hop via the host so provisioning needs no laptop route to the internal SDN.
    bastion_host        = local.proxmox_host
    bastion_user        = "root"
    bastion_private_key = local.ssh_private_key
    timeout             = "10m"
  }

  provisioner "remote-exec" {
    inline = ["sudo mkdir -p /var/www/${each.key}-api && sudo chown -R ${var.ops_user}:${var.ops_user} /var/www/${each.key}-api"]
  }

  provisioner "local-exec" {
    command = join(" ", concat(
      ["rsync -az --delete"],
      [for i in each.value.includes : "--include='${i}'"],
      ["--exclude='*'", "-e '${local.rsync_ssh}'"],
      ["${local.apps[each.key].src}/", "${var.ops_user}@${var.ips.webapps}:/var/www/${each.key}-api/"],
    ))
  }

  provisioner "remote-exec" {
    inline = ["cd /var/www/${each.key}-api && ${each.value.npm_install}"]
  }

  provisioner "file" {
    content     = each.value.env
    destination = "/home/${var.ops_user}/${each.key}-api.env"
  }

  provisioner "file" {
    content = templatefile("${path.module}/templates/app-api.service.tpl", {
      name        = each.key
      description = "${local.apps[each.key].description} API"
      ops_user    = var.ops_user
      api_root    = "/var/www/${each.key}-api"
    })
    destination = "/tmp/${each.key}-api.service"
  }

  provisioner "remote-exec" {
    inline = [
      "sudo install -m 600 -o root -g root /home/${var.ops_user}/${each.key}-api.env /etc/${each.key}-api.env",
      "rm -f /home/${var.ops_user}/${each.key}-api.env",
      "sudo mv /tmp/${each.key}-api.service /etc/systemd/system/${each.key}-api.service",
      "sudo systemctl daemon-reload",
      "sudo systemctl enable ${each.key}-api",
      "sudo systemctl restart ${each.key}-api",
      "sleep 2",
      "sudo systemctl is-active ${each.key}-api",
    ]
  }
}
