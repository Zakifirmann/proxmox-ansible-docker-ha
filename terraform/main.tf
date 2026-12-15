resource "proxmox_virtual_environment_vm" "nodes" {
  for_each = var.vms

  name        = each.key
  node_name   = var.proxmox_node
  vm_id       = each.value.vm_id
  description = each.value.description
  tags        = each.value.tags

  on_boot = true
  started = true

  # Ubuntu Cloud image has no qemu-guest-agent pre-installed;
  # Ansible installs and enables it after provisioning.
  agent {
    enabled = false
  }

  clone {
    vm_id = var.template_vm_id
    full  = true
  }

  operating_system {
    type = "l26"
  }

  cpu {
    cores = each.value.cores
    type  = "host"
  }

  memory {
    dedicated = each.value.memory
  }

  scsi_hardware = "virtio-scsi-single"

  disk {
    datastore_id = var.datastore_id
    interface    = "scsi0"
    size         = each.value.disk_gb
    file_format  = "qcow2"
    discard      = "on"
    ssd          = true
  }

  network_device {
    bridge = var.network_bridge
    model  = "virtio"
  }

  initialization {
    datastore_id = var.datastore_id

    ip_config {
      ipv4 {
        address = "${each.value.ip}/${var.cidr_prefix}"
        gateway = var.gateway
      }
    }

    dns {
      servers = var.dns_servers
    }

    user_account {
      username = var.ci_user
      keys     = [var.ssh_public_key]
    }
  }
}

resource "local_file" "ansible_inventory" {
  content = templatefile("${path.module}/inventory.tftpl", {
    loadbalancers = { for k, v in var.vms : k => v if v.role == "loadbalancer" }
    webservers    = { for k, v in var.vms : k => v if v.role == "webserver" }
    monitoring    = { for k, v in var.vms : k => v if v.role == "monitoring" }
    ansible_user  = var.ci_user
  })
  filename        = "${path.module}/../ansible/inventory.ini"
  file_permission = "0644"

  depends_on = [proxmox_virtual_environment_vm.nodes]
}
