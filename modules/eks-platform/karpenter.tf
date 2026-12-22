################################################################################
# Karpenter: AWS リソース（コントローラー用 IAM ロール + Pod Identity、
# ノード用 IAM ロール + アクセスエントリ、Spot 中断通知用 SQS + EventBridge）
################################################################################
module "karpenter" {
  source  = "terraform-aws-modules/eks/aws//modules/karpenter"
  version = "~> 21.0"

  cluster_name = module.eks.cluster_name

  # コントローラーの権限は EKS Pod Identity で付与（BPG: IRSA より推奨）
  create_pod_identity_association = true
  namespace                       = "kube-system"
  service_account                 = "karpenter"

  # VPC CNI の権限は Pod Identity で aws-node に渡すので、ノードのロールには付けない（iam.tf）
  node_iam_role_attach_cni_policy = false

  node_iam_role_additional_policies = merge({
    AmazonSSMManagedInstanceCore = "arn:${data.aws_partition.current.partition}:iam::aws:policy/AmazonSSMManagedInstanceCore"
  }, local.node_private_cluster_policies)

  # 閉域構成では IAM API のエンドポイントが無く、Karpenter がインスタンスプロファイルを作れない。
  # 事前に作っておき、EC2NodeClass の instanceProfile で指定する
  create_instance_profile = local.private_cluster

  tags = var.tags
}

################################################################################
# Karpenter: コントローラー（Helm）
################################################################################
data "aws_ecrpublic_authorization_token" "token" {
  region = "us-east-1" # ECR Public の認証は us-east-1 のみ
}

resource "helm_release" "karpenter" {
  namespace           = "kube-system"
  name                = "karpenter"
  repository          = "oci://public.ecr.aws/karpenter"
  repository_username = data.aws_ecrpublic_authorization_token.token.user_name
  repository_password = data.aws_ecrpublic_authorization_token.token.password
  chart               = "karpenter"
  version             = var.karpenter_version
  wait                = true

  values = [
    <<-EOT
    nodeSelector:
      karpenter.sh/controller: "true"
    dnsPolicy: Default
    serviceAccount:
      name: ${module.karpenter.service_account}
    settings:
      clusterName: ${module.eks.cluster_name}
      clusterEndpoint: ${module.eks.cluster_endpoint}
      interruptionQueue: ${module.karpenter.queue_name}
      # カスタムネットワーキングではノードのプライマリ ENI を Pod に使わないため、max-pods の計算から除く
      reservedENIs: "${var.enable_custom_networking ? 1 : 0}"
      # 閉域構成: 料金 API・IAM API を呼ばない（料金は内蔵の価格表を使う）
      isolatedVPC: ${local.private_cluster}
    EOT
  ]

  # 閉域構成: イメージを ECR Public ではなく ECR の pull through cache（private_cluster.tf）から取る。
  # キャッシュは元と同じマニフェストなので、チャートが指定する digest のままで取れる
  set = local.private_cluster ? [
    { name = "controller.image.repository", value = "${local.ecr_public_cache_repo}/karpenter/controller" },
  ] : []

  # controller はシステムノード上で動く
  depends_on = [module.system_node_group, aws_eks_addon.coredns, aws_ecr_pull_through_cache_rule.ecr_public]
}

################################################################################
# Karpenter: 汎用ノード（EC2NodeClass / NodePool "default"）
################################################################################
resource "kubectl_manifest" "karpenter_node_class" {
  yaml_body = <<-YAML
    apiVersion: karpenter.k8s.aws/v1
    kind: EC2NodeClass
    metadata:
      name: default
    spec:
      ${local.private_cluster ? "instanceProfile: ${module.karpenter.instance_profile_name}" : "role: ${module.karpenter.node_iam_role_name}"}
      amiSelectorTerms:
        - alias: al2023@latest # 本番では al2023@vYYYYMMDD のように固定を推奨
      subnetSelectorTerms:
        - tags:
            karpenter.sh/discovery: ${module.eks.cluster_name}
      securityGroupSelectorTerms:
        - tags:
            karpenter.sh/discovery: ${module.eks.cluster_name}
      metadataOptions:
        httpEndpoint: enabled
        httpTokens: required
        httpPutResponseHopLimit: 1
      tags:
        karpenter.sh/discovery: ${module.eks.cluster_name}
  YAML

  depends_on = [helm_release.karpenter]
}

resource "kubectl_manifest" "karpenter_node_pool" {
  yaml_body = <<-YAML
    apiVersion: karpenter.sh/v1
    kind: NodePool
    metadata:
      name: default
    spec:
      template:
        spec:
          nodeClassRef:
            group: karpenter.k8s.aws
            kind: EC2NodeClass
            name: default
          expireAfter: 720h # 30 日でノードを入れ替え、AMI を最新に保つ
          requirements:
            - key: kubernetes.io/arch
              operator: In
              values: ${jsonencode(var.karpenter_architectures)}
            - key: karpenter.sh/capacity-type
              operator: In
              values: ${jsonencode(var.karpenter_capacity_types)}
            - key: karpenter.k8s.aws/instance-category
              operator: In
              values: ["c", "m", "r", "t"]
            - key: karpenter.k8s.aws/instance-generation
              operator: Gt
              values: ["2"]
      limits:
        cpu: ${var.karpenter_cpu_limit}
      disruption:
        consolidationPolicy: WhenEmptyOrUnderutilized
        consolidateAfter: 1m
  YAML

  depends_on = [kubectl_manifest.karpenter_node_class]
}
