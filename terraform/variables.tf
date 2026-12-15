variable "proxmox_endpoint" {
  description = "Proxmox VE API endpoint URL (e.g. https://192.168.100.19:8006/)"
  type        = string
}

variable "proxmox_api_token" {
  description = "Proxmox VE API token in format user@realm!tokenid=secret"
  type        = string
  sensitive   = true
}

variable "proxmox_insecure" {
  description = "Allow self-signed TLS certificates on Proxmox VE API"
  type        = bool
  default     = true
}

variable "proxmox_node" {
  description = "Target Proxmox VE node name"
  type        = string
  default     = "pve"
}

variable "template_vm_id" {
  description = "VM ID of the Ubuntu Cloud-Init template"
  type        = number
  default     = 9000
}

variable "datastore_id" {
  description = "Proxmox datastore ID for VM disks and Cloud-Init drives"
  type        = string
  default     = "local"
}

variable "network_bridge" {
  description = "Proxmox network bridge for VMs"
  type        = string
  default     = "vmbr0"
}

variable "cidr_prefix" {
  description = "IPv4 subnet prefix length"
  type        = number
  default     = 24
}

variable "gateway" {
  description = "Default IPv4 gateway"
  type        = string
  default     = "192.168.100.1"
}

variable "dns_servers" {
  description = "DNS resolvers configured via Cloud-Init"
  type        = list(string)
  default     = ["1.1.1.1", "8.8.8.8"]
}

variable "ci_user" {
  description = "Cloud-Init default SSH/sudo user"
  type        = string
  default     = "zaki"
}

variable "ssh_public_key" {
  description = "SSH public key injected via Cloud-Init"
  type        = string
}

variable "vms" {
  description = "Map of VM definitions to provision"
  type = map(object({
    vm_id       = number
    role        = string
    ip          = string
    cores       = number
    memory      = number
    disk_gb     = number
    description = string
    tags        = list(string)
  }))
  default = {
    lb-nginx = {
      vm_id       = 100
      role        = "loadbalancer"
      ip          = "192.168.100.210"
      cores       = 1
      memory      = 1024
      disk_gb     = 10
      description = "Nginx HA Load Balancer"
      tags        = ["loadbalancer", "nginx", "ha"]
    }
    worker-1 = {
      vm_id       = 101
      role        = "webserver"
      ip          = "192.168.100.211"
      cores       = 2
      memory      = 1536
      disk_gb     = 10
      description = "Docker Nginx Worker 1"
      tags        = ["webserver", "docker", "worker"]
    }
    worker-2 = {
      vm_id       = 102
      role        = "webserver"
      ip          = "192.168.100.212"
      cores       = 2
      memory      = 1536
      disk_gb     = 10
      description = "Docker Nginx Worker 2"
      tags        = ["webserver", "docker", "worker"]
    }
    worker-3 = {
      vm_id       = 103
      role        = "webserver"
      ip          = "192.168.100.213"
      cores       = 2
      memory      = 1536
      disk_gb     = 10
      description = "Docker Nginx Worker 3"
      tags        = ["webserver", "docker", "worker"]
    }
    monitor = {
      vm_id       = 104
      role        = "monitoring"
      ip          = "192.168.100.214"
      cores       = 2
      memory      = 1536
      disk_gb     = 10
      description = "Prometheus & Grafana Observability Node"
      tags        = ["monitoring", "prometheus", "grafana"]
    }
  }
}
