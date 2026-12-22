################################################################################
# システム用マネージドノードグループ（Karpenter controller / CoreDNS / AWS Load Balancer Controller）
# アプリケーション用ノードは Karpenter が起動する（karpenter.tf）。
################################################################################
module "system_node_group" {
  source  = "terraform-aws-modules/eks/aws//modules/eks-managed-node-group"
  version = "~> 21.0"

  name               = "system"
  cluster_name       = module.eks.cluster_name
  kubernetes_version = module.eks.cluster_version
  subnet_ids         = module.vpc.private_subnets

  # EKS モジュールの外で作る場合に必要な情報（ないとノードがクラスターに参加できない）
  cluster_endpoint                  = module.eks.cluster_endpoint
  cluster_auth_base64               = module.eks.cluster_certificate_authority_data
  cluster_service_cidr              = module.eks.cluster_service_cidr
  cluster_primary_security_group_id = module.eks.cluster_primary_security_group_id
  vpc_security_group_ids            = [module.eks.node_security_group_id]

  ami_type       = "AL2023_ARM_64_STANDARD" # Graviton
  instance_types = var.system_node_instance_types
  capacity_type  = var.system_node_capacity_type

  min_size     = var.system_node_count
  max_size     = var.system_node_count + 1
  desired_size = var.system_node_count

  # IMDSv2 必須・ホップ制限 1（Pod からノードの IAM 認証情報を取らせない）
  metadata_options = {
    http_endpoint               = "enabled"
    http_tokens                 = "required"
    http_put_response_hop_limit = 1
  }

  # VPC CNI の権限は Pod Identity で aws-node に渡すので、ノードのロールには付けない（iam.tf）
  iam_role_attach_cni_policy = false

  # SSH ではなく SSM Session Manager でノードに入る（Karpenter のノードと同じ）
  # 閉域構成では ECR pull through cache の権限も足す（private_cluster.tf）
  iam_role_additional_policies = merge({
    AmazonSSMManagedInstanceCore = "arn:${data.aws_partition.current.partition}:iam::aws:policy/AmazonSSMManagedInstanceCore"
  }, local.node_private_cluster_policies)

  labels = {
    # Karpenter を Karpenter 管理外のノードで動かすためのラベル
    "karpenter.sh/controller" = "true"
  }

  # システム系（Karpenter・CoreDNS は toleration 済み）以外の Pod を載せない。
  # アプリ用 Pod は Karpenter が起動するノードに載る
  taints = {
    critical_addons_only = {
      key    = "CriticalAddonsOnly"
      value  = "true"
      effect = "NO_SCHEDULE"
    }
  }

  tags = var.tags

  # カスタムネットワーキング時は ENIConfig ができてからノードを起動する（無効時は空なので影響なし）
  depends_on = [kubectl_manifest.eni_config]
}

################################################################################
# CoreDNS（ノードができてから入れる）
################################################################################
data "aws_eks_addon_version" "coredns" {
  addon_name         = "coredns"
  kubernetes_version = module.eks.cluster_version
  most_recent        = true
}

resource "aws_eks_addon" "coredns" {
  cluster_name                = module.eks.cluster_name
  addon_name                  = "coredns"
  addon_version               = data.aws_eks_addon_version.coredns.version
  resolve_conflicts_on_create = "OVERWRITE"
  resolve_conflicts_on_update = "OVERWRITE"

  tags = var.tags

  depends_on = [module.system_node_group]
}
