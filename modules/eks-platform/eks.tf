################################################################################
# EKS クラスター本体
#
# ノードグループと CoreDNS はこのモジュールの外（system_nodes.tf）で作る。
# カスタムネットワーキングでは「ENIConfig を作ってからノードを起動する」順序が必要なため。
################################################################################
locals {
  # VPC CNI アドオンの設定（必要なものだけ merge。null の引数は merge で無視される）
  # - enableNetworkPolicy: NetworkPolicy を使えるようにする（ノード上の network policy agent が有効になる）
  # - AWS_VPC_K8S_CNI_CUSTOM_NETWORK_CFG: Pod 用 ENI を ENIConfig のサブネットに作る
  # - ENI_CONFIG_LABEL_DEF: ノードのこのラベル値と同名の ENIConfig を使う（= AZ 名）
  vpc_cni_config = merge(
    var.enable_network_policy ? { enableNetworkPolicy = "true" } : null,
    var.enable_custom_networking ? {
      env = {
        AWS_VPC_K8S_CNI_CUSTOM_NETWORK_CFG = "true"
        ENI_CONFIG_LABEL_DEF               = "topology.kubernetes.io/zone"
      }
    } : null,
  )
  vpc_cni_configuration = length(local.vpc_cni_config) > 0 ? jsonencode(local.vpc_cni_config) : null
}

module "eks" {
  source  = "terraform-aws-modules/eks/aws"
  version = "~> 21.0"

  name               = var.cluster_name
  kubernetes_version = var.kubernetes_version

  # プライベートは常に有効（ノードは X-ENI 経由で使う）。
  # パブリックは endpoint_public_access で切り替え、開けるときは CIDR を制限する（BPG。checks.tf）
  endpoint_public_access       = var.endpoint_public_access
  endpoint_private_access      = true
  endpoint_public_access_cidrs = var.endpoint_public_access ? var.endpoint_public_access_cidrs : null

  # 認証はアクセスエントリのみ（aws-auth ConfigMap は使わない）
  authentication_mode = "API"

  # クラスター作成者への永続的な管理者権限は付与せず、明示的なアクセスエントリで管理（BPG）
  enable_cluster_creator_admin_permissions = false
  access_entries = {
    for i, arn in var.cluster_admin_principal_arns : "admin-${i}" => {
      principal_arn = arn
      policy_associations = {
        cluster_admin = {
          policy_arn = "arn:aws:eks::aws:cluster-access-policy/AmazonEKSClusterAdminPolicy"
          access_scope = {
            type = "cluster"
          }
        }
      }
    }
  }

  # コントロールプレーンログ（監査ログは BPG 推奨）
  enabled_log_types                      = var.cluster_log_types
  cloudwatch_log_group_retention_in_days = var.cluster_log_retention_days

  # Secrets はモジュールが作成する KMS キーでエンベロープ暗号化（既定: create_kms_key = true）

  # ノードが無くても ACTIVE になるアドオンだけをここで入れる。
  # CoreDNS は Pod の起動先（ノード）が必要なので system_nodes.tf でノードの後に入れる。
  addons = {
    eks-pod-identity-agent = {
      before_compute = true
    }
    kube-proxy = {
      before_compute = true
    }
    vpc-cni = {
      before_compute       = true
      configuration_values = local.vpc_cni_configuration
      # aws-node の権限は Pod Identity で渡す（ノードのロールには CNI ポリシーを付けない。iam.tf）
      pod_identity_association = [{
        role_arn        = aws_iam_role.vpc_cni.arn
        service_account = "aws-node"
      }]
    }
  }

  vpc_id                   = module.vpc.vpc_id
  subnet_ids               = module.vpc.private_subnets
  control_plane_subnet_ids = module.vpc.intra_subnets

  # Karpenter が起動するノードに付与するセキュリティグループの自動検出用
  node_security_group_tags = {
    "karpenter.sh/discovery" = var.cluster_name
  }

  tags = var.tags
}
