################################################################################
# Route 53 Resolver DNS Firewall と DNS クエリログ
# https://docs.aws.amazon.com/Route53/latest/DeveloperGuide/resolver-dns-firewall.html
#
# VPC の DNS（Route 53 Resolver）は、インターネットへの経路が無い VPC でも外部のドメインを名前解決する。
# そのため「問い合わせるドメイン名にデータを埋め込む」DNS トンネリングで、閉域の VPC からも持ち出しができてしまう。
# DNS Firewall は Resolver に届く問い合わせ（CoreDNS が転送するものを含む）をドメイン単位で許可・拒否する。
#
# ルール（数字が小さいものから評価し、最初に一致したもので決まる）:
#   100  DNS トンネリングの疑い → BLOCK（DNS Firewall Advanced）
#   110  DGA（マルウェアが自動生成するドメイン）の疑い → BLOCK（DNS Firewall Advanced）
#   200  許可リスト（AWS のサービス・ノードのホスト名）→ ALLOW        ※ dns_firewall_default_action を指定したときだけ
#   300  それ以外すべて → ALERT（記録だけ）または BLOCK              ※ 同上
#
# DNS Firewall が見るのは名前解決だけ。IP アドレスを直接指定した通信や DNS over HTTPS は止められないので、
# 経路の制御（閉域構成・NetworkPolicy の Egress）と組み合わせて使う。
################################################################################
locals {
  dns_firewall_allowlist = var.enable_dns_firewall && var.dns_firewall_default_action != null
}

resource "aws_route53_resolver_firewall_rule_group" "this" {
  count = var.enable_dns_firewall ? 1 : 0

  name = "${var.cluster_name}-dns-firewall"
  tags = var.tags
}

# DNS Firewall Advanced: ドメインのリストではなく、問い合わせの形から脅威を検知する
resource "aws_route53_resolver_firewall_rule" "threat" {
  for_each = var.enable_dns_firewall ? {
    "dns-tunneling" = { type = "DNS_TUNNELING", priority = 100 }
    "dga"           = { type = "DGA", priority = 110 }
  } : {}

  name                   = each.key
  firewall_rule_group_id = aws_route53_resolver_firewall_rule_group.this[0].id
  priority               = each.value.priority
  dns_threat_protection  = each.value.type
  confidence_threshold   = var.dns_firewall_confidence_threshold
  action                 = "BLOCK"
  block_response         = "NODATA"
}

# 許可リスト
resource "aws_route53_resolver_firewall_domain_list" "allowed" {
  count = local.dns_firewall_allowlist ? 1 : 0

  name    = "${var.cluster_name}-allowed"
  domains = var.dns_firewall_allowed_domains
  tags    = var.tags
}

resource "aws_route53_resolver_firewall_rule" "allowed" {
  count = local.dns_firewall_allowlist ? 1 : 0

  name                    = "allowed"
  firewall_rule_group_id  = aws_route53_resolver_firewall_rule_group.this[0].id
  firewall_domain_list_id = aws_route53_resolver_firewall_domain_list.allowed[0].id
  priority                = 200
  action                  = "ALLOW"
}

# 許可リストに無いドメインすべて（"*"）
resource "aws_route53_resolver_firewall_domain_list" "all" {
  count = local.dns_firewall_allowlist ? 1 : 0

  name    = "${var.cluster_name}-all"
  domains = ["*"]
  tags    = var.tags
}

resource "aws_route53_resolver_firewall_rule" "default" {
  count = local.dns_firewall_allowlist ? 1 : 0

  name                    = "default-${lower(var.dns_firewall_default_action)}"
  firewall_rule_group_id  = aws_route53_resolver_firewall_rule_group.this[0].id
  firewall_domain_list_id = aws_route53_resolver_firewall_domain_list.all[0].id
  priority                = 300
  action                  = var.dns_firewall_default_action
  block_response          = var.dns_firewall_default_action == "BLOCK" ? "NODATA" : null
}

resource "aws_route53_resolver_firewall_rule_group_association" "this" {
  count = var.enable_dns_firewall ? 1 : 0

  name                   = "${var.cluster_name}-vpc"
  firewall_rule_group_id = aws_route53_resolver_firewall_rule_group.this[0].id
  vpc_id                 = module.vpc.vpc_id
  priority               = 101 # 100〜9900。VPC に関連付ける他のルールグループとの評価順

  tags = var.tags
}

# DNS Firewall が応答できないときの動き（ENABLED = 問い合わせを通す）
resource "aws_route53_resolver_firewall_config" "this" {
  count = var.enable_dns_firewall ? 1 : 0

  resource_id        = module.vpc.vpc_id
  firewall_fail_open = var.dns_firewall_fail_open ? "ENABLED" : "DISABLED"
}

################################################################################
# DNS クエリログ（ログ用 S3 バケット: security.tf）
# どの IP（ノード・Pod）がどのドメインを問い合わせたか、DNS Firewall の判定（ALERT・BLOCK）を記録する。
# 許可リストを作るときは、ALERT にしたうえでここを見て必要なドメインを洗い出す
################################################################################
resource "aws_route53_resolver_query_log_config" "this" {
  count = var.enable_dns_query_logs ? 1 : 0

  name            = "${var.cluster_name}-dns-query-logs"
  destination_arn = aws_s3_bucket.logs[0].arn

  tags = var.tags

  depends_on = [aws_s3_bucket_policy.logs]
}

resource "aws_route53_resolver_query_log_config_association" "this" {
  count = var.enable_dns_query_logs ? 1 : 0

  resolver_query_log_config_id = aws_route53_resolver_query_log_config.this[0].id
  resource_id                  = module.vpc.vpc_id
}
