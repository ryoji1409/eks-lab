variable "region" {
  description = "AWS リージョン"
  type        = string
  default     = "ap-northeast-1"
}

variable "cluster_name" {
  description = "EKS クラスター名"
  type        = string
}

variable "kubernetes_version" {
  description = "Kubernetes バージョン"
  type        = string
  default     = "1.37"
}

variable "cluster_admin_principal_arns" {
  description = "クラスター管理者の IAM ロール/ユーザー ARN（tofu 実行者を必ず含める）"
  type        = list(string)
}

variable "tags" {
  description = "全リソースに付与する追加タグ"
  type        = map(string)
  default     = {}
}

################################################################################
# API エンドポイントへのアクセス
################################################################################
variable "endpoint_public_access" {
  description = "true でパブリックエンドポイントを開ける（endpoint_public_access_cidrs の IP だけ）。閉域の完成形は false"
  type        = bool
  default     = false
}

variable "endpoint_public_access_cidrs" {
  description = "endpoint_public_access = true のときに許可する CIDR"
  type        = list(string)
  default     = []
}

variable "kube_api_server_override" {
  description = "Helm / kubectl プロバイダが接続する API サーバーの URL。SSM ポートフォワード経由で apply するときに https://127.0.0.1:8443 を指定する。null ならクラスターのエンドポイント"
  type        = string
  default     = null
}

################################################################################
# ネットワーク
################################################################################
variable "vpc_cidr" {
  description = "VPC のプライマリ CIDR（/24 を想定）。X-ENI 用の Intra サブネットと、internal ELB・プライベート NAT Gateway 用のルーティング可能なサブネットだけを置く"
  type        = string
  default     = "10.0.0.0/24"
}

variable "nonroutable_cidr" {
  description = "ノード・Pod・HyperPod・VPC エンドポイント用のセカンダリ CIDR（RFC 6598 の 100.64.0.0/10 から）"
  type        = string
  default     = "100.64.0.0/16"
}

variable "interface_endpoint_az_count" {
  description = "インターフェイスエンドポイントを置く AZ の数。1 つあたり約 $10/月/AZ。検証では 1（他の AZ のノードは AZ をまたいで使う）"
  type        = number
  default     = 1
}

variable "docker_hub_credentials_secret_arn" {
  description = "Docker Hub のイメージを ECR pull through cache で取る場合の、Docker Hub の認証情報（Secrets Manager、名前は ecr-pullthroughcache/ で始める）の ARN。null なら使わない"
  type        = string
  default     = null

  validation {
    condition     = var.docker_hub_credentials_secret_arn == null || can(regex(":secret:ecr-pullthroughcache/", coalesce(var.docker_hub_credentials_secret_arn, "x")))
    error_message = "Secrets Manager のシークレット名は ecr-pullthroughcache/ で始める必要があります（ECR の要件）。"
  }
}

variable "dns_firewall_default_action" {
  description = "DNS Firewall の許可リストに無いドメインの扱い。ALERT（記録だけ）で始め、DNS クエリログを確認してから BLOCK にする"
  type        = string
  default     = "ALERT"
}

variable "dns_firewall_allowed_domains" {
  description = "DNS Firewall で許可するドメイン。null ならモジュールの既定（AWS のサービスとノードのホスト名）"
  type        = list(string)
  default     = null
}

variable "enable_private_nat_gateway" {
  description = "true でプライベート NAT Gateway を作り、onprem_cidrs 宛ての通信を vpc_cidr の IP に変換する（約 $45/月）"
  type        = bool
  default     = false
}

variable "onprem_cidrs" {
  description = "オンプレミス・他の VPC の CIDR"
  type        = list(string)
  default     = []
}

variable "transit_gateway_id" {
  description = "オンプレミスへつなぐ Transit Gateway の ID（無ければ null）"
  type        = string
  default     = null
}

################################################################################
# SageMaker HyperPod（任意）
################################################################################
variable "enable_hyperpod" {
  description = "true で SageMaker HyperPod を作る。事前に Helm チャートの取得（modules/hyperpod/scripts/fetch-helm-chart.sh）と Service Quotas の緩和が必要"
  type        = bool
  default     = false
}

variable "hyperpod_subnet_az_index" {
  description = "HyperPod 専用サブネットを置く AZ（0〜2。リージョンの AZ の何番目か）。ml.* インスタンスの在庫に合わせて選ぶ"
  type        = number
  default     = 2
}

variable "hyperpod_instance_groups" {
  description = "HyperPod のインスタンスグループ。instance_type は ml.* で指定する"
  type = list(object({
    name                  = string
    instance_type         = string
    instance_count        = number
    threads_per_core      = optional(number, 1)
    ebs_volume_size_in_gb = optional(number, 100)
    deep_health_checks    = optional(list(string), [])
  }))
  default = [
    {
      name           = "gpu"
      instance_type  = "ml.g5.xlarge"
      instance_count = 1
    },
  ]
}

variable "hyperpod_node_recovery" {
  description = "Automatic: 故障ノードを自動で交換 / None: 交換しない"
  type        = string
  default     = "Automatic"
}

variable "hyperpod_helm_chart_path" {
  description = "HyperPod 依存コンポーネントの Helm チャートのローカルパス。modules/hyperpod/scripts/fetch-helm-chart.sh で取得する"
  type        = string
  default     = "../../.cache/sagemaker-hyperpod-cli/helm_chart/HyperPodHelmChart"
}

################################################################################
# Argo CD（argocd.tf）
################################################################################
variable "enable_argocd" {
  description = "Argo CD を入れ、ECR の OCI リポジトリからマニフェストを取る構成にする"
  type        = bool
  default     = false
}

variable "argocd_chart_version" {
  description = "Argo CD の Helm チャート（argo-cd）のバージョン"
  type        = string
  default     = "10.20.13" # Argo CD v3.6.7
}

variable "argocd_gitops_repository_name" {
  description = "マニフェストを OCI アーティファクトとして置く ECR リポジトリの名前"
  type        = string
  default     = "gitops/apps"
}

variable "aws_cli_image_tag" {
  description = "ECR のトークンを取る CronJob の aws-cli のイメージのタグ（public.ecr.aws/aws-cli/aws-cli）"
  type        = string
  default     = "2.44.6"
}

variable "kubectl_image_tag" {
  description = "ECR のトークンを Secret に書く CronJob の kubectl のイメージのタグ（registry.k8s.io/kubectl）"
  type        = string
  default     = "v1.37.0"
}

variable "github_repository" {
  description = "ECR に push する GitHub Actions のリポジトリ（\"owner/repo\"）。null なら GitHub Actions 用のロールを作らない"
  type        = string
  default     = null

  validation {
    condition     = var.github_repository == null || can(regex("^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$", coalesce(var.github_repository, "x/x")))
    error_message = "\"owner/repo\" の形式で指定してください。"
  }
}

variable "github_branch" {
  description = "ECR への push を許可するブランチ"
  type        = string
  default     = "main"
}

variable "github_oidc_provider_arn" {
  description = "既存の GitHub の OIDC プロバイダ（token.actions.githubusercontent.com）の ARN。null なら作る（アカウントに 1 つしか作れない）"
  type        = string
  default     = null
}

