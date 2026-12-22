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

# SageMaker HyperPod（modules/hyperpod）
# HyperPod ノードの ENI は EKS ノードと同じプライベートサブネットに作る（検証用に 1 台なので専用サブネットは作らない）
module "hyperpod" {
  source = "../../modules/hyperpod"

  cluster_name    = module.platform.cluster_name
  cluster_arn     = module.platform.cluster_arn
  cluster_ready   = module.platform.karpenter_ready
  region          = var.region
  subnet_ids      = module.platform.private_subnets
  instance_groups = var.hyperpod_instance_groups
  node_recovery   = var.hyperpod_node_recovery
  helm_chart_path = var.hyperpod_helm_chart_path

  # セキュリティグループ:
  #   - クラスター SG: コントロールプレーン（X-ENI）と相互に通信できる
  #   - ノード SG    : システムノード・Karpenter ノードと相互に通信できる
  security_group_ids = [
    module.platform.cluster_primary_security_group_id,
    module.platform.node_security_group_id,
  ]

  tags = local.tags
}

# 以前は hyperpod.tf としてこの環境に直接書いていた。state を引き継ぐための移動
moved {
  from = aws_s3_bucket.lifecycle
  to   = module.hyperpod.aws_s3_bucket.lifecycle
}
moved {
  from = aws_s3_bucket_public_access_block.lifecycle
  to   = module.hyperpod.aws_s3_bucket_public_access_block.lifecycle
}
moved {
  from = aws_s3_object.on_create
  to   = module.hyperpod.aws_s3_object.on_create
}
moved {
  from = aws_iam_role.hyperpod_execution
  to   = module.hyperpod.aws_iam_role.hyperpod_execution
}
moved {
  from = aws_iam_role_policy_attachment.hyperpod_managed
  to   = module.hyperpod.aws_iam_role_policy_attachment.hyperpod_managed
}
moved {
  from = aws_iam_role_policy.hyperpod_execution
  to   = module.hyperpod.aws_iam_role_policy.hyperpod_execution
}
moved {
  from = helm_release.hyperpod_dependencies
  to   = module.hyperpod.helm_release.hyperpod_dependencies
}
moved {
  from = awscc_sagemaker_cluster.this
  to   = module.hyperpod.awscc_sagemaker_cluster.this
}
