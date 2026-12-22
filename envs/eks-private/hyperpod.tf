################################################################################
# SageMaker HyperPod（enable_hyperpod = true のときだけ作成）
#
# HyperPod は EKS と同じ VPC に置き、専用のサブネットを 1 つの AZ に作る（AWS の参考実装と同じ）:
#   - GPU インスタンスは 1 台で多くの IP を使う（P5 は 1 台 81 個）。サブネットの大きさは後から変えられない
#   - HyperPod は既定でクラスターのインスタンスを 1 つの AZ に置く。EFA は AZ をまたげない
# サブネットはノードと同じセカンダリ CIDR（100.64.0.0/16）の後ろ側 /19 を使う。
#   ノード用: 100.64.0.0/18 × 3（AZ ごと） / HyperPod 用: 100.64.192.0/19
################################################################################
locals {
  # セカンダリ CIDR の関連付けを待つため、モジュールの出力経由で参照する
  nonroutable_cidr_block = one([for c in module.platform.secondary_cidr_blocks : c if c == var.nonroutable_cidr])
  hyperpod_az            = module.platform.azs[var.hyperpod_subnet_az_index]
}

resource "aws_subnet" "hyperpod" {
  count = var.enable_hyperpod ? 1 : 0

  vpc_id            = module.platform.vpc_id
  availability_zone = local.hyperpod_az
  cidr_block        = cidrsubnet(local.nonroutable_cidr_block, 3, 6) # 100.64.192.0/19（約 8,000 IP）

  tags = { Name = "${var.cluster_name}-hyperpod-${local.hyperpod_az}" }
}

# ノードと同じルートテーブル（インターネットへの経路なし。S3 ゲートウェイエンドポイントの経路あり）。
# ライフサイクルスクリプトは S3 から取るので、S3 の経路が必須
resource "aws_route_table_association" "hyperpod" {
  count = var.enable_hyperpod ? 1 : 0

  subnet_id      = aws_subnet.hyperpod[0].id
  route_table_id = module.platform.private_route_table_ids[0]
}

# EFA の要件: 同じ SG を付けたもの同士の通信をすべて許可する（自己参照）
resource "aws_security_group" "hyperpod_efa" {
  count = var.enable_hyperpod ? 1 : 0

  name_prefix = "${var.cluster_name}-hyperpod-efa-"
  description = "SageMaker HyperPod EFA: all traffic within this security group"
  vpc_id      = module.platform.vpc_id

  tags = { Name = "${var.cluster_name}-hyperpod-efa" }

  lifecycle {
    create_before_destroy = true
  }
}

resource "aws_vpc_security_group_ingress_rule" "hyperpod_efa_self" {
  count = var.enable_hyperpod ? 1 : 0

  security_group_id            = aws_security_group.hyperpod_efa[0].id
  description                  = "EFA: all traffic from the same security group"
  ip_protocol                  = "-1"
  referenced_security_group_id = aws_security_group.hyperpod_efa[0].id
}

resource "aws_vpc_security_group_egress_rule" "hyperpod_efa_self" {
  count = var.enable_hyperpod ? 1 : 0

  security_group_id            = aws_security_group.hyperpod_efa[0].id
  description                  = "EFA: all traffic to the same security group"
  ip_protocol                  = "-1"
  referenced_security_group_id = aws_security_group.hyperpod_efa[0].id
}

module "hyperpod" {
  source = "../../modules/hyperpod"
  count  = var.enable_hyperpod ? 1 : 0

  cluster_name    = module.platform.cluster_name
  cluster_arn     = module.platform.cluster_arn
  cluster_ready   = module.platform.karpenter_ready
  region          = var.region
  subnet_ids      = [aws_subnet.hyperpod[0].id]
  instance_groups = var.hyperpod_instance_groups
  node_recovery   = var.hyperpod_node_recovery
  helm_chart_path = var.hyperpod_helm_chart_path

  # セキュリティグループ:
  #   - クラスター SG: コントロールプレーン（X-ENI）と相互に通信できる
  #   - ノード SG    : システムノード・Karpenter ノードと相互に通信できる（VPC エンドポイントへも届く）
  #   - EFA SG       : HyperPod ノード同士の EFA 通信
  security_group_ids = [
    module.platform.cluster_primary_security_group_id,
    module.platform.node_security_group_id,
    aws_security_group.hyperpod_efa[0].id,
  ]

  # HyperPod ノード上の Pod も ECR Public のイメージを pull through cache で取れるようにする
  additional_execution_role_policy_arns = {
    EcrPullThroughCache = module.platform.ecr_pull_through_cache_policy_arn
  }

  tags = local.tags
}
