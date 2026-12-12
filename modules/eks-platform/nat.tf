################################################################################
# fck-nat（OSS の NAT インスタンス）
# https://fck-nat.dev / https://github.com/RaJiska/terraform-aws-fck-nat
#
# NAT Gateway（約 $45/月 + $0.062/GB）に対し、t4g.nano なら数ドル/月。
# ha_mode = true で ASG（台数 1）に入れ、障害時は自動で作り直される（数分の断はあり）。
################################################################################
module "fck_nat" {
  count = var.nat_type == "fck-nat" ? 1 : 0

  source  = "RaJiska/fck-nat/aws"
  version = "~> 1.6"

  name          = "${var.cluster_name}-fck-nat"
  vpc_id        = module.vpc.vpc_id
  subnet_id     = module.vpc.public_subnets[0]
  instance_type = var.fck_nat_instance_type
  ha_mode       = true

  update_route_tables = true
  route_tables_ids = {
    private = module.vpc.private_route_table_ids[0]
  }

  tags = var.tags
}
