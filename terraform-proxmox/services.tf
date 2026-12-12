resource "random_password" "tv_pin" {
  length  = 6
  special = false
  upper   = false
  lower   = false
}

resource "random_password" "adguard_admin" {
  length  = 24
  special = false # embedded in JSON and shell
}

locals {
  mediamtx_setup_script = templatefile("${path.module}/scripts/mediamtx_setup.sh.tpl", {
    version          = var.mediamtx_version
    player_html_b64  = filebase64("${path.module}/templates/tv-player.html")
    tvctl_b64        = filebase64("${path.module}/scripts/tvctl.py")
    control_html_b64 = filebase64("${path.module}/templates/tv-control.html")
    control_api_b64  = filebase64("${path.module}/scripts/tv_control_api.py")
    tv_pin           = coalesce(var.tv_control_pin, random_password.tv_pin.result)
  })

  # Every guest and app gets a <name>.<domain> record.
  dns_rewrites = merge(
    { for name, ip in var.ips : "${name}.${var.domain}" => ip },
    { for name, host in local.app_hosts : host => var.ips.webapps },
  )

  adguard_setup_script = templatefile("${path.module}/scripts/adguard_setup.sh.tpl", {
    version        = var.adguard_version
    admin_user     = var.adguard_admin_user
    admin_password = random_password.adguard_admin.result
    rewrites       = local.dns_rewrites
    upstreams      = var.public_dns
  })
}

resource "null_resource" "mediamtx_setup" {
  depends_on = [null_resource.adguard_setup] # AdGuard is this guest's resolver

  triggers = {
    ct_id  = proxmox_virtual_environment_container.ct["mediamtx"].id
    script = sha256(local.mediamtx_setup_script)
  }

  connection {
    type        = "ssh"
    user        = "root"
    private_key = local.ssh_private_key
    host        = var.ips.mediamtx
    # Hop via the host so provisioning needs no laptop route to the internal SDN.
    bastion_host        = local.proxmox_host
    bastion_user        = "root"
    bastion_private_key = local.ssh_private_key
    timeout             = "5m"
  }

  provisioner "file" {
    content     = local.mediamtx_setup_script
    destination = "/root/mediamtx_setup.sh"
  }

  provisioner "remote-exec" {
    inline = ["bash /root/mediamtx_setup.sh", "rm -f /root/mediamtx_setup.sh"]
  }
}

resource "null_resource" "adguard_setup" {
  triggers = {
    ct_id  = proxmox_virtual_environment_container.ct["adguard"].id
    script = sha256(local.adguard_setup_script)
  }

  connection {
    type        = "ssh"
    user        = "root"
    private_key = local.ssh_private_key
    host        = var.ips.adguard
    # Hop via the host so provisioning needs no laptop route to the internal SDN.
    bastion_host        = local.proxmox_host
    bastion_user        = "root"
    bastion_private_key = local.ssh_private_key
    timeout             = "5m"
  }

  # /root, not /tmp — the script embeds the admin password.
  provisioner "file" {
    content     = local.adguard_setup_script
    destination = "/root/adguard_setup.sh"
  }

  provisioner "remote-exec" {
    inline = ["bash /root/adguard_setup.sh", "rm -f /root/adguard_setup.sh"]
  }
}
