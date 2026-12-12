# ── THSpotify: Spotify Connect receiver playing to a USB audio interface ──────
#
# The host has no sound card of its own; a USB interface plugged in later shows
# up under the host's /dev/snd, which is bind-mounted into the container so it
# works on hotplug without touching this config again.

locals {
  proxmox_host = split(":", trimsuffix(trimprefix(var.proxmox_endpoint, "https://"), "/"))[0]

  thspotify_setup_script = templatefile("${path.module}/scripts/thspotify_setup.sh.tpl", {
    device_name = "THSpotify"
  })
}

# Host side: needs root, since raw lxc.* keys and udev rules can't go through the API token.
resource "null_resource" "thspotify_audio_passthrough" {
  triggers = {
    ct_id = proxmox_virtual_environment_container.ct["thspotify"].id
  }

  connection {
    type        = "ssh"
    user        = "root"
    private_key = local.ssh_private_key
    host        = local.proxmox_host
    timeout     = "1m"
  }

  provisioner "remote-exec" {
    inline = [
      "set -e",
      # Load the ALSA core at boot so /dev/snd exists before any card is plugged in.
      "echo snd_timer > /etc/modules-load.d/snd.conf && modprobe snd_timer",
      # The container is unprivileged; open sound devices to it rather than juggling idmaps.
      "echo 'SUBSYSTEM==\"sound\", MODE=\"0666\"' > /etc/udev/rules.d/99-lxc-sound.rules",
      "udevadm control --reload && udevadm trigger --subsystem-match=sound",
      "conf=/etc/pve/lxc/${proxmox_virtual_environment_container.ct["thspotify"].vm_id}.conf",
      "grep -q '^lxc.cgroup2.devices.allow: c 116' $conf || echo 'lxc.cgroup2.devices.allow: c 116:* rwm' >> $conf",
      "grep -q '^lxc.mount.entry: /dev/snd' $conf || echo 'lxc.mount.entry: /dev/snd dev/snd none bind,optional,create=dir' >> $conf",
      "pct reboot ${proxmox_virtual_environment_container.ct["thspotify"].vm_id}",
    ]
  }
}

resource "null_resource" "thspotify_setup" {
  depends_on = [null_resource.adguard_setup, null_resource.thspotify_audio_passthrough]

  triggers = {
    ct_id  = proxmox_virtual_environment_container.ct["thspotify"].id
    script = sha256(local.thspotify_setup_script)
  }

  connection {
    type        = "ssh"
    user        = "root"
    private_key = local.ssh_private_key
    host        = var.ips.thspotify
    # Hop via the host so provisioning needs no laptop route to the internal SDN.
    bastion_host        = local.proxmox_host
    bastion_user        = "root"
    bastion_private_key = local.ssh_private_key
    timeout             = "5m"
  }

  provisioner "file" {
    content     = local.thspotify_setup_script
    destination = "/root/thspotify_setup.sh"
  }

  provisioner "remote-exec" {
    inline = ["bash /root/thspotify_setup.sh", "rm -f /root/thspotify_setup.sh"]
  }
}
