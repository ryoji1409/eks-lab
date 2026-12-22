# AWS に接続せずに plan を評価するテスト（モックプロバイダー）。
# 変数の組み合わせや for_each・参照の誤りを、認証情報なしで検出できる。
#   cd envs/eks-private && tofu init && tofu test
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
  cluster_admin_principal_arns = ["arn:aws:iam::123456789012:role/Admin"]
}

# 既定: プライベートのみ・HyperPod なし
run "plan" {
  command = plan

  assert {
    condition     = length(module.platform.interface_endpoints) == 11
    error_message = "EKS・Karpenter・LB Controller・SSM 用のインターフェイスエンドポイントが 11 個作られること"
  }
  assert {
    condition     = length(module.platform.routable_subnets) == 3
    error_message = "internal ELB 用のルーティング可能なサブネットが AZ ごとに作られること"
  }
  assert {
    condition     = output.hyperpod_subnet == null
    error_message = "enable_hyperpod = false では HyperPod 用のサブネットを作らないこと"
  }
}

# HyperPod あり: エンドポイントが 2 つ（logs / monitoring）増え、専用サブネットができる
run "plan_hyperpod" {
  command = plan
  variables {
    enable_hyperpod             = true
    interface_endpoint_az_count = 3
  }

  assert {
    condition     = length(module.platform.interface_endpoints) == 13
    error_message = "HyperPod 用に logs / monitoring のエンドポイントが追加されること"
  }
  assert {
    condition     = aws_subnet.hyperpod[0].availability_zone == "ap-northeast-1d"
    error_message = "HyperPod 用サブネットは hyperpod_subnet_az_index（既定 2）の AZ に作ること"
  }
}

# 最初の構築だけパブリックエンドポイントを開ける場合
run "plan_public_endpoint" {
  command = plan
  variables {
    endpoint_public_access       = true
    endpoint_public_access_cidrs = ["203.0.113.10/32"]
    dns_firewall_default_action  = "BLOCK"
  }
}

# Docker Hub の pull through cache
run "plan_docker_hub" {
  command = plan
  variables {
    docker_hub_credentials_secret_arn = "arn:aws:secretsmanager:ap-northeast-1:123456789012:secret:ecr-pullthroughcache/docker-hub-AbCdEf"
  }

  assert {
    condition     = output.docker_hub_cache_repository_prefix == "123456789012.dkr.ecr.ap-northeast-1.amazonaws.com/docker-hub"
    error_message = "Docker Hub 用のリポジトリの接頭辞が出力されること"
  }
}

# シークレット名が ecr-pullthroughcache/ で始まらなければエラー
run "docker_hub_secret_name" {
  command = plan
  variables {
    docker_hub_credentials_secret_arn = "arn:aws:secretsmanager:ap-northeast-1:123456789012:secret:docker-hub-AbCdEf"
  }
  expect_failures = [var.docker_hub_credentials_secret_arn]
}

# Argo CD + GitHub Actions 用のロール
run "plan_argocd" {
  command = plan
  variables {
    enable_argocd     = true
    github_repository = "example/gitops"
  }

  assert {
    condition     = output.argocd_gitops_oci_url == "oci://123456789012.dkr.ecr.ap-northeast-1.amazonaws.com/gitops/apps"
    error_message = "Application の repoURL が ECR の OCI リポジトリを指すこと"
  }

  assert {
    condition     = length(aws_iam_openid_connect_provider.github) == 1 && length(aws_iam_role.github_actions_gitops) == 1
    error_message = "GitHub の OIDC プロバイダと GitHub Actions 用のロールが作られること"
  }

  assert {
    condition     = jsondecode(aws_iam_role.github_actions_gitops[0].assume_role_policy).Statement[0].Condition.StringEquals["token.actions.githubusercontent.com:sub"] == "repo:example/gitops:ref:refs/heads/main"
    error_message = "指定したリポジトリの main ブランチだけが引き受けられること"
  }

  assert {
    condition     = output.pull_through_cache_repository_prefixes["quay.io"] == "123456789012.dkr.ecr.ap-northeast-1.amazonaws.com/quay"
    error_message = "Argo CD のイメージ用に Quay の pull through cache があること"
  }
}

