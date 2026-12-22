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
  description = "kubeconfig を更新するコマンド"
  value       = "aws eks update-kubeconfig --region ${var.region} --name ${module.platform.cluster_name}"
}

output "hyperpod_cluster_name" {
  value = module.hyperpod.cluster_name
}

output "hyperpod_cluster_arn" {
  value = module.hyperpod.cluster_arn
}

output "hyperpod_lifecycle_bucket" {
  value = module.hyperpod.lifecycle_bucket
}

output "log_bucket" {
  description = "ログ用 S3 バケット（VPC フローログ・DNS クエリログ）"
  value       = module.platform.log_bucket
}

output "karpenter_node_iam_role_name" {
  description = "Karpenter が起動するノードの IAM ロール名"
  value       = module.platform.karpenter_node_iam_role_name
}
