################################################################################
# ネットワークのセキュリティ
#
# - VPC フローログ（S3 に保存）       : VPC 内の通信を記録し、後から追えるようにする
# - DNS Firewall・DNS クエリログ      : dns_firewall.tf（クエリログはここのバケットに保存）
# - S3 ゲートウェイエンドポイント     : S3 宛ての通信を NAT・インターネットを通さず AWS 内で済ませる
# - NetworkPolicy（VPC CNI）          : eks.tf の vpc-cni アドオン設定で有効化
################################################################################
data "aws_region" "current" {}
data "aws_caller_identity" "current" {}
data "aws_partition" "current" {}

################################################################################
# ログ用 S3 バケット（VPC フローログ・DNS クエリログ）
# CloudWatch Logs より S3 のほうが安い。中身は Athena などで後から検索できる
################################################################################
locals {
  create_log_bucket = var.enable_flow_logs || var.enable_dns_query_logs
}

moved {
  from = aws_s3_bucket.flow_logs
  to   = aws_s3_bucket.logs
}
moved {
  from = aws_s3_bucket_public_access_block.flow_logs
  to   = aws_s3_bucket_public_access_block.logs
}
moved {
  from = aws_s3_bucket_lifecycle_configuration.flow_logs
  to   = aws_s3_bucket_lifecycle_configuration.logs
}
moved {
  from = aws_s3_bucket_policy.flow_logs
  to   = aws_s3_bucket_policy.logs
}

resource "aws_s3_bucket" "logs" {
  count = local.create_log_bucket ? 1 : 0

  # 既存のバケット名（bucket_prefix）を変えると作り直しになるため、名前は flow-logs のまま
  bucket_prefix = "${var.cluster_name}-flow-logs-"
  force_destroy = true # 検証用: destroy 時に中身ごと消す

  tags = var.tags
}

resource "aws_s3_bucket_public_access_block" "logs" {
  count = local.create_log_bucket ? 1 : 0

  bucket = aws_s3_bucket.logs[0].id

  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_lifecycle_configuration" "logs" {
  count = local.create_log_bucket ? 1 : 0

  bucket = aws_s3_bucket.logs[0].id

  rule {
    id     = "expire"
    status = "Enabled"
    filter {}
    expiration {
      days = var.log_retention_days
    }
  }
}

# ログ配信サービス（delivery.logs.amazonaws.com）に、このアカウントのログ（フローログ・DNS クエリログ）だけ書き込みを許可する
# https://docs.aws.amazon.com/vpc/latest/userguide/flow-logs-s3-permissions.html
# https://docs.aws.amazon.com/Route53/latest/DeveloperGuide/resolver-query-logs-choosing-target-resource.html
data "aws_iam_policy_document" "logs" {
  count = local.create_log_bucket ? 1 : 0

  statement {
    sid       = "AWSLogDeliveryWrite"
    actions   = ["s3:PutObject"]
    resources = ["${aws_s3_bucket.logs[0].arn}/AWSLogs/${data.aws_caller_identity.current.account_id}/*"]
    principals {
      type        = "Service"
      identifiers = ["delivery.logs.amazonaws.com"]
    }
    condition {
      test     = "StringEquals"
      variable = "s3:x-amz-acl"
      values   = ["bucket-owner-full-control"]
    }
    condition {
      test     = "StringEquals"
      variable = "aws:SourceAccount"
      values   = [data.aws_caller_identity.current.account_id]
    }
    condition {
      test     = "ArnLike"
      variable = "aws:SourceArn"
      values   = ["arn:${data.aws_partition.current.partition}:logs:${data.aws_region.current.region}:${data.aws_caller_identity.current.account_id}:*"]
    }
  }

  statement {
    sid       = "AWSLogDeliveryAclCheck"
    actions   = ["s3:GetBucketAcl", "s3:ListBucket"]
    resources = [aws_s3_bucket.logs[0].arn]
    principals {
      type        = "Service"
      identifiers = ["delivery.logs.amazonaws.com"]
    }
    condition {
      test     = "StringEquals"
      variable = "aws:SourceAccount"
      values   = [data.aws_caller_identity.current.account_id]
    }
  }

  # HTTPS 以外でのアクセスを拒否
  statement {
    sid       = "DenyInsecureTransport"
    effect    = "Deny"
    actions   = ["s3:*"]
    resources = [aws_s3_bucket.logs[0].arn, "${aws_s3_bucket.logs[0].arn}/*"]
    principals {
      type        = "*"
      identifiers = ["*"]
    }
    condition {
      test     = "Bool"
      variable = "aws:SecureTransport"
      values   = ["false"]
    }
  }
}

resource "aws_s3_bucket_policy" "logs" {
  count = local.create_log_bucket ? 1 : 0

  bucket = aws_s3_bucket.logs[0].id
  policy = data.aws_iam_policy_document.logs[0].json

  # パブリックアクセスブロックと同時に変更すると競合することがあるため順番に
  depends_on = [aws_s3_bucket_public_access_block.logs]
}

resource "aws_flow_log" "vpc" {
  count = var.enable_flow_logs ? 1 : 0

  vpc_id               = module.vpc.vpc_id
  traffic_type         = "ALL" # 許可された通信・拒否された通信の両方
  log_destination_type = "s3"
  log_destination      = aws_s3_bucket.logs[0].arn

  tags = merge(var.tags, { Name = "${var.cluster_name}-vpc" })

  depends_on = [aws_s3_bucket_policy.logs]
}

################################################################################
# S3 ゲートウェイエンドポイント（無料）
# プライベートサブネットのルートテーブルに「S3 宛てはエンドポイントへ」の経路が追加される。
# ECR のイメージ本体（レイヤー）は S3 から取得されるため、NAT の通信量と負荷も減る。
# カスタムネットワーキングの Pod サブネットも同じルートテーブルを使うので対象になる。
################################################################################
resource "aws_vpc_endpoint" "s3" {
  count = var.enable_s3_gateway_endpoint ? 1 : 0

  vpc_id            = module.vpc.vpc_id
  service_name      = "com.amazonaws.${data.aws_region.current.region}.s3"
  vpc_endpoint_type = "Gateway"
  route_table_ids   = module.vpc.private_route_table_ids

  tags = merge(var.tags, { Name = "${var.cluster_name}-s3" })
}
