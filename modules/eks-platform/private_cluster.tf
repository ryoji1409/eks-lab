################################################################################
# 閉域構成（enable_private_cluster = true のときだけ作成）
# https://docs.aws.amazon.com/eks/latest/userguide/private-clusters.html
#
# インターネットへの経路（IGW・NAT）は vpc.tf で作らない。代わりに:
#   - インターフェイスエンドポイント : AWS API（ec2 / ecr / sts / eks / ssm など）へ VPC 内から届く
#   - S3 ゲートウェイエンドポイント   : security.tf（ECR のイメージ本体は S3 にある）
#   - ECR pull through cache          : ECR Public のイメージ（Karpenter・LB Controller）と、
#                                       任意で Docker Hub のイメージを自分の ECR 経由で取る。
#                                       上流からの取り込みは AWS 側が行うので、VPC に経路は要らない
################################################################################
locals {
  interface_endpoint_services = local.private_cluster ? toset(concat(var.interface_endpoint_services, var.extra_interface_endpoint_services)) : toset([])

  # エンドポイントの ENI はノード用サブネット（小さい VPC モードでは 100.64 側）に置く
  interface_endpoint_subnet_ids = slice(module.vpc.private_subnets, 0, var.interface_endpoint_az_count)

  # ECR pull through cache で取ったイメージのリポジトリ（<アカウント>.dkr.ecr.<リージョン>.amazonaws.com/ecr-public/...）
  ecr_registry          = "${data.aws_caller_identity.current.account_id}.dkr.ecr.${data.aws_region.current.region}.amazonaws.com"
  ecr_public_cache_repo = "${local.ecr_registry}/ecr-public"

  # Docker Hub（任意）: <アカウント>.dkr.ecr.<リージョン>.amazonaws.com/docker-hub/library/nginx:latest のように使う
  docker_hub_cache_enabled = local.private_cluster && var.docker_hub_credentials_secret_arn != null
  docker_hub_cache_repo    = "${local.ecr_registry}/docker-hub"

  # pull through cache のリポジトリの接頭辞（ノードの権限の対象）
  # Quay（Argo CD など）と registry.k8s.io（kubectl など）は認証なしで取り込める
  quay_cache_repo = "${local.ecr_registry}/quay"
  k8s_cache_repo  = "${local.ecr_registry}/k8s"

  # pull through cache のリポジトリの接頭辞（ノードの権限の対象）
  pull_through_cache_prefixes = concat(["ecr-public", "quay", "k8s"], local.docker_hub_cache_enabled ? ["docker-hub"] : [])
}

# エンドポイントの SG: VPC 内（プライマリ + セカンダリ CIDR）からの HTTPS だけ受ける
resource "aws_security_group" "vpc_endpoints" {
  count = local.private_cluster ? 1 : 0

  name_prefix = "${var.cluster_name}-vpce-"
  description = "Interface VPC endpoints: HTTPS from inside the VPC"
  vpc_id      = module.vpc.vpc_id

  tags = merge(var.tags, { Name = "${var.cluster_name}-vpce" })

  lifecycle {
    create_before_destroy = true
  }
}

resource "aws_vpc_security_group_ingress_rule" "vpc_endpoints_https" {
  for_each = local.private_cluster ? toset(concat([var.vpc_cidr], local.secondary_cidr_blocks)) : toset([])

  security_group_id = aws_security_group.vpc_endpoints[0].id
  description       = "HTTPS from ${each.value}"
  ip_protocol       = "tcp"
  from_port         = 443
  to_port           = 443
  cidr_ipv4         = each.value
}

resource "aws_vpc_endpoint" "interface" {
  for_each = local.interface_endpoint_services

  vpc_id              = module.vpc.vpc_id
  service_name        = "com.amazonaws.${data.aws_region.current.region}.${each.value}"
  vpc_endpoint_type   = "Interface"
  subnet_ids          = local.interface_endpoint_subnet_ids
  security_group_ids  = [aws_security_group.vpc_endpoints[0].id]
  private_dns_enabled = true # ec2.ap-northeast-1.amazonaws.com などの通常の名前がエンドポイントの IP に解決される

  tags = merge(var.tags, { Name = "${var.cluster_name}-${each.value}" })

  # セカンダリ CIDR のサブネットに置くので、関連付けが終わってから作る
  depends_on = [module.vpc]
}

################################################################################
# ECR pull through cache（ECR Public・Quay・registry.k8s.io・Docker Hub → 自分の ECR）
# 初回の pull で ecr-public/<元のリポジトリ> が自動で作られ、以降はキャッシュから取る
################################################################################
resource "aws_ecr_pull_through_cache_rule" "ecr_public" {
  count = local.private_cluster ? 1 : 0

  ecr_repository_prefix = "ecr-public"
  upstream_registry_url = "public.ecr.aws"
}

# Quay（quay.io）: Argo CD 本体のイメージ（quay.io/argoproj/argocd）など
resource "aws_ecr_pull_through_cache_rule" "quay" {
  count = local.private_cluster ? 1 : 0

  ecr_repository_prefix = "quay"
  upstream_registry_url = "quay.io"
}

# Kubernetes のレジストリ（registry.k8s.io）: kubectl のイメージ（registry.k8s.io/kubectl）など
resource "aws_ecr_pull_through_cache_rule" "k8s" {
  count = local.private_cluster ? 1 : 0

  ecr_repository_prefix = "k8s"
  upstream_registry_url = "registry.k8s.io"
}

# Docker Hub（任意）。認証情報は Secrets Manager（名前は ecr-pullthroughcache/ で始める）。
# 一度取り込んだイメージはキャッシュから配るので、Docker Hub の pull 回数の制限にも当たりにくい
resource "aws_ecr_pull_through_cache_rule" "docker_hub" {
  count = local.docker_hub_cache_enabled ? 1 : 0

  ecr_repository_prefix = "docker-hub"
  upstream_registry_url = "registry-1.docker.io"
  credential_arn        = var.docker_hub_credentials_secret_arn
}

# ノード（kubelet）が pull through cache を使うための権限。
# 初回の pull でリポジトリを作る（CreateRepository）、上流から取り込む（BatchImportUpstreamImage）
# https://docs.aws.amazon.com/AmazonECR/latest/userguide/pull-through-cache-iam.html
data "aws_iam_policy_document" "ecr_pull_through_cache" {
  statement {
    sid     = "PullThroughCache"
    actions = ["ecr:CreateRepository", "ecr:BatchImportUpstreamImage"]
    resources = [
      for prefix in local.pull_through_cache_prefixes :
      "arn:${data.aws_partition.current.partition}:ecr:${data.aws_region.current.region}:${data.aws_caller_identity.current.account_id}:repository/${prefix}/*"
    ]
  }
}

resource "aws_iam_policy" "ecr_pull_through_cache" {
  count = local.private_cluster ? 1 : 0

  name_prefix = "${var.cluster_name}-ecr-ptc-"
  description = "ECR pull through cache for ${var.cluster_name} nodes"
  policy      = data.aws_iam_policy_document.ecr_pull_through_cache.json

  tags = var.tags
}

locals {
  # ノードのロール（システムノード・Karpenter ノード）に足すポリシー
  node_private_cluster_policies = local.private_cluster ? {
    EcrPullThroughCache = aws_iam_policy.ecr_pull_through_cache[0].arn
  } : {}
}
