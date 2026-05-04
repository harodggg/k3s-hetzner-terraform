terraform {
  required_providers {
    hcloud = {
      source  = "hetznercloud/hcloud"
      version = "~> 1.47"
    }
  }
}

variable "hcloud_token" {
  description = "Hetzner Cloud API Token"
  type        = string
  sensitive   = true
}

variable "server_type" {
  description = "Hetzner server type"
  type        = string
  default     = "cx23"
}

variable "location" {
  description = "Hetzner datacenter location"
  type        = string
  default     = "fsn1"
}

variable "ssh_key_name" {
  description = "SSH key name in Hetzner project"
  type        = string
  default     = "openclaw-server"
}

variable "node_count" {
  description = "Number of worker nodes"
  type        = number
  default     = 9
}

locals {
  cluster_name = "k3s-cluster"
  master_name  = "${local.cluster_name}-master-1"
  worker_names = [for i in range(1, var.node_count + 1) : "${local.cluster_name}-worker-${i}"]
}

provider "hcloud" {
  token = var.hcloud_token
}

# ─── SSH Key ────────────────────────────────────────────
data "hcloud_ssh_key" "default" {
  name = var.ssh_key_name
}

# ─── Network ────────────────────────────────────────────
resource "hcloud_network" "k3s" {
  name     = "${local.cluster_name}-net"
  ip_range = "10.0.0.0/16"
}

resource "hcloud_network_subnet" "k3s" {
  network_id    = hcloud_network.k3s.id
  type          = "cloud"
  network_zone  = "eu-central"
  ip_range      = "10.0.0.0/16"
}

# ─── Firewall ───────────────────────────────────────────
resource "hcloud_firewall" "k3s" {
  name = "${local.cluster_name}-firewall"

  rule {
    direction  = "in"
    protocol   = "tcp"
    port       = "22"
    source_ips = ["0.0.0.0/0", "::/0"]
    description = "SSH"
  }
  rule {
    direction  = "in"
    protocol   = "tcp"
    port       = "6443"
    source_ips = ["0.0.0.0/0", "::/0"]
    description = "K3s API Server"
  }
  rule {
    direction  = "in"
    protocol   = "tcp"
    port       = "2379-2380"
    source_ips = ["10.0.0.0/8"]
    description = "etcd"
  }
  rule {
    direction  = "in"
    protocol   = "udp"
    port       = "8472"
    source_ips = ["10.0.0.0/8"]
    description = "Flannel VXLAN"
  }
  rule {
    direction  = "in"
    protocol   = "tcp"
    port       = "10250"
    source_ips = ["10.0.0.0/8"]
    description = "kubelet"
  }
  rule {
    direction  = "in"
    protocol   = "tcp"
    port       = "30443"
    source_ips = ["0.0.0.0/0", "::/0"]
    description = "Kubernetes Dashboard"
  }
  rule {
    direction  = "in"
    protocol   = "tcp"
    port       = "30444"
    source_ips = ["0.0.0.0/0", "::/0"]
    description = "ArgoCD Dashboard"
  }
}

# ─── Master Node ────────────────────────────────────────
resource "hcloud_server" "master" {
  name        = local.master_name
  server_type = var.server_type
  image       = "ubuntu-24.04"
  location    = var.location
  ssh_keys    = [data.hcloud_ssh_key.default.id]
  firewall_ids = [hcloud_firewall.k3s.id]

  labels = {
    k3s  = "master"
    role = "control-plane"
  }

  user_data = <<-EOF
    #cloud-config
    package_update: true
    packages:
      - curl
    runcmd:
      - swapoff -a && sed -i '/ swap / s/^/#/' /etc/fstab
      - curl -sfL https://get.k3s.io | sh -s - server
        --node-ip ${cidrhost(hcloud_network_subnet.k3s.ip_range, 7)}
        --advertise-address ${cidrhost(hcloud_network_subnet.k3s.ip_range, 7)}
        --flannel-backend vxlan
        --cluster-cidr 10.244.0.0/16
        --service-cidr 10.96.0.0/12
        --disable traefik
        --disable servicelb
        --flannel-iface enp7s0
  EOF

  depends_on = [hcloud_network_subnet.k3s]
}

resource "hcloud_server_network" "master" {
  server_id = hcloud_server.master.id
  network_id = hcloud_network.k3s.id
  ip         = cidrhost(hcloud_network_subnet.k3s.ip_range, 7)
}

# ─── Worker Nodes ───────────────────────────────────────
resource "hcloud_server" "worker" {
  count       = var.node_count
  name        = local.worker_names[count.index]
  server_type = var.server_type
  image       = "ubuntu-24.04"
  location    = var.location
  ssh_keys    = [data.hcloud_ssh_key.default.id]
  firewall_ids = [hcloud_firewall.k3s.id]

  labels = {
    k3s  = "worker"
    role = "worker"
  }

  user_data = <<-EOF
    #cloud-config
    package_update: true
    packages:
      - curl
    runcmd:
      - swapoff -a && sed -i '/ swap / s/^/#/' /etc/fstab
  EOF
}

resource "hcloud_server_network" "worker" {
  count      = var.node_count
  server_id  = hcloud_server.worker[count.index].id
  network_id = hcloud_network.k3s.id
  ip         = cidrhost(hcloud_network_subnet.k3s.ip_range, count.index + 2)
}

# ─── Outputs ────────────────────────────────────────────
output "master_ip" {
  value       = hcloud_server.master.ipv4_address
  description = "Master node public IP"
}

output "worker_ips" {
  value       = hcloud_server.worker[*].ipv4_address
  description = "Worker node public IPs"
}

output "kubeconfig_command" {
  value       = "scp root@${hcloud_server.master.ipv4_address}:/etc/rancher/k3s/k3s.yaml ./k3s.yaml && sed -i 's/127.0.0.1/${hcloud_server.master.ipv4_address}/g' ./k3s.yaml"
  description = "Command to fetch kubeconfig"
}

output "cluster_name" {
  value       = local.cluster_name
  description = "Cluster name"
}

output "node_count" {
  value       = var.node_count + 1
  description = "Total nodes (1 master + N workers)"
}
