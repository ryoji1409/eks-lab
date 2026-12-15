locals {
  tags = merge({
    Project   = var.cluster_name
    ManagedBy = "opentofu"
  }, var.tags)
}

# VPC / EKS / システムノード / Karpenter（汎用 NodePool）
# 細かい調整（ログ種別、システムノードのタイプなど）は modules/eks-platform/variables.tf を参照し、ここで上書きする。
module "platform" {
  source = "../../modules/eks-platform"

  cluster_name                 = var.cluster_name
  kubernetes_version           = var.kubernetes_version
  endpoint_public_access_cidrs = var.endpoint_public_access_cidrs
  cluster_admin_principal_arns = var.cluster_admin_principal_arns
  nat_type                     = var.nat_type

  # 小さい VPC モード:
  #   vpc_cidr（オンプレミスからルーティング可能な /24）には X-ENI・オンプレミス向け ELB・プライベート NAT Gateway だけを置き、
  #   ノード・Pod は nonroutable_cidr（100.64.0.0/16）に置く
  vpc_cidr         = var.vpc_cidr
  nonroutable_cidr = var.nonroutable_cidr

  # オンプレミスへの通信（既定は無効。検証で Transit Gateway が無ければ作っても使い道は無い）
  enable_private_nat_gateway = var.enable_private_nat_gateway
  onprem_cidrs               = var.onprem_cidrs
  transit_gateway_id         = var.transit_gateway_id

  tags = local.tags
}
