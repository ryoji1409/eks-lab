################################################################################
# VPC CNI カスタムネットワーキング（enable_custom_networking = true のときだけ作成）
#
#   ノード: 10.0.0.0/16 の private subnet（/20）
#   Pod   : 100.64.0.0/16 の pod subnet（AZ ごとに /18 = 約 16,000 IP）
#
# VPC CNI は、ノードのラベル topology.kubernetes.io/zone と同じ名前の ENIConfig を探し、
# そこに書かれたサブネット・セキュリティグループで Pod 用の ENI を作る。
################################################################################
locals {
  # for_each 用: AZ 名 => インデックス。無効時は空 map なので何も作られない
  pod_subnet_azs = var.enable_custom_networking ? { for i, az in local.azs : az => i } : {}
}

resource "aws_subnet" "pods" {
  for_each = local.pod_subnet_azs

  vpc_id            = module.vpc.vpc_id
  availability_zone = each.key
  # セカンダリ CIDR の関連付け（module.vpc 内）が終わってから作るよう、output 経由で参照する
  cidr_block = cidrsubnet(module.vpc.vpc_secondary_cidr_blocks[0], 2, each.value)

  tags = merge(var.tags, {
    Name = "${var.cluster_name}-pods-${each.key}"
  })
}

# Pod サブネットもノードと同じプライベート用ルートテーブル（NAT 経由）に関連付ける。
# NAT が 1 台のときはルートテーブルも 1 つなので element() で循環させる。
resource "aws_route_table_association" "pods" {
  for_each = aws_subnet.pods

  subnet_id      = each.value.id
  route_table_id = element(module.vpc.private_route_table_ids, local.pod_subnet_azs[each.key])
}

resource "kubectl_manifest" "eni_config" {
  for_each = aws_subnet.pods

  yaml_body = <<-YAML
    apiVersion: crd.k8s.amazonaws.com/v1alpha1
    kind: ENIConfig
    metadata:
      name: ${each.key}
    spec:
      subnet: ${each.value.id}
      securityGroups:
        - ${module.eks.node_security_group_id}
  YAML

  # ENIConfig の CRD は vpc-cni アドオンが入れる
  depends_on = [module.eks]
}
