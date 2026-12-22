output "cluster_name" {
  value = module.platform.cluster_name
}

output "cluster_endpoint" {
  value = module.platform.cluster_endpoint
}

output "cluster_version" {
  value = module.platform.cluster_version
}

output "vpc_id" {
  value = module.platform.vpc_id
}

output "configure_kubectl" {
  description = "kubeconfig を更新するコマンド（API がプライベートのみなら、別途 SSM ポートフォワードが必要）"
  value       = "aws eks update-kubeconfig --region ${var.region} --name ${module.platform.cluster_name}"
}

output "api_port_forward_command" {
  description = "手元の 127.0.0.1:8443 を API エンドポイントにつなぐコマンド。<instance-id> はシステムノードの ID"
  value       = "aws ssm start-session --region ${var.region} --target <instance-id> --document-name AWS-StartPortForwardingSessionToRemoteHost --parameters host=${trimprefix(module.platform.cluster_endpoint, "https://")},portNumber=443,localPortNumber=8443"
}

output "log_bucket" {
  description = "ログ用 S3 バケット（VPC フローログ・DNS クエリログ）"
  value       = module.platform.log_bucket
}

output "node_subnets" {
  description = "ノード・Pod 用サブネット（nonroutable_cidr）"
  value       = module.platform.private_subnets
}

output "routable_subnets" {
  description = "ルーティング可能なサブネット（AZ 名 => サブネット ID）。internal ELB 用"
  value       = module.platform.routable_subnets
}

output "interface_endpoints" {
  description = "インターフェイスエンドポイント（サービス名 => エンドポイント ID）"
  value       = module.platform.interface_endpoints
}

output "ecr_public_cache_repository_prefix" {
  description = "ECR Public のイメージを pull through cache で取るときのリポジトリの接頭辞"
  value       = module.platform.ecr_public_cache_repository_prefix
}

output "docker_hub_cache_repository_prefix" {
  description = "Docker Hub のイメージを pull through cache で取るときのリポジトリの接頭辞（例: <これ>/library/nginx:latest）"
  value       = module.platform.docker_hub_cache_repository_prefix
}

output "karpenter_node_iam_role_name" {
  description = "Karpenter が起動するノードの IAM ロール名"
  value       = module.platform.karpenter_node_iam_role_name
}

output "hyperpod_cluster_name" {
  value = try(module.hyperpod[0].cluster_name, null)
}

output "hyperpod_subnet" {
  description = "HyperPod 専用サブネット"
  value       = try(aws_subnet.hyperpod[0].id, null)
}

output "argocd_gitops_oci_url" {
  description = "Argo CD の Application の repoURL に書く値（oci://...）"
  value       = local.gitops_oci_url
}

output "argocd_gitops_repository_url" {
  description = "GitHub Actions が oras push する先（oci:// なし）"
  value       = local.argocd_enabled ? local.gitops_repository_url : null
}

output "github_actions_role_arn" {
  description = "GitHub Actions のワークフローで引き受けるロールの ARN（aws-actions/configure-aws-credentials の role-to-assume）"
  value       = try(aws_iam_role.github_actions_gitops[0].arn, null)
}

output "pull_through_cache_repository_prefixes" {
  description = "pull through cache の接頭辞（上流のレジストリ → 自分の ECR のパス）"
  value       = module.platform.pull_through_cache_repository_prefixes
}

