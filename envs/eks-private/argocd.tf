################################################################################
# Argo CD（閉域構成で GitHub を使わずに GitOps をする）
#
#   GitHub（マニフェストのリポジトリ）
#     └ GitHub Actions ── OIDC でロールを引き受け ──→ ECR に OCI 形式で push（oras push）
#                                                       │
#   閉域の VPC                                          ▼
#     Argo CD ── ecr のエンドポイント ──→ ECR（gitops リポジトリ）
#
# - VPC からインターネットへの経路は要らない（GitHub に届くのは GitHub Actions だけ）
# - Argo CD のイメージは pull through cache から取る
#     argocd: quay.io → <ECR>/quay、redis: public.ecr.aws → <ECR>/ecr-public。dex（ghcr.io）は使わない
# - Argo CD には ECR の認証の仕組みが無いため、CronJob が 6 時間ごとに ECR のトークン（12 時間有効）を取り直し、
#   Argo CD のリポジトリの Secret を書き換える（Pod Identity で ECR の読み取りだけを許可）
#
# enable_argocd = true のときだけ作る。GitHub Actions 用のロールは github_repository を指定したときだけ作る。
################################################################################
locals {
  argocd_enabled   = var.enable_argocd
  argocd_namespace = "argocd"
  ecr_registry     = "${data.aws_caller_identity.current.account_id}.dkr.ecr.${var.region}.amazonaws.com"
  cache            = module.platform.pull_through_cache_repository_prefixes

  # Argo CD の Application の repoURL に書く値
  gitops_repository_url = "${local.ecr_registry}/${var.argocd_gitops_repository_name}"
  gitops_oci_url        = local.argocd_enabled ? "oci://${local.gitops_repository_url}" : null

  ecr_token_refresher = "ecr-token-refresher"
  ecr_token_secret    = "gitops-oci-repo"
}

data "aws_caller_identity" "current" {}
data "aws_partition" "current" {}

################################################################################
# ECR: マニフェストを OCI アーティファクトとして置くリポジトリ
################################################################################
resource "aws_ecr_repository" "gitops" {
  count = local.argocd_enabled ? 1 : 0

  name = var.argocd_gitops_repository_name
  # main などのタグを、push のたびに新しいアーティファクトに付け替えるため MUTABLE
  image_tag_mutability = "MUTABLE"
  force_delete         = true # 検証用: destroy 時に中身ごと消す
}

# 古いアーティファクトを溜めない（最新 50 個だけ残す）
resource "aws_ecr_lifecycle_policy" "gitops" {
  count = local.argocd_enabled ? 1 : 0

  repository = aws_ecr_repository.gitops[0].name
  policy = jsonencode({
    rules = [{
      rulePriority = 1
      description  = "keep last 50 artifacts"
      selection    = { tagStatus = "any", countType = "imageCountMoreThan", countNumber = 50 }
      action       = { type = "expire" }
    }]
  })
}

################################################################################
# Argo CD 本体（Helm）。チャートは tofu を実行する PC が取得する（クラスターからは取りに行かない）
################################################################################
resource "helm_release" "argocd" {
  count = local.argocd_enabled ? 1 : 0

  name             = "argocd"
  repository       = "https://argoproj.github.io/argo-helm"
  chart            = "argo-cd"
  version          = var.argocd_chart_version
  namespace        = local.argocd_namespace
  create_namespace = true

  values = [yamlencode({
    global = {
      image = { repository = "${local.cache["quay.io"]}/argoproj/argocd" }
    }
    # SSO（dex）のイメージは ghcr.io にあり、認証情報なしでは取り込めないので使わない。
    # ログインは admin ユーザー（初期パスワードは argocd-initial-admin-secret）
    dex = { enabled = false }
    redis = {
      image = { repository = "${local.cache["public.ecr.aws"]}/docker/library/redis" }
    }
  })]

  depends_on = [module.platform]
}

################################################################################
# ECR のトークンを取り直す CronJob
#   initContainer（aws-cli）: Pod Identity の権限で ECR のトークンを取り、Secret の YAML を書く
#   container（kubectl）    : その YAML を server-side apply する（kubectl のイメージにはシェルが無いため 2 段に分ける）
################################################################################
resource "aws_iam_role" "ecr_token_refresher" {
  count = local.argocd_enabled ? 1 : 0

  name_prefix = "${var.cluster_name}-ecr-token-"
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "pods.eks.amazonaws.com" }
      Action    = ["sts:AssumeRole", "sts:TagSession"]
    }]
  })
}

# トークンで使える権限は、このロールの権限になる。gitops リポジトリの読み取りだけを許可する
resource "aws_iam_role_policy" "ecr_token_refresher" {
  count = local.argocd_enabled ? 1 : 0

  role = aws_iam_role.ecr_token_refresher[0].id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      { Effect = "Allow", Action = ["ecr:GetAuthorizationToken"], Resource = "*" },
      {
        Effect   = "Allow"
        Action   = ["ecr:BatchGetImage", "ecr:GetDownloadUrlForLayer", "ecr:BatchCheckLayerAvailability", "ecr:DescribeImages", "ecr:ListImages"]
        Resource = aws_ecr_repository.gitops[0].arn
      },
    ]
  })
}

resource "aws_eks_pod_identity_association" "ecr_token_refresher" {
  count = local.argocd_enabled ? 1 : 0

  cluster_name    = module.platform.cluster_name
  namespace       = local.argocd_namespace
  service_account = local.ecr_token_refresher
  role_arn        = aws_iam_role.ecr_token_refresher[0].arn
}

resource "kubectl_manifest" "ecr_token_refresher" {
  for_each = local.argocd_enabled ? {
    sa = yamlencode({
      apiVersion = "v1"
      kind       = "ServiceAccount"
      metadata   = { name = local.ecr_token_refresher, namespace = local.argocd_namespace }
    })
    # Secret の作成と更新だけ。create は名前で絞れない（Kubernetes の制約）ため、argocd namespace の Secret 全体が対象
    role = yamlencode({
      apiVersion = "rbac.authorization.k8s.io/v1"
      kind       = "Role"
      metadata   = { name = local.ecr_token_refresher, namespace = local.argocd_namespace }
      rules = [
        { apiGroups = [""], resources = ["secrets"], verbs = ["create"] },
        { apiGroups = [""], resources = ["secrets"], resourceNames = [local.ecr_token_secret], verbs = ["get", "patch"] },
      ]
    })
    rolebinding = yamlencode({
      apiVersion = "rbac.authorization.k8s.io/v1"
      kind       = "RoleBinding"
      metadata   = { name = local.ecr_token_refresher, namespace = local.argocd_namespace }
      roleRef    = { apiGroup = "rbac.authorization.k8s.io", kind = "Role", name = local.ecr_token_refresher }
      subjects   = [{ kind = "ServiceAccount", name = local.ecr_token_refresher, namespace = local.argocd_namespace }]
    })
    cronjob = yamlencode({
      apiVersion = "batch/v1"
      kind       = "CronJob"
      metadata   = { name = local.ecr_token_refresher, namespace = local.argocd_namespace }
      spec = {
        schedule                   = "0 */6 * * *" # トークンの有効期限は 12 時間
        concurrencyPolicy          = "Forbid"
        successfulJobsHistoryLimit = 1
        failedJobsHistoryLimit     = 3
        jobTemplate = {
          spec = {
            backoffLimit = 3
            template = {
              spec = {
                serviceAccountName = local.ecr_token_refresher
                restartPolicy      = "OnFailure"
                # Pod Security Standards の restricted を満たす
                securityContext = {
                  runAsNonRoot   = true
                  runAsUser      = 65532
                  seccompProfile = { type = "RuntimeDefault" }
                }
                initContainers = [{
                  name    = "get-token"
                  image   = "${local.cache["public.ecr.aws"]}/aws-cli/aws-cli:${var.aws_cli_image_tag}"
                  command = ["/bin/sh", "-c"]
                  args = [<<-EOT
                    set -eu
                    TOKEN=$(aws ecr get-login-password --region ${var.region})
                    cat > /work/secret.yaml <<EOF
                    apiVersion: v1
                    kind: Secret
                    metadata:
                      name: ${local.ecr_token_secret}
                      namespace: ${local.argocd_namespace}
                      labels:
                        argocd.argoproj.io/secret-type: repository
                    stringData:
                      name: gitops
                      type: oci
                      url: ${local.gitops_oci_url}
                      username: AWS
                      password: $TOKEN
                    EOF
                  EOT
                  ]
                  env             = [{ name = "HOME", value = "/tmp" }]
                  volumeMounts    = [{ name = "work", mountPath = "/work" }, { name = "tmp", mountPath = "/tmp" }]
                  securityContext = { allowPrivilegeEscalation = false, capabilities = { drop = ["ALL"] } }
                }]
                containers = [{
                  name            = "apply"
                  image           = "${local.cache["registry.k8s.io"]}/kubectl:${var.kubectl_image_tag}"
                  args            = ["apply", "--server-side", "--field-manager=${local.ecr_token_refresher}", "-f", "/work/secret.yaml"]
                  volumeMounts    = [{ name = "work", mountPath = "/work" }]
                  securityContext = { allowPrivilegeEscalation = false, capabilities = { drop = ["ALL"] } }
                }]
                volumes = [
                  { name = "work", emptyDir = { medium = "Memory" } }, # トークンをディスクに書かない
                  { name = "tmp", emptyDir = {} },
                ]
              }
            }
          }
        }
      }
    })
  } : {}

  yaml_body = each.value

  depends_on = [helm_release.argocd, aws_eks_pod_identity_association.ecr_token_refresher]
}

################################################################################
# GitHub Actions から ECR に push するためのロール（OIDC。アクセスキーは使わない）
# github_repository（"owner/repo"）を指定したときだけ作る
################################################################################
locals {
  github_enabled           = local.argocd_enabled && var.github_repository != null
  create_github_oidc       = local.github_enabled && var.github_oidc_provider_arn == null
  github_oidc_provider_arn = local.create_github_oidc ? aws_iam_openid_connect_provider.github[0].arn : var.github_oidc_provider_arn
}

# GitHub の OIDC プロバイダはアカウントに 1 つ。すでにある場合は github_oidc_provider_arn に ARN を指定する
resource "aws_iam_openid_connect_provider" "github" {
  count = local.create_github_oidc ? 1 : 0

  url            = "https://token.actions.githubusercontent.com"
  client_id_list = ["sts.amazonaws.com"]
}

resource "aws_iam_role" "github_actions_gitops" {
  count = local.github_enabled ? 1 : 0

  name_prefix = "${var.cluster_name}-gh-gitops-"
  # 指定したリポジトリの指定したブランチで動くワークフローだけが引き受けられる
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Federated = local.github_oidc_provider_arn }
      Action    = "sts:AssumeRoleWithWebIdentity"
      Condition = {
        StringEquals = {
          "token.actions.githubusercontent.com:aud" = "sts.amazonaws.com"
          "token.actions.githubusercontent.com:sub" = "repo:${var.github_repository}:ref:refs/heads/${var.github_branch}"
        }
      }
    }]
  })
}

resource "aws_iam_role_policy" "github_actions_gitops" {
  count = local.github_enabled ? 1 : 0

  role = aws_iam_role.github_actions_gitops[0].id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      { Effect = "Allow", Action = ["ecr:GetAuthorizationToken"], Resource = "*" },
      {
        Effect = "Allow"
        Action = [
          "ecr:BatchCheckLayerAvailability", "ecr:InitiateLayerUpload", "ecr:UploadLayerPart",
          "ecr:CompleteLayerUpload", "ecr:PutImage", "ecr:BatchGetImage", "ecr:GetDownloadUrlForLayer",
        ]
        Resource = aws_ecr_repository.gitops[0].arn
      },
    ]
  })
}
