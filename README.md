# K3s on Hetzner Cloud — Terraform

在 Hetzner Cloud 上部署 K3s Kubernetes 集群（1 master + 9 workers）。

## 架构

```
10 台 cx23 (2C/4GB) — Falkenstein (fsn1)
├── k3s-master-1    →  control-plane
├── k3s-worker-1~9  →  worker
├── k3s-net         →  10.0.0.0/16 私有网络
└── k3s-firewall    →  防火墙规则
```

## 快速开始

```bash
# 1. 复制配置
cp terraform.tfvars.example terraform.tfvars

# 2. 编辑 terraform.tfvars，填入你的 Hetzner API Token
#    https://console.hetzner.cloud → Security → API Tokens

# 3. 部署
terraform init
terraform plan
terraform apply -auto-approve

# 4. 获取 kubeconfig
scp root@$(terraform output -raw master_ip):/etc/rancher/k3s/k3s.yaml ./k3s.yaml
sed -i "s/127.0.0.1/$(terraform output -raw master_ip)/g" ./k3s.yaml
export KUBECONFIG=./k3s.yaml
kubectl get nodes
```

## 变量

| 变量 | 默认值 | 说明 |
|------|--------|------|
| `hcloud_token` | (必填) | Hetzner API Token |
| `server_type` | `cx23` | 服务器规格 |
| `location` | `fsn1` | 机房位置 |
| `ssh_key_name` | `openclaw-server` | SSH 密钥名 |
| `node_count` | `9` | Worker 节点数 |

## 删除集群

```bash
terraform destroy -auto-approve
```
