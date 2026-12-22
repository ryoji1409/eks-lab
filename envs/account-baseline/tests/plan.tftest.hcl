# AWS に接続せずに plan を評価するテスト（モックプロバイダー）。
#   cd envs/account-baseline && tofu init && tofu test
mock_provider "aws" {
  mock_data "aws_iam_policy_document" {
    defaults = { json = "{\"Version\":\"2012-10-17\",\"Statement\":[]}" }
  }
  mock_data "aws_partition" {
    defaults = { partition = "aws", dns_suffix = "amazonaws.com" }
  }
  mock_data "aws_caller_identity" {
    defaults = { account_id = "123456789012", arn = "arn:aws:iam::123456789012:role/Admin" }
  }
  mock_data "aws_region" {
    defaults = { region = "ap-northeast-1", name = "ap-northeast-1" }
  }
}

run "plan" {
  command = plan

  assert {
    condition     = aws_cloudtrail.this.is_multi_region_trail && aws_cloudtrail.this.enable_log_file_validation
    error_message = "全リージョン・ログファイルの検証が有効であること"
  }

  assert {
    condition     = local.trail_arn == "arn:aws:cloudtrail:ap-northeast-1:123456789012:trail/account-trail"
    error_message = "バケットポリシーの条件に使う証跡の ARN が正しいこと"
  }

  assert {
    condition     = one(aws_s3_bucket_lifecycle_configuration.cloudtrail.rule).expiration[0].days == 365
    error_message = "既定の保存期間は 365 日"
  }
}
