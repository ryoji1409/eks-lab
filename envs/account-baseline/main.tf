################################################################################
# アカウント全体のベースライン（EKS とは独立。アカウントに 1 つだけ作る）
#
# CloudTrail: 「誰が・いつ・どこから・何をしたか」（AWS API の呼び出し）を記録する。
#   - 全リージョンの管理イベント（リソースの作成・変更・削除、ログイン、ロールの引き受けなど）
#   - ログファイルの検証を有効にし、ログが改ざん・削除されていないかを後から確かめられるようにする
#   - データイベント（S3 のオブジェクトの読み書きなど）は量が多く有料なので記録しない
#
# CloudTrail のコンソールの「イベント履歴」でも 90 日分は無料で見られる。
# 証跡を作る意味は、90 日より長く残すことと、改ざんを検知できる形で自分の S3 に残すこと。
# 管理イベントの最初の 1 つの証跡は無料（S3 の保存料のみ）。
#
# 組織（AWS Organizations）で組織の証跡がすでにある場合は、この環境は不要（二重の証跡は有料）。
################################################################################
data "aws_caller_identity" "current" {}
data "aws_partition" "current" {}
data "aws_region" "current" {}

locals {
  account_id = data.aws_caller_identity.current.account_id
  partition  = data.aws_partition.current.partition
  # 証跡より先にバケットポリシーを作るため、ARN を組み立てておく（aws:SourceArn の条件に使う）
  trail_arn = "arn:${local.partition}:cloudtrail:${data.aws_region.current.region}:${local.account_id}:trail/${var.trail_name}"
}

resource "aws_s3_bucket" "cloudtrail" {
  bucket_prefix = "${var.trail_name}-${local.account_id}-"
  # 監査ログなので、destroy で中身ごと消さない（消すときは手で空にする）
  force_destroy = false
}

resource "aws_s3_bucket_public_access_block" "cloudtrail" {
  bucket = aws_s3_bucket.cloudtrail.id

  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_ownership_controls" "cloudtrail" {
  bucket = aws_s3_bucket.cloudtrail.id
  rule {
    object_ownership = "BucketOwnerEnforced" # ACL を無効にし、オブジェクトはすべてバケットの持ち主のもの
  }
}

# 誤って上書き・削除しても、古いバージョンから戻せるようにする
resource "aws_s3_bucket_versioning" "cloudtrail" {
  bucket = aws_s3_bucket.cloudtrail.id
  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_s3_bucket_lifecycle_configuration" "cloudtrail" {
  bucket = aws_s3_bucket.cloudtrail.id

  rule {
    id     = "expire"
    status = "Enabled"
    filter {}
    expiration {
      days = var.log_retention_days
    }
    noncurrent_version_expiration {
      noncurrent_days = 30
    }
  }

  depends_on = [aws_s3_bucket_versioning.cloudtrail]
}

# CloudTrail（cloudtrail.amazonaws.com）に、この証跡のログだけ書き込みを許可する
# https://docs.aws.amazon.com/awscloudtrail/latest/userguide/create-s3-bucket-policy-for-cloudtrail.html
data "aws_iam_policy_document" "cloudtrail" {
  statement {
    sid       = "AWSCloudTrailAclCheck"
    actions   = ["s3:GetBucketAcl"]
    resources = [aws_s3_bucket.cloudtrail.arn]
    principals {
      type        = "Service"
      identifiers = ["cloudtrail.amazonaws.com"]
    }
    condition {
      test     = "StringEquals"
      variable = "aws:SourceArn"
      values   = [local.trail_arn]
    }
  }

  statement {
    sid       = "AWSCloudTrailWrite"
    actions   = ["s3:PutObject"]
    resources = ["${aws_s3_bucket.cloudtrail.arn}/AWSLogs/${local.account_id}/*"]
    principals {
      type        = "Service"
      identifiers = ["cloudtrail.amazonaws.com"]
    }
    condition {
      test     = "StringEquals"
      variable = "s3:x-amz-acl"
      values   = ["bucket-owner-full-control"]
    }
    condition {
      test     = "StringEquals"
      variable = "aws:SourceArn"
      values   = [local.trail_arn]
    }
  }

  # HTTPS 以外でのアクセスを拒否
  statement {
    sid       = "DenyInsecureTransport"
    effect    = "Deny"
    actions   = ["s3:*"]
    resources = [aws_s3_bucket.cloudtrail.arn, "${aws_s3_bucket.cloudtrail.arn}/*"]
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

resource "aws_s3_bucket_policy" "cloudtrail" {
  bucket = aws_s3_bucket.cloudtrail.id
  policy = data.aws_iam_policy_document.cloudtrail.json

  depends_on = [aws_s3_bucket_public_access_block.cloudtrail]
}

resource "aws_cloudtrail" "this" {
  name           = var.trail_name
  s3_bucket_name = aws_s3_bucket.cloudtrail.id

  is_multi_region_trail         = true # 使っていないリージョンでの不審な操作も記録する
  include_global_service_events = true # IAM・STS・CloudFront などグローバルなサービス
  enable_log_file_validation    = true # ダイジェストファイルで改ざん・削除を検知できる

  # 管理イベントだけ（読み取りと書き込みの両方）。データイベントは記録しない
  event_selector {
    read_write_type           = "All"
    include_management_events = true
  }

  depends_on = [aws_s3_bucket_policy.cloudtrail]
}
