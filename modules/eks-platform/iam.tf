################################################################################
# Pod Identity で使う IAM ロールの共通部分と、VPC CNI（aws-node）のロール
#
# EKS の Pod Identity Agent が、ServiceAccount に関連付けたロールの認証情報を Pod に渡す。
# どのロールも信頼ポリシーは同じ（pods.eks.amazonaws.com）。
################################################################################
data "aws_iam_policy_document" "pod_identity_assume" {
  statement {
    actions = ["sts:AssumeRole", "sts:TagSession"]
    principals {
      type        = "Service"
      identifiers = ["pods.eks.amazonaws.com"]
    }
  }
}

# VPC CNI（kube-system/aws-node）のロール。
# ENI の作成・IP の割り当てに使う AmazonEKS_CNI_Policy を、ノードのロールではなくここに付ける（BPG）。
# ノードのロールに付けると、IMDS に届く Pod なら誰でも ENI を操作できてしまうため。
# アドオンへの関連付けは eks.tf（addons.vpc-cni.pod_identity_association）
resource "aws_iam_role" "vpc_cni" {
  name_prefix        = "${var.cluster_name}-vpc-cni-"
  assume_role_policy = data.aws_iam_policy_document.pod_identity_assume.json

  tags = var.tags
}

resource "aws_iam_role_policy_attachment" "vpc_cni" {
  role       = aws_iam_role.vpc_cni.name
  policy_arn = "arn:${data.aws_partition.current.partition}:iam::aws:policy/AmazonEKS_CNI_Policy"
}
