# AWS に接続せずに plan を評価するテスト（モックプロバイダー）。
# 変数の組み合わせや for_each・参照の誤りを、認証情報なしで検出できる。
#   cd envs/eks-hyperpod && tofu init && tofu test
#
# モックの値は「形式チェック（ARN・ID・バージョン）を通すための最小限」のみ。
mock_provider "aws" {
  mock_data "aws_availability_zones" {
    defaults = { names = ["ap-northeast-1a", "ap-northeast-1c", "ap-northeast-1d"] }
  }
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
  mock_data "aws_eks_addon_version" {
    defaults = { version = "v1.12.0-eksbuild.1" }
  }
  mock_data "aws_iam_session_context" {
    defaults = { issuer_arn = "arn:aws:iam::123456789012:role/Admin" }
  }
  mock_resource "aws_iam_policy" {
    defaults = { arn = "arn:aws:iam::123456789012:policy/mock" }
  }
  mock_resource "aws_iam_role" {
    defaults = { arn = "arn:aws:iam::123456789012:role/mock" }
  }
  mock_resource "aws_eks_cluster" {
    defaults = {
      arn                   = "arn:aws:eks:ap-northeast-1:123456789012:cluster/mock"
      endpoint              = "https://mock.gr7.ap-northeast-1.eks.amazonaws.com"
      identity              = [{ oidc = [{ issuer = "https://oidc.eks.ap-northeast-1.amazonaws.com/id/MOCK" }] }]
      certificate_authority = [{ data = "bW9jaw==" }]
    }
  }
  mock_resource "aws_kms_key" {
    defaults = { arn = "arn:aws:kms:ap-northeast-1:123456789012:key/mock" }
  }
  mock_resource "aws_sqs_queue" {
    defaults = { arn = "arn:aws:sqs:ap-northeast-1:123456789012:mock" }
  }
  mock_resource "aws_cloudwatch_log_group" {
    defaults = { arn = "arn:aws:logs:ap-northeast-1:123456789012:log-group:mock" }
  }
  mock_resource "aws_iam_instance_profile" {
    defaults = { arn = "arn:aws:iam::123456789012:instance-profile/mock" }
  }
  mock_resource "aws_launch_template" {
    defaults = { id = "lt-0123456789abcdef0", arn = "arn:aws:ec2:ap-northeast-1:123456789012:launch-template/lt-0123456789abcdef0" }
  }
  mock_resource "aws_security_group" {
    defaults = { id = "sg-0123456789abcdef0", arn = "arn:aws:ec2:ap-northeast-1:123456789012:security-group/sg-0123456789abcdef0" }
  }
  mock_resource "aws_s3_bucket" {
    defaults = { arn = "arn:aws:s3:::mock-bucket" }
  }
}
mock_provider "helm" {}

mock_provider "kubectl" {}
mock_provider "awscc" {}
mock_provider "time" {}
mock_provider "tls" {}
mock_provider "cloudinit" {}

variables {
  cluster_name                 = "mock"
  endpoint_public_access_cidrs = ["203.0.113.10/32"]
  cluster_admin_principal_arns = ["arn:aws:iam::123456789012:role/Admin"]
}

run "plan" {
  command = plan

  assert {
    condition     = awscc_sagemaker_cluster.this.instance_groups[0].instance_type == "ml.g5.xlarge"
    error_message = "既定のインスタンスグループが ml.g5.xlarge であること"
  }

  assert {
    condition     = awscc_sagemaker_cluster.this.node_recovery == "Automatic"
    error_message = "ノードの自動復旧が有効であること"
  }
}

run "plan_nat_gateway_per_az" {
  command = plan
  variables {
    nat_type = "nat-gateway-per-az"
  }
}
