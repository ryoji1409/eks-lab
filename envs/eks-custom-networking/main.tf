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

  # VPC CNI カスタムネットワーキング: ノードは 10.0.0.0/16、Pod は 100.64.0.0/16 から IP を取る
  enable_custom_networking = true
  pod_cidr                 = var.pod_cidr

  tags = local.tags
}
