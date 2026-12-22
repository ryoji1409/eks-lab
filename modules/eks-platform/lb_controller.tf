################################################################################
# AWS Load Balancer Controller
# https://kubernetes-sigs.github.io/aws-load-balancer-controller/
#
# Service（type: LoadBalancer）から NLB、Ingress から ALB を作るコントローラー。
# 入れない場合、EKS 標準の仕組みで古い Classic Load Balancer が作られる。
#
# ELB をどのサブネットに作るかはサブネットのタグで決まる（vpc.tf / small_vpc.tf）:
#   - kubernetes.io/role/elb          : internet-facing（パブリックサブネット）
#   - kubernetes.io/role/internal-elb : internal（通常はプライベートサブネット、小さい VPC ではルーティング可能なサブネット）
################################################################################
locals {
  lbc_service_account = "aws-load-balancer-controller"
}

# IAM ポリシーは公式のものをそのまま使う（チャート 3.8.0 = コントローラー v3.8.0）
# https://raw.githubusercontent.com/kubernetes-sigs/aws-load-balancer-controller/v3.8.0/docs/install/iam_policy.json
resource "aws_iam_policy" "lbc" {
  count = var.enable_aws_load_balancer_controller ? 1 : 0

  name_prefix = "${var.cluster_name}-aws-lbc-"
  description = "AWS Load Balancer Controller for ${var.cluster_name}"
  policy      = file("${path.module}/policies/aws-load-balancer-controller.json")

  tags = var.tags
}

# Pod Identity: EKS の Pod Identity Agent が、この ServiceAccount の Pod にロールの認証情報を渡す（信頼ポリシーは iam.tf）
resource "aws_iam_role" "lbc" {
  count = var.enable_aws_load_balancer_controller ? 1 : 0

  name_prefix        = "${var.cluster_name}-aws-lbc-"
  assume_role_policy = data.aws_iam_policy_document.pod_identity_assume.json

  tags = var.tags
}

resource "aws_iam_role_policy_attachment" "lbc" {
  count = var.enable_aws_load_balancer_controller ? 1 : 0

  role       = aws_iam_role.lbc[0].name
  policy_arn = aws_iam_policy.lbc[0].arn
}

resource "aws_eks_pod_identity_association" "lbc" {
  count = var.enable_aws_load_balancer_controller ? 1 : 0

  cluster_name    = module.eks.cluster_name
  namespace       = "kube-system"
  service_account = local.lbc_service_account
  role_arn        = aws_iam_role.lbc[0].arn

  tags = var.tags
}

resource "helm_release" "lbc" {
  count = var.enable_aws_load_balancer_controller ? 1 : 0

  name       = "aws-load-balancer-controller"
  namespace  = "kube-system"
  repository = "https://aws.github.io/eks-charts"
  chart      = "aws-load-balancer-controller"
  version    = var.aws_load_balancer_controller_version

  values = concat([yamlencode({
    clusterName = module.eks.cluster_name
    # IMDS のホップ制限が 1 なので Pod から EC2 メタデータを取れない。リージョンと VPC は明示する
    region = data.aws_region.current.region
    vpcId  = module.vpc.vpc_id

    serviceAccount = {
      create = true
      name   = local.lbc_service_account
    }

    # Karpenter・CoreDNS と同じシステムノードに載せる（Karpenter が作るノードに依存しない）
    nodeSelector = { "karpenter.sh/controller" = "true" }
    tolerations = [{
      key      = "CriticalAddonsOnly"
      operator = "Exists"
    }]
    })],
    # 閉域構成: イメージは ECR の pull through cache から取り、
    # エンドポイントを用意していない WAF・Shield の API は呼ばない（private_cluster.tf）
    local.private_cluster ? [yamlencode({
      image        = { repository = "${local.ecr_public_cache_repo}/eks/aws-load-balancer-controller" }
      enableShield = false
      enableWaf    = false
      enableWafv2  = false
    })] : [],
  )

  depends_on = [
    module.system_node_group,
    aws_eks_addon.coredns,
    aws_ecr_pull_through_cache_rule.ecr_public,
    aws_eks_pod_identity_association.lbc,
    aws_iam_role_policy_attachment.lbc,
  ]
}
