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
  value = awscc_sagemaker_cluster.this.cluster_name
}

output "hyperpod_cluster_arn" {
  value = awscc_sagemaker_cluster.this.cluster_arn
}

output "hyperpod_lifecycle_bucket" {
  value = aws_s3_bucket.lifecycle.id
}

output "flow_log_bucket" {
  description = "VPC フローログの保存先 S3 バケット"
  value       = module.platform.flow_log_bucket
}

output "karpenter_node_iam_role_name" {
  description = "Karpenter が起動するノードの IAM ロール名"
  value       = module.platform.karpenter_node_iam_role_name
}
