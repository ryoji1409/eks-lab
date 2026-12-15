################################################################################
# 小さい VPC モード（nonroutable_cidr を指定したときだけ作られる）
#
# オンプレミスから到達できる /24（vpc_cidr）には、オンプレミスとやり取りするものだけを置く:
#   - Intra subnet /28 × 3     : コントロールプレーンの X-ENI（vpc.tf）
#   - Routable subnet /26 × 3  : オンプレミス向け ELB（internal）・プライベート NAT Gateway（ここ）
# ノード・Pod は nonroutable_cidr（100.64.0.0/16）の大きなサブネットに置く（vpc.tf）。
# Pod はノードと同じサブネットから IP を取るので、カスタムネットワーキングは不要。
#
# オンプレミス宛ての通信:  ノード / Pod（100.64.x.x）→ プライベート NAT Gateway（10.0.0.x に変換）→ Transit Gateway → オンプレミス
# インターネット:  ノード / Pod → NAT（fck-nat / NAT Gateway、100.64 のパブリックサブネット）→ IGW
################################################################################
locals {
  routable_subnet_azs = local.small_vpc ? { for i, az in local.azs : az => i } : {}

  # ノード用ルートテーブルの数（fck-nat / nat-gateway-single は 1、nat-gateway-per-az は AZ 数）
  private_route_table_count = var.nat_type == "nat-gateway-per-az" ? length(local.azs) : 1

  # 「ノード用ルートテーブル × オンプレミス CIDR」の組み合わせ（for_each のキーは plan 時に決まる値で作る）
  onprem_routes = local.small_vpc && var.enable_private_nat_gateway ? {
    for pair in setproduct(range(local.private_route_table_count), var.onprem_cidrs) :
    "${pair[0]}-${pair[1]}" => { rt_index = pair[0], cidr = pair[1] }
  } : {}
}

# 小さい VPC モードとカスタムネットワーキングは、どちらもセカンダリ CIDR を使うため同時には使わない
resource "terraform_data" "network_mode_check" {
  lifecycle {
    precondition {
      condition     = !(local.small_vpc && var.enable_custom_networking)
      error_message = "nonroutable_cidr（小さい VPC モード）と enable_custom_networking は同時に指定できません。小さい VPC モードではノード自体が nonroutable_cidr にあるため、カスタムネットワーキングは不要です。"
    }
  }
}

resource "aws_subnet" "routable" {
  for_each = local.routable_subnet_azs

  vpc_id            = module.vpc.vpc_id
  availability_zone = each.key
  cidr_block        = cidrsubnet(var.vpc_cidr, 2, each.value) # 10.0.0.0/26 ~（ALB は /27 以上が必要）

  tags = merge(var.tags, {
    Name                              = "${var.cluster_name}-routable-${each.key}"
    "kubernetes.io/role/internal-elb" = 1 # オンプレミス向け ELB はここに作られる
  })
}

# ルーティング可能なサブネットのルートテーブル。インターネットへの経路は持たない
resource "aws_route_table" "routable" {
  count = local.small_vpc ? 1 : 0

  vpc_id = module.vpc.vpc_id
  tags   = merge(var.tags, { Name = "${var.cluster_name}-routable" })
}

resource "aws_route_table_association" "routable" {
  for_each = aws_subnet.routable

  subnet_id      = each.value.id
  route_table_id = aws_route_table.routable[0].id
}

# オンプレミス宛て: ルーティング可能なサブネット → Transit Gateway
resource "aws_route" "routable_to_onprem" {
  for_each = local.small_vpc && var.transit_gateway_id != null ? toset(var.onprem_cidrs) : toset([])

  route_table_id         = aws_route_table.routable[0].id
  destination_cidr_block = each.value
  transit_gateway_id     = var.transit_gateway_id
}

################################################################################
# プライベート NAT Gateway（任意）
# ノード・Pod の 100.64.x.x を、オンプレミスから見える 10.0.0.x に変換する。
# 検証用に 1 台（AZ a）。本番では AZ ごとに置く。
################################################################################
resource "aws_nat_gateway" "private" {
  count = local.small_vpc && var.enable_private_nat_gateway ? 1 : 0

  connectivity_type = "private"
  subnet_id         = aws_subnet.routable[local.azs[0]].id

  tags = merge(var.tags, { Name = "${var.cluster_name}-private-nat" })
}

# オンプレミス宛て: ノード用ルートテーブル → プライベート NAT Gateway
resource "aws_route" "nodes_to_onprem" {
  for_each = local.onprem_routes

  route_table_id         = module.vpc.private_route_table_ids[each.value.rt_index]
  destination_cidr_block = each.value.cidr
  nat_gateway_id         = aws_nat_gateway.private[0].id
}
