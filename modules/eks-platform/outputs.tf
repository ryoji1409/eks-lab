output "cluster_name" {
  value = module.eks.cluster_name
}

output "cluster_endpoint" {
  value = module.eks.cluster_endpoint
}

output "cluster_certificate_authority_data" {
  value = module.eks.cluster_certificate_authority_data
}

output "cluster_arn" {
  value = module.eks.cluster_arn
}

output "cluster_primary_security_group_id" {
  description = "EKS が作成するクラスターセキュリティグループ（コントロールプレーンの X-ENI にも付く）"
  value       = module.eks.cluster_primary_security_group_id
}

output "node_security_group_id" {
  value = module.eks.node_security_group_id
}

output "cluster_version" {
  value = module.eks.cluster_version
}

output "vpc_id" {
  value = module.vpc.vpc_id
}

output "private_subnets" {
  value = module.vpc.private_subnets
}

output "azs" {
  value = local.azs
}

output "pod_subnets" {
  description = "カスタムネットワーキング用の Pod サブネット（AZ 名 => サブネット ID）"
  value       = { for az, s in aws_subnet.pods : az => s.id }
}

output "karpenter_node_iam_role_name" {
  description = "Karpenter が起動するノードの IAM ロール名（追加の EC2NodeClass で使う）"
  value       = module.karpenter.node_iam_role_name
}

output "karpenter_ready" {
  description = "Karpenter のインストール完了を示す値。追加の NodePool はこれに依存させる"
  value       = helm_release.karpenter.id
}

output "flow_log_bucket" {
  description = "VPC フローログの保存先 S3 バケット（無効時は null）"
  value       = var.enable_flow_logs ? aws_s3_bucket.flow_logs[0].id : null
}

output "routable_subnets" {
  description = "小さい VPC モードのルーティング可能なサブネット（AZ 名 => サブネット ID）。オンプレミス向け ELB 用"
  value       = { for az, s in aws_subnet.routable : az => s.id }
}

output "private_nat_gateway_id" {
  description = "プライベート NAT Gateway の ID（作っていなければ null）"
  value       = try(aws_nat_gateway.private[0].id, null)
}

output "aws_load_balancer_controller_ready" {
  description = "AWS Load Balancer Controller のインストール完了を示す値（無効時は null）"
  value       = try(helm_release.lbc[0].id, null)
}
