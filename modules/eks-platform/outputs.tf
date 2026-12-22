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

output "log_bucket" {
  description = "ログ用 S3 バケット（VPC フローログ・DNS クエリログ。どちらも無効なら null）"
  value       = try(aws_s3_bucket.logs[0].id, null)
}

output "private_route_table_ids" {
  description = "ノード用サブネットのルートテーブル（S3 ゲートウェイエンドポイントの経路を含む）"
  value       = module.vpc.private_route_table_ids
}

output "secondary_cidr_blocks" {
  description = "VPC に関連付けたセカンダリ CIDR。参照すると関連付けの完了を待てる（環境側でサブネットを追加するとき用）"
  value       = module.vpc.vpc_secondary_cidr_blocks
}

output "interface_endpoints" {
  description = "閉域構成のインターフェイスエンドポイント（サービス名 => エンドポイント ID）"
  value       = { for k, v in aws_vpc_endpoint.interface : k => v.id }
}

output "ecr_pull_through_cache_policy_arn" {
  description = "ECR pull through cache を使うための IAM ポリシー（閉域構成のみ。HyperPod の実行ロールなどに付ける）"
  value       = try(aws_iam_policy.ecr_pull_through_cache[0].arn, null)
}

output "ecr_public_cache_repository_prefix" {
  description = "ECR Public のイメージを pull through cache で取るときのリポジトリの接頭辞（例: <これ>/karpenter/controller）"
  value       = local.private_cluster ? local.ecr_public_cache_repo : null
}

output "pull_through_cache_repository_prefixes" {
  description = "閉域構成で使える pull through cache の接頭辞（上流のレジストリ → 自分の ECR のパス）。閉域構成でなければ空"
  value = local.private_cluster ? merge(
    {
      "public.ecr.aws"  = local.ecr_public_cache_repo
      "quay.io"         = local.quay_cache_repo
      "registry.k8s.io" = local.k8s_cache_repo
    },
    local.docker_hub_cache_enabled ? { "docker.io" = local.docker_hub_cache_repo } : {}
  ) : {}
}

output "docker_hub_cache_repository_prefix" {
  description = "Docker Hub のイメージを pull through cache で取るときのリポジトリの接頭辞（例: <これ>/library/nginx:latest）。無効なら null"
  value       = local.docker_hub_cache_enabled ? local.docker_hub_cache_repo : null
}

output "dns_firewall_rule_group_id" {
  description = "DNS Firewall のルールグループ ID（無効時は null）"
  value       = try(aws_route53_resolver_firewall_rule_group.this[0].id, null)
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
