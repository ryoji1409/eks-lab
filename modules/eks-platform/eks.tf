module "eks" {
  source  = "terraform-aws-modules/eks/aws"
  version = "~> 21.0"

  name               = var.cluster_name
  kubernetes_version = var.kubernetes_version

  # パブリック＋プライベート。パブリック側は CIDR を制限（BPG）
  endpoint_public_access       = true
  endpoint_private_access      = true
  endpoint_public_access_cidrs = var.endpoint_public_access_cidrs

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

  addons = {
    coredns = {}
    eks-pod-identity-agent = {
      before_compute = true
    }
    kube-proxy = {}
    vpc-cni = {
      before_compute = true
    }
  }

  vpc_id                   = module.vpc.vpc_id
  subnet_ids               = module.vpc.private_subnets
  control_plane_subnet_ids = module.vpc.intra_subnets

  # Karpenter controller・CoreDNS などシステム系を載せる固定ノード。
  # アプリケーション用ノードは Karpenter が起動する（karpenter.tf）。
  eks_managed_node_groups = {
    system = {
      ami_type       = "AL2023_ARM_64_STANDARD" # Graviton
      instance_types = var.system_node_instance_types
      capacity_type  = var.system_node_capacity_type

      min_size     = var.system_node_count
      max_size     = var.system_node_count + 1
      desired_size = var.system_node_count

      # IMDSv2 必須・ホップ制限 1（Pod からノードの IAM 認証情報を取らせない）
      metadata_options = {
        http_endpoint               = "enabled"
        http_tokens                 = "required"
        http_put_response_hop_limit = 1
      }

      labels = {
        # Karpenter を Karpenter 管理外のノードで動かすためのラベル
        "karpenter.sh/controller" = "true"
      }
    }
  }

  # Karpenter が起動するノードに付与するセキュリティグループの自動検出用
  node_security_group_tags = {
    "karpenter.sh/discovery" = var.cluster_name
  }

  tags = var.tags
}
