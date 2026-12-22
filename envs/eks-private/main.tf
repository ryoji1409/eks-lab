locals {
  tags = merge({
    Project   = var.cluster_name
    ManagedBy = "opentofu"
  }, var.tags)
}

# 閉域構成:
#   - インターネットへの経路なし（IGW・NAT・パブリックサブネットなし）。AWS API は VPC エンドポイント
#   - ノード・Pod・HyperPod・VPC エンドポイントはすべてセカンダリ CIDR（nonroutable_cidr = 100.64.0.0/16）
#   - vpc_cidr（/24）には X-ENI 用の Intra サブネットと、internal ELB・プライベート NAT Gateway 用のサブネットだけ
#   - DNS Firewall は許可リスト方式（既定は ALERT。確認してから BLOCK）
module "platform" {
  source = "../../modules/eks-platform"

  cluster_name                 = var.cluster_name
  kubernetes_version           = var.kubernetes_version
  cluster_admin_principal_arns = var.cluster_admin_principal_arns

  endpoint_public_access       = var.endpoint_public_access
  endpoint_public_access_cidrs = var.endpoint_public_access_cidrs

  vpc_cidr                    = var.vpc_cidr
  nonroutable_cidr            = var.nonroutable_cidr
  enable_private_cluster      = true
  interface_endpoint_az_count = var.interface_endpoint_az_count

  # Docker Hub のイメージも ECR pull through cache 経由で取る（任意）
  docker_hub_credentials_secret_arn = var.docker_hub_credentials_secret_arn
  # HyperPod のノードが使う（AWS の参考実装の閉域構成と同じ）
  extra_interface_endpoint_services = var.enable_hyperpod ? ["logs", "monitoring"] : []

  dns_firewall_default_action  = var.dns_firewall_default_action
  dns_firewall_allowed_domains = var.dns_firewall_allowed_domains

  enable_private_nat_gateway = var.enable_private_nat_gateway
  onprem_cidrs               = var.onprem_cidrs
  transit_gateway_id         = var.transit_gateway_id

  # HyperPod の依存コンポーネントに amd64 イメージしかないものがあるため、HyperPod を使うなら x86 に限定する
  karpenter_architectures = var.enable_hyperpod ? ["amd64"] : ["arm64", "amd64"]

  tags = local.tags
}
