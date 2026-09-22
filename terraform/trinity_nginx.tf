locals {
  trinity_nginx_conf = templatefile("${path.module}/templates/nginx_ssl_trinity.conf.tpl", {
    cert_name = "trinity"
    port      = var.trinity_port
    api_port  = var.trinity_api_port
    app_root  = var.trinity_app_root
  })
}

resource "null_resource" "trinity_nginx_setup" {
  depends_on = [
    hostinger_vps.djtools,
    null_resource.nginx_setup,
    null_resource.ssl_certs,
  ]

  triggers = {
    vps_id     = hostinger_vps.djtools.id
    nginx_conf = sha256(local.trinity_nginx_conf)
  }

  connection {
    type        = "ssh"
    user        = var.ops_user
    private_key = file(var.ssh_private_key_path)
    host        = local.server_ip
    timeout     = "5m"
  }

  provisioner "remote-exec" {
    inline = [
      "sudo mkdir -p ${var.trinity_app_root}",
      "sudo chown -R www-data:www-data ${var.trinity_app_root}",
    ]
  }

  provisioner "file" {
    content     = local.trinity_nginx_conf
    destination = "/tmp/trinity.nginx.conf"
  }

  provisioner "remote-exec" {
    inline = [
      "sudo mv /tmp/trinity.nginx.conf /etc/nginx/sites-available/trinity",
      "sudo ln -sf /etc/nginx/sites-available/trinity /etc/nginx/sites-enabled/trinity",
      "sudo nginx -t",
      "sudo systemctl reload nginx",
    ]
  }
}
