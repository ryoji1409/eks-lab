data "aws_availability_zones" "available" {
  filter {
    name   = "opt-in-status"
    values = ["opt-in-not-required"]
  }
}

locals {
  azs = slice(data.aws_availability_zones.available.names, 0, 3)

  use_nat_gateway = var.nat_type != "fck-nat"
}

module "vpc" {
  source  = "terraform-aws-modules/vpc/aws"
  version = "~> 6.0"

  name = var.cluster_name
  cidr = var.vpc_cidr

  azs             = local.azs
  private_subnets = [for i, _ in local.azs : cidrsubnet(var.vpc_cidr, 4, i)]      # /20 ノード・Pod 用
  public_subnets  = [for i, _ in local.azs : cidrsubnet(var.vpc_cidr, 8, i + 48)] # /24 ロードバランサー・NAT 用
  # /28 クラスターサブネット（コントロールプレーンの X-ENI 専用）。BPG 推奨
  intra_subnets = [for i, _ in local.azs : cidrsubnet(var.vpc_cidr, 12, 832 + i)] # 10.0.52.0/28 ~

  # カスタムネットワーキング時は Pod 用のセカンダリ CIDR を追加（サブネットは custom_networking.tf）
  secondary_cidr_blocks = var.enable_custom_networking ? [var.pod_cidr] : []

  # NAT Gateway を使う場合のみ作成。fck-nat の場合はプライベート用ルートテーブルを 1 つにまとめ、
  # そこへ fck-nat 向けのデフォルトルートを追加する（nat.tf）
  enable_nat_gateway     = local.use_nat_gateway
  single_nat_gateway     = var.nat_type != "nat-gateway-per-az"
  one_nat_gateway_per_az = var.nat_type == "nat-gateway-per-az"

  enable_dns_hostnames = true
  enable_dns_support   = true

  public_subnet_tags = {
    "kubernetes.io/role/elb" = 1
  }
  private_subnet_tags = {
    "kubernetes.io/role/internal-elb" = 1
    "karpenter.sh/discovery"          = var.cluster_name # Karpenter のサブネット自動検出
  }

  tags = var.tags
}
