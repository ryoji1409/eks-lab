output "cluster_name" {
  description = "HyperPod クラスター名"
  value       = awscc_sagemaker_cluster.this.cluster_name
}

output "cluster_arn" {
  description = "HyperPod クラスターの ARN"
  value       = awscc_sagemaker_cluster.this.cluster_arn
}

output "lifecycle_bucket" {
  description = "ライフサイクルスクリプトの S3 バケット"
  value       = aws_s3_bucket.lifecycle.id
}

output "execution_role_name" {
  description = "HyperPod ノードの実行ロール名"
  value       = aws_iam_role.hyperpod_execution.name
}

output "instance_types" {
  description = "インスタンスグループのインスタンスタイプ（テスト用）"
  value       = [for g in awscc_sagemaker_cluster.this.instance_groups : g.instance_type]
}

output "node_recovery" {
  description = "ノードの自動復旧の設定（テスト用）"
  value       = awscc_sagemaker_cluster.this.node_recovery
}
