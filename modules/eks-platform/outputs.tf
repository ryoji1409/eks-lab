output "cluster_name" {
  value = module.eks.cluster_name
}

output "cluster_endpoint" {
  value = module.eks.cluster_endpoint
}

output "cluster_certificate_authority_data" {
  value = module.eks.cluster_certificate_authority_data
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

output "karpenter_node_iam_role_name" {
  description = "Karpenter が起動するノードの IAM ロール名（追加の EC2NodeClass で使う）"
  value       = module.karpenter.node_iam_role_name
}

output "karpenter_ready" {
  description = "Karpenter のインストール完了を示す値。追加の NodePool はこれに依存させる"
  value       = helm_release.karpenter.id
}
