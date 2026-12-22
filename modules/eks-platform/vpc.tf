data "aws_availability_zones" "available" {
  filter {
    name   = "opt-in-status"
    values = ["opt-in-not-required"]
  }
}

locals {
  azs = slice(data.aws_availability_zones.available.names, 0, 3)

  # 閉域構成（private_cluster.tf）ではインターネットへの経路を作らない
  private_cluster = var.enable_private_cluster
  use_nat_gateway = !local.private_cluster && var.nat_type != "fck-nat"
  use_fck_nat     = !local.private_cluster && var.nat_type == "fck-nat"
  nat_per_az      = !local.private_cluster && var.nat_type == "nat-gateway-per-az"

  # 小さい VPC モード（small_vpc.tf）かどうか
  small_vpc = var.nonroutable_cidr != null

  # サブネットの切り方
  #   通常       : vpc_cidr（/16）にノード /20・パブリック /24・Intra /28 を切る
  #   小さい VPC : vpc_cidr（/24）には Intra /28 とルーティング可能サブネット /26（small_vpc.tf）だけ。
  #                ノード /18・パブリック /24 は nonroutable_cidr（/16）から切る
  private_subnet_cidrs = local.small_vpc ? [
    for i, _ in local.azs : cidrsubnet(var.nonroutable_cidr, 2, i) # 100.64.0.0/18 ~ ノード・Pod 用
    ] : [
    for i, _ in local.azs : cidrsubnet(var.vpc_cidr, 4, i) # /20 ノード・Pod 用
  ]
  public_subnet_cidrs = local.private_cluster ? [] : local.small_vpc ? [
    for i, _ in local.azs : cidrsubnet(var.nonroutable_cidr, 8, i + 192) # 100.64.192.0/24 ~
    ] : [
    for i, _ in local.azs : cidrsubnet(var.vpc_cidr, 8, i + 48) # /24 ロードバランサー・NAT 用
  ]
  # /28 クラスターサブネット（コントロールプレーンの X-ENI 専用）。BPG 推奨
  intra_subnet_cidrs = local.small_vpc ? [
    for i, _ in local.azs : cidrsubnet(var.vpc_cidr, 4, i + 12) # 10.0.0.192/28 ~
    ] : [
    for i, _ in local.azs : cidrsubnet(var.vpc_cidr, 12, 832 + i) # 10.0.52.0/28 ~
  ]

  # セカンダリ CIDR: カスタムネットワーキングの Pod 用、または小さい VPC モードのノード・Pod 用
  secondary_cidr_blocks = concat(
    var.enable_custom_networking ? [var.pod_cidr] : [],
    local.small_vpc ? [var.nonroutable_cidr] : [],
  )
}

module "vpc" {
  source  = "terraform-aws-modules/vpc/aws"
  version = "~> 6.0"

  name = var.cluster_name
  cidr = var.vpc_cidr

  azs             = local.azs
  private_subnets = local.private_subnet_cidrs
  public_subnets  = local.public_subnet_cidrs
  intra_subnets   = local.intra_subnet_cidrs

  # Pod 用（custom_networking.tf）またはノード・Pod 用（小さい VPC モード）のセカンダリ CIDR
  secondary_cidr_blocks = local.secondary_cidr_blocks

  # NAT Gateway を使う場合のみ作成。fck-nat の場合はプライベート用ルートテーブルを 1 つにまとめ、
  # そこへ fck-nat 向けのデフォルトルートを追加する（nat.tf）。
  # 閉域構成ではパブリックサブネット・IGW・NAT を作らない（ルートテーブルは 1 つ）
  enable_nat_gateway     = local.use_nat_gateway
  single_nat_gateway     = !local.nat_per_az
  one_nat_gateway_per_az = local.nat_per_az
  create_igw             = !local.private_cluster

  enable_dns_hostnames = true
  enable_dns_support   = true

  public_subnet_tags = {
    "kubernetes.io/role/elb" = 1
  }
  # 小さい VPC モードでは、オンプレミス向け ELB はルーティング可能なサブネット（small_vpc.tf）に置く
  private_subnet_tags = merge(
    { "karpenter.sh/discovery" = var.cluster_name }, # Karpenter のサブネット自動検出
    local.small_vpc ? {} : { "kubernetes.io/role/internal-elb" = 1 },
  )

  tags = var.tags
}
