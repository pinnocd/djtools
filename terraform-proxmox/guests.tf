locals {
  # Provisioners hop through the host to reach guests on the internal SDN.
  proxmox_host = split(":", trimsuffix(trimprefix(var.proxmox_endpoint, "https://"), "/"))[0]

  ssh_public_key  = trimspace(file(pathexpand(var.ssh_public_key_path)))
  ssh_private_key = file(pathexpand(var.ssh_private_key_path))

  internal_address = {
    for name, ip in var.ips : name => "${ip}/${split("/", var.internal_cidr)[1]}"
  }

  # VMIDs mirror the last octet of each guest's IP.
  vms = {
    webapps  = { vmid = 101, cores = 2, memory = 4096, disk = 32 }
    postgres = { vmid = 102, cores = 2, memory = 4096, disk = 40 }
  }
  containers = {
    mediamtx = { vmid = 103, cores = 2, memory = 1024, disk = 8 }
    adguard  = { vmid = 104, cores = 1, memory = 512, disk = 4 }
  }
}

# ── Images ────────────────────────────────────────────────────────────────────

resource "proxmox_download_file" "ubuntu_cloud" {
  node_name    = var.proxmox_node
  datastore_id = var.image_datastore
  content_type = "import"
  url          = "https://cloud-images.ubuntu.com/releases/26.04/release/ubuntu-26.04-server-cloudimg-amd64.img"
  # The import content type only accepts .qcow2/.raw/.vmdk names.
  file_name = "ubuntu-26.04-server-cloudimg-amd64.qcow2"
  # Ubuntu refreshes this image in place; don't re-download (and churn) on every size change.
  overwrite = false
}

resource "proxmox_download_file" "debian_lxc" {
  node_name    = var.proxmox_node
  datastore_id = var.image_datastore
  content_type = "vztmpl"
  url          = "http://download.proxmox.com/images/system/debian-13-standard_13.1-2_amd64.tar.zst"
  overwrite    = false
}

# ── VMs: webapps, postgres ────────────────────────────────────────────────────

resource "proxmox_virtual_environment_vm" "vm" {
  for_each = local.vms

  name      = each.key
  node_name = var.proxmox_node
  vm_id     = each.value.vmid
  tags      = ["terraform", each.key]
  on_boot   = true
  started   = true

  machine       = "q35"
  scsi_hardware = "virtio-scsi-single"

  operating_system {
    type = "l26"
  }

  # The stock cloud image has no guest agent; IPs are static so we don't need it.
  agent {
    enabled = false
  }

  cpu {
    cores = each.value.cores
    type  = "host"
  }

  memory {
    dedicated = each.value.memory
  }

  disk {
    datastore_id = var.vm_datastore
    import_from  = proxmox_download_file.ubuntu_cloud.id
    interface    = "scsi0"
    size         = each.value.disk
    discard      = "on"
    iothread     = true
    ssd          = true
  }

  # NIC order matters: ip_config blocks below are matched to NICs in sequence.
  network_device {
    bridge = proxmox_sdn_vnet.internal.id
    model  = "virtio"
  }

  dynamic "network_device" {
    for_each = contains(var.public_guests, each.key) ? [1] : []
    content {
      bridge = var.bridge
      model  = "virtio"
    }
  }

  # Ubuntu cloud images log to the serial console.
  serial_device {}

  vga {
    type = "serial0"
  }

  initialization {
    datastore_id = var.vm_datastore

    # Public guests take their default route from LAN DHCP; internal-only ones go via the host.
    ip_config {
      ipv4 {
        address = local.internal_address[each.key]
        gateway = contains(var.public_guests, each.key) ? null : var.internal_gateway
      }
    }

    dynamic "ip_config" {
      for_each = contains(var.public_guests, each.key) ? [1] : []
      content {
        ipv4 {
          address = "dhcp"
        }
      }
    }

    dns {
      servers = [var.ips.adguard]
    }

    user_account {
      username = var.ops_user
      keys     = [local.ssh_public_key]
    }
  }

  depends_on = [proxmox_sdn_applier.internal]

  lifecycle {
    # A refreshed base image or rotated key must never rebuild a live VM.
    ignore_changes = [disk[0].import_from, initialization[0].user_account]
  }
}

# ── LXCs: mediamtx, adguard ───────────────────────────────────────────────────

resource "proxmox_virtual_environment_container" "ct" {
  for_each = local.containers

  node_name     = var.proxmox_node
  vm_id         = each.value.vmid
  tags          = ["terraform", each.key]
  unprivileged  = true
  start_on_boot = true
  started       = true

  features {
    nesting = true
  }

  operating_system {
    template_file_id = proxmox_download_file.debian_lxc.id
    type             = "debian"
  }

  cpu {
    cores = each.value.cores
  }

  memory {
    dedicated = each.value.memory
    swap      = 512
  }

  disk {
    datastore_id = var.vm_datastore
    size         = each.value.disk
  }

  network_interface {
    name   = "eth0"
    bridge = proxmox_sdn_vnet.internal.id
  }

  dynamic "network_interface" {
    for_each = contains(var.public_guests, each.key) ? [1] : []
    content {
      name   = "eth1"
      bridge = var.bridge
    }
  }

  initialization {
    hostname = each.key

    ip_config {
      ipv4 {
        address = local.internal_address[each.key]
        gateway = contains(var.public_guests, each.key) ? null : var.internal_gateway
      }
    }

    dynamic "ip_config" {
      for_each = contains(var.public_guests, each.key) ? [1] : []
      content {
        ipv4 {
          address = "dhcp"
        }
      }
    }

    # AdGuard resolves via public DNS; everything else resolves via AdGuard.
    dns {
      servers = each.key == "adguard" ? var.public_dns : [var.ips.adguard]
    }

    user_account {
      keys = [local.ssh_public_key]
    }
  }

  depends_on = [proxmox_sdn_applier.internal]

  lifecycle {
    ignore_changes = [operating_system[0].template_file_id, initialization[0].user_account]
  }
}
