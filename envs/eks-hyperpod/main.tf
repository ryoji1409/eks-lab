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

  # HyperPod の依存コンポーネント（Kubeflow Training Operator など）が amd64 イメージのみの場合に備え、
  # Karpenter の汎用ノードは x86 に限定する
  karpenter_architectures = ["amd64"]

  tags = local.tags
}
