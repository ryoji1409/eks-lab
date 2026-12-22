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

output "log_bucket" {
  description = "ログ用 S3 バケット（VPC フローログ・DNS クエリログ）"
  value       = module.platform.log_bucket
}

output "node_subnets" {
  description = "ノード・Pod 用サブネット（nonroutable_cidr）"
  value       = module.platform.private_subnets
}

output "routable_subnets" {
  description = "オンプレミスからルーティングできるサブネット（AZ 名 => サブネット ID）。オンプレミス向け ELB 用"
  value       = module.platform.routable_subnets
}

output "private_nat_gateway_id" {
  description = "プライベート NAT Gateway の ID"
  value       = module.platform.private_nat_gateway_id
}

output "karpenter_node_iam_role_name" {
  description = "Karpenter が起動するノードの IAM ロール名"
  value       = module.platform.karpenter_node_iam_role_name
}
