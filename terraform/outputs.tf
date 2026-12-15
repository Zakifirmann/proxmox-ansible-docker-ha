output "vm_ips" {
  description = "Provisioned VM IPv4 addresses keyed by hostname"
  value = {
    for name, vm in var.vms : name => vm.ip
  }
}

output "vm_ids" {
  description = "Provisioned Proxmox VM IDs keyed by hostname"
  value = {
    for name, vm in proxmox_virtual_environment_vm.nodes : name => vm.vm_id
  }
}

output "ansible_inventory_path" {
  description = "Path to the generated Ansible inventory file"
  value       = local_file.ansible_inventory.filename
}

output "grafana_url" {
  description = "Grafana dashboard URL"
  value       = "http://${var.vms["monitor"].ip}:3000"
}

output "prometheus_url" {
  description = "Prometheus web UI URL"
  value       = "http://${var.vms["monitor"].ip}:9090"
}
