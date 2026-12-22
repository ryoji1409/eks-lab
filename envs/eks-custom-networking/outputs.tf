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

output "pod_subnets" {
  description = "Pod 用サブネット（AZ 名 => サブネット ID）。同名の ENIConfig が作られる"
  value       = module.platform.pod_subnets
}

output "log_bucket" {
  description = "ログ用 S3 バケット（VPC フローログ・DNS クエリログ）"
  value       = module.platform.log_bucket
}

output "karpenter_node_iam_role_name" {
  description = "Karpenter が起動するノードの IAM ロール名"
  value       = module.platform.karpenter_node_iam_role_name
}
