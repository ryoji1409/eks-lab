################################################################################
# SageMaker HyperPod（EKS オーケストレーション）
#
# 既存の EKS クラスター（modules/eks-platform）に、SageMaker が管理する ml.* インスタンス群を
# ノードとして参加させる。envs/eks-hyperpod と envs/eks-private から使う。作成の流れ:
#
#   1. S3 にライフサイクルスクリプトを置く
#   2. HyperPod ノード用の実行ロール（IAM）を作る
#   3. EKS に HyperPod の依存コンポーネント（Helm チャート）を入れる
#   4. HyperPod クラスター（awscc_sagemaker_cluster）を作る
#      → ノードが EKS に参加する（アクセスエントリは HyperPod が自動で作成）
#
# 参考: https://github.com/awslabs/awsome-distributed-ai （architectures/sagemaker-hyperpod-eks/terraform-modules）
################################################################################
data "aws_partition" "current" {}

locals {
  hyperpod_cluster_name = "${var.cluster_name}-hyperpod"
  lifecycle_prefix      = "lifecycle-scripts"
}

################################################################################
# 1. ライフサイクルスクリプト用 S3 バケット
################################################################################
resource "aws_s3_bucket" "lifecycle" {
  bucket_prefix = "${var.cluster_name}-hp-lifecycle-"
  force_destroy = true # 検証用: destroy 時に中身ごと消す
}

resource "aws_s3_bucket_public_access_block" "lifecycle" {
  bucket = aws_s3_bucket.lifecycle.id

  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_object" "on_create" {
  bucket = aws_s3_bucket.lifecycle.id
  key    = "${local.lifecycle_prefix}/on_create.sh"
  source = "${path.module}/lifecycle/on_create.sh"
  etag   = filemd5("${path.module}/lifecycle/on_create.sh")
}

################################################################################
# 2. HyperPod ノードの実行ロール
#    SageMaker がこのロールで ENI を作り、ノード上の kubelet / VPC CNI もこのロールで動く
################################################################################
data "aws_iam_policy_document" "hyperpod_assume" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["sagemaker.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "hyperpod_execution" {
  name               = "${local.hyperpod_cluster_name}-exec"
  assume_role_policy = data.aws_iam_policy_document.hyperpod_assume.json
}

# AWS 管理ポリシー: HyperPod インスタンスの基本権限 / VPC CNI / ECR からのイメージ取得
resource "aws_iam_role_policy_attachment" "hyperpod_managed" {
  for_each = toset([
    "AmazonSageMakerClusterInstanceRolePolicy",
    "AmazonEKS_CNI_Policy",
    "AmazonEC2ContainerRegistryReadOnly",
  ])

  role       = aws_iam_role.hyperpod_execution.name
  policy_arn = "arn:${data.aws_partition.current.partition}:iam::aws:policy/${each.value}"
}

data "aws_iam_policy_document" "hyperpod_execution" {
  # SageMaker が顧客 VPC にノード用 ENI を作るための権限
  statement {
    sid = "VpcNetworking"
    actions = [
      "ec2:CreateNetworkInterfacePermission",
      "ec2:DeleteNetworkInterfacePermission",
      "ec2:DescribeVpcs",
      "ec2:DescribeDhcpOptions",
      "ec2:DescribeSecurityGroups",
    ]
    resources = ["*"]
  }

  # ライフサイクルスクリプトの読み取り
  statement {
    sid       = "LifecycleScripts"
    actions   = ["s3:ListBucket", "s3:GetObject"]
    resources = [aws_s3_bucket.lifecycle.arn, "${aws_s3_bucket.lifecycle.arn}/*"]
  }

  # HyperPod ノード上の Pod で EKS Pod Identity を使うため
  statement {
    sid       = "PodIdentity"
    actions   = ["eks-auth:AssumeRoleForPodIdentity"]
    resources = [var.cluster_arn]
  }

  statement {
    sid       = "HealthMonitoring"
    actions   = ["cloudwatch:DescribeAlarms"]
    resources = ["*"]
  }
}

resource "aws_iam_role_policy" "hyperpod_execution" {
  name   = "hyperpod-execution"
  role   = aws_iam_role.hyperpod_execution.id
  policy = data.aws_iam_policy_document.hyperpod_execution.json
}

# 環境ごとに足すポリシー（例: 閉域構成の ECR pull through cache）
resource "aws_iam_role_policy_attachment" "additional" {
  for_each = var.additional_execution_role_policy_arns

  role       = aws_iam_role.hyperpod_execution.name
  policy_arn = each.value
}

################################################################################
# 3. HyperPod の依存コンポーネント（Helm）
#    health-monitoring-agent / deep-health-check / job-auto-restart（HyperPod 固有）と、
#    NVIDIA device plugin / Kubeflow Training Operator / MPI Operator（OSS）をまとめて入れる。
#    多くは HyperPod ノードにだけ載る（nodeAffinity: sagemaker.amazonaws.com/compute-type）
#
#    チャートは事前に取得しておく: modules/hyperpod/scripts/fetch-helm-chart.sh
################################################################################
locals {
  hyperpod_regional_values = "${var.helm_chart_path}/regional-values/values-${var.region}.yaml"
}

# EKS 側（ノード・CoreDNS など）の準備ができてから Helm チャートを入れるための目印
resource "terraform_data" "cluster_ready" {
  input = var.cluster_ready
}

resource "helm_release" "hyperpod_dependencies" {
  name              = "hyperpod-dependencies"
  namespace         = "kube-system"
  chart             = var.helm_chart_path
  dependency_update = true
  wait              = false # HyperPod ノードができるまで DaemonSet は揃わない

  # リージョンごとのイメージ（ECR）の設定
  values = fileexists(local.hyperpod_regional_values) ? [file(local.hyperpod_regional_values)] : []

  set = [
    { name = "health-monitoring-agent.region", value = var.region },
    { name = "hyperpod-kubernetes-resource-monitor.region", value = var.region },
    { name = "cert-manager.enabled", value = "false" },
    { name = "mlflow.enabled", value = "false" },
  ]

  depends_on = [terraform_data.cluster_ready]
}

################################################################################
# 4. HyperPod クラスター
################################################################################
resource "awscc_sagemaker_cluster" "this" {
  cluster_name = local.hyperpod_cluster_name

  orchestrator = {
    eks = {
      cluster_arn = var.cluster_arn
    }
  }

  # 故障ノードの自動交換
  node_recovery = var.node_recovery

  # HyperPod ノードの ENI は subnet_ids のサブネットに作られる。
  # セキュリティグループは環境側で渡す。最低限:
  #   - クラスター SG: コントロールプレーン（X-ENI）と相互に通信できる
  #   - ノード SG    : システムノード・Karpenter ノードと相互に通信できる
  vpc_config = {
    subnets            = var.subnet_ids
    security_group_ids = var.security_group_ids
  }

  instance_groups = [
    for g in var.instance_groups : merge(
      {
        instance_group_name = g.name
        instance_type       = g.instance_type
        instance_count      = g.instance_count
        threads_per_core    = g.threads_per_core
        execution_role      = aws_iam_role.hyperpod_execution.arn
        life_cycle_config = {
          source_s3_uri = "s3://${aws_s3_bucket.lifecycle.id}/${local.lifecycle_prefix}"
          on_create     = "on_create.sh"
        }
        instance_storage_configs = [
          {
            ebs_volume_config = {
              volume_size_in_gb = g.ebs_volume_size_in_gb
            }
          }
        ]
      },
      # 空リストを渡すと API がエラーにするため、指定したときだけ含める
      length(g.deep_health_checks) > 0 ? { on_start_deep_health_checks = g.deep_health_checks } : {}
    )
  ]

  # AWS プロバイダの default_tags は awscc には効かないので明示する
  tags = [for k, v in var.tags : { key = k, value = v }]

  depends_on = [
    helm_release.hyperpod_dependencies,
    aws_s3_object.on_create,
    aws_iam_role_policy.hyperpod_execution,
    aws_iam_role_policy_attachment.hyperpod_managed,
    aws_iam_role_policy_attachment.additional,
  ]
}
