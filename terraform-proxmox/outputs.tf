output "app_urls" {
  description = "Per-app hostnames (resolve via AdGuard — point your router's DHCP DNS at the adguard IP)"
  value       = { for name, host in local.app_hosts : name => "https://${host}" }
}

output "guest_ips" {
  value = var.ips
}

output "adguard_url" {
  value = "http://${var.ips.adguard}"
}

output "adguard_admin" {
  value     = { user = var.adguard_admin_user, password = random_password.adguard_admin.result }
  sensitive = true
}

output "mediamtx_endpoints" {
  description = "Default MediaMTX listeners"
  value = {
    rtsp   = "rtsp://mediamtx.${var.domain}:8554/<path>"
    rtmp   = "rtmp://mediamtx.${var.domain}:1935/<path>"
    hls    = "http://mediamtx.${var.domain}:8888/<path>"
    webrtc = "http://mediamtx.${var.domain}:8889/<path>"
    srt    = "srt://mediamtx.${var.domain}:8890?streamid=publish:<path>"
  }
}

output "db_connection_strings" {
  value = {
    for db, d in local.databases :
    db => "postgresql://${d.user}:${d.password}@${var.ips.postgres}:5432/${db}"
  }
  sensitive = true
}

output "ssh_commands" {
  value = merge(
    { for name, _ in local.vms : name => "ssh ${var.ops_user}@${var.ips[name]}" },
    { for name, _ in local.containers : name => "ssh root@${var.ips[name]}" },
  )
}

output "tv_control" {
  description = "TV control page and its PIN"
  value       = { url = "http://<mediamtx LAN IP>/tv/control/", pin = coalesce(var.tv_control_pin, random_password.tv_pin.result) }
  sensitive   = true
}
