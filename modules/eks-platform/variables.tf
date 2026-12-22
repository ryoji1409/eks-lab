################################################################################
# 基本
################################################################################
variable "cluster_name" {
  description = "EKS クラスター名（VPC などのリソース名にも使う）"
  type        = string
}

variable "kubernetes_version" {
  description = "Kubernetes バージョン（原則として EKS がサポートする最新を指定）"
  type        = string
  default     = "1.37"
}

variable "tags" {
  description = "全リソースに付与する追加タグ"
  type        = map(string)
  default     = {}
}

################################################################################
# ネットワーク
################################################################################
variable "vpc_cidr" {
  description = "VPC の（プライマリ）CIDR。通常は /16 を前提に分割する。nonroutable_cidr を指定した小さい VPC モードでは /24 を前提に分割する"
  type        = string
  default     = "10.0.0.0/16"
}

variable "nat_type" {
  description = <<-EOT
    プライベートサブネットからの外向き通信の方式。
    - fck-nat            : OSS の NAT インスタンス（t4g.nano 1 台、最安。ASG で自動復旧）
    - nat-gateway-single : NAT Gateway 1 台
    - nat-gateway-per-az : NAT Gateway を AZ ごとに配置（BPG 推奨、最も高い）
  EOT
  type        = string
  default     = "fck-nat"

  validation {
    condition     = contains(["fck-nat", "nat-gateway-single", "nat-gateway-per-az"], var.nat_type)
    error_message = "nat_type は fck-nat / nat-gateway-single / nat-gateway-per-az のいずれかです。"
  }
}

variable "fck_nat_instance_type" {
  description = "fck-nat の インスタンスタイプ（ARM / Graviton）"
  type        = string
  default     = "t4g.nano"
}

################################################################################
# クラスターアクセス・ログ
################################################################################
variable "endpoint_public_access" {
  description = "true で API サーバーのパブリックエンドポイントを有効にする（endpoint_public_access_cidrs の IP だけ許可）。false ならプライベートエンドポイントのみ"
  type        = bool
  default     = true
}

variable "endpoint_public_access_cidrs" {
  description = "API サーバーのパブリックエンドポイントへのアクセスを許可する CIDR。endpoint_public_access = true のときは 1 つ以上必須（checks.tf）"
  type        = list(string)
  default     = []
}

variable "cluster_admin_principal_arns" {
  description = "クラスター管理者権限を付与する IAM ロール/ユーザーの ARN。tofu を実行するプリンシパルを必ず含めること"
  type        = list(string)

  validation {
    condition     = length(var.cluster_admin_principal_arns) > 0
    error_message = "少なくとも 1 つの IAM プリンシパル ARN を指定してください。"
  }
}

variable "cluster_log_types" {
  description = "CloudWatch Logs に送るコントロールプレーンログ。api / controllerManager / scheduler は量が多く費用が増える"
  type        = list(string)
  default     = ["audit", "authenticator"]
}

variable "cluster_log_retention_days" {
  description = "コントロールプレーンログの保持日数"
  type        = number
  default     = 7
}

################################################################################
# システム用マネージドノードグループ（Karpenter controller / CoreDNS）
################################################################################
variable "system_node_instance_types" {
  description = "システムノードのインスタンスタイプ（Graviton / arm64）。Spot の確保率を上げるため複数指定"
  type        = list(string)
  default     = ["t4g.medium", "m6g.medium", "m7g.medium"]
}

variable "system_node_capacity_type" {
  description = "システムノードの購入オプション（ON_DEMAND / SPOT）"
  type        = string
  default     = "SPOT"

  validation {
    condition     = contains(["ON_DEMAND", "SPOT"], var.system_node_capacity_type)
    error_message = "ON_DEMAND か SPOT を指定してください。"
  }
}

variable "system_node_count" {
  description = "システムノードの台数（Karpenter controller は 2 レプリカで、別ノードに配置される）"
  type        = number
  default     = 2
}

################################################################################
# Karpenter
################################################################################
variable "karpenter_version" {
  description = "Karpenter Helm チャートのバージョン（Kubernetes バージョンとの互換性を確認すること）"
  type        = string
  default     = "1.15.4"
}

variable "karpenter_capacity_types" {
  description = "汎用 NodePool が起動するノードの購入オプション"
  type        = list(string)
  default     = ["spot", "on-demand"]
}

variable "karpenter_architectures" {
  description = "汎用 NodePool の CPU アーキテクチャ。arm64（Graviton）を含めると同性能で安いノードが選ばれやすい"
  type        = list(string)
  default     = ["arm64", "amd64"]
}

variable "karpenter_cpu_limit" {
  description = "汎用 NodePool が起動できる vCPU の合計上限（暴走防止）"
  type        = number
  default     = 32
}

################################################################################
# VPC CNI カスタムネットワーキング
# https://docs.aws.amazon.com/eks/latest/best-practices/custom-networking.html
################################################################################
variable "enable_custom_networking" {
  description = "true で Pod の IP をノードとは別のサブネット（セカンダリ CIDR）から割り当てる"
  type        = bool
  default     = false
}

variable "pod_cidr" {
  description = "Pod 用に VPC へ追加するセカンダリ CIDR（RFC 6598 の CG-NAT 空間）。AZ ごとに /18 に分割する"
  type        = string
  default     = "100.64.0.0/16"
}

################################################################################
# ネットワークのセキュリティ（security.tf）
################################################################################
variable "enable_network_policy" {
  description = "true で VPC CNI の NetworkPolicy 機能を有効にする。有効にしただけでは通信は制限されず、NetworkPolicy を作ったところから効く"
  type        = bool
  default     = true
}

variable "enable_flow_logs" {
  description = "true で VPC フローログを S3 に保存する"
  type        = bool
  default     = true
}

variable "log_retention_days" {
  description = "ログ用 S3 バケット（フローログ・DNS クエリログ）にログを残す日数（ライフサイクルルールで削除）"
  type        = number
  default     = 7
}

variable "enable_s3_gateway_endpoint" {
  description = "true で S3 ゲートウェイエンドポイントを作る（無料）。ECR のイメージ本体など S3 宛ての通信が NAT を通らなくなる"
  type        = bool
  default     = true
}

################################################################################
# 小さい VPC モード（small_vpc.tf）
# オンプレミスからルーティングできる CIDR が /24 しか無い場合の構成。
#   - vpc_cidr（/24 など）      : コントロールプレーンの X-ENI・オンプレミス向け ELB・プライベート NAT Gateway
#   - nonroutable_cidr（/16）   : ノード・Pod・パブリックサブネット（オンプレミスからは見えない）
# 参考: https://aws.amazon.com/blogs/containers/addressing-ipv4-address-exhaustion-in-amazon-eks-clusters-using-private-nat-gateways/
################################################################################
variable "nonroutable_cidr" {
  description = "指定すると小さい VPC モードになり、ノード・Pod をこのセカンダリ CIDR（例: 100.64.0.0/16）に置く。null なら通常の構成"
  type        = string
  default     = null
}

variable "enable_private_nat_gateway" {
  description = "true でルーティング可能なサブネットにプライベート NAT Gateway を作り、onprem_cidrs 宛ての通信を /24 の IP に変換する（約 $45/月）"
  type        = bool
  default     = false
}

variable "onprem_cidrs" {
  description = "オンプレミス・他の VPC の CIDR。ノードからの通信をプライベート NAT Gateway へ向ける"
  type        = list(string)
  default     = []
}

variable "transit_gateway_id" {
  description = "オンプレミスへつなぐ Transit Gateway の ID。指定するとルーティング可能なサブネットから onprem_cidrs への経路を作る"
  type        = string
  default     = null
}

################################################################################
# AWS Load Balancer Controller（lb_controller.tf）
################################################################################
variable "enable_aws_load_balancer_controller" {
  description = "true で AWS Load Balancer Controller を入れる（Service type: LoadBalancer で NLB、Ingress で ALB を作る）"
  type        = bool
  default     = true
}

variable "aws_load_balancer_controller_version" {
  description = "AWS Load Balancer Controller の Helm チャートのバージョン。上げるときは policies/aws-load-balancer-controller.json も同じバージョンの公式ポリシーに更新する"
  type        = string
  default     = "3.8.0"
}

################################################################################
# DNS Firewall・DNS クエリログ（dns_firewall.tf）
# VPC の DNS（Route 53 Resolver）への問い合わせを、ドメイン単位で許可・拒否する
################################################################################
variable "enable_dns_firewall" {
  description = "true で Route 53 Resolver DNS Firewall を VPC に関連付ける。既定では DNS トンネリングと DGA（DNS Firewall Advanced）だけを BLOCK する"
  type        = bool
  default     = true
}

variable "dns_firewall_confidence_threshold" {
  description = "DNS トンネリング・DGA の検知の確度（LOW / MEDIUM / HIGH）。HIGH は誤検知が少ない"
  type        = string
  default     = "HIGH"

  validation {
    condition     = contains(["LOW", "MEDIUM", "HIGH"], var.dns_firewall_confidence_threshold)
    error_message = "dns_firewall_confidence_threshold は LOW / MEDIUM / HIGH のいずれかです。"
  }
}

variable "dns_firewall_default_action" {
  description = <<-EOT
    許可リスト（dns_firewall_allowed_domains）に無いドメインの扱い。
    - null  : 何もしない（脅威の検知だけ）
    - ALERT : 通すが、DNS クエリログに記録する（許可リストを作る間）
    - BLOCK : 拒否する（閉域構成の完成形）
  EOT
  type        = string
  default     = null

  validation {
    condition     = var.dns_firewall_default_action == null || contains(["ALERT", "BLOCK"], coalesce(var.dns_firewall_default_action, "ALERT"))
    error_message = "dns_firewall_default_action は null / ALERT / BLOCK のいずれかです。"
  }
}

variable "dns_firewall_allowed_domains" {
  description = "dns_firewall_default_action を指定したときに許可するドメイン。AWS のサービス（VPC エンドポイントのプライベート DNS を含む）とノードのホスト名"
  type        = list(string)
  nullable    = false # null を渡したら既定値を使う
  default = [
    "amazonaws.com",
    "*.amazonaws.com",
    "api.aws",
    "*.api.aws",
    "*.compute.internal",
    "*.in-addr.arpa",
  ]
}

variable "dns_firewall_fail_open" {
  description = "true なら DNS Firewall が応答できないとき問い合わせを通す（可用性優先）。false なら止める（セキュリティ優先）"
  type        = bool
  default     = true
}

variable "enable_dns_query_logs" {
  description = "true で VPC の DNS クエリログ（Route 53 Resolver クエリログ）をログ用 S3 バケットに保存する。DNS Firewall の ALERT・BLOCK もここに記録される"
  type        = bool
  default     = true
}

################################################################################
# 閉域構成（private_cluster.tf）
# インターネットへの経路（IGW・NAT）を作らず、AWS API は VPC エンドポイント、
# ECR Public のイメージは ECR の pull through cache 経由で取得する
################################################################################
variable "enable_private_cluster" {
  description = "true でインターネットへの経路（IGW・NAT・パブリックサブネット）を作らず、インターフェイスエンドポイントと ECR pull through cache を作る"
  type        = bool
  default     = false
}

variable "interface_endpoint_services" {
  description = "閉域構成で作るインターフェイスエンドポイント（com.amazonaws.<region>. の後ろ）。EKS・Karpenter・LB Controller・SSM に必要なもの"
  type        = list(string)
  default = [
    "ec2",                  # ノードの起動、ENI・IP の割り当て（Karpenter、VPC CNI、LB Controller）
    "ecr.api",              # イメージの取得（認証・マニフェスト）
    "ecr.dkr",              # イメージの取得
    "sts",                  # 認証
    "eks",                  # ノードの参加、Karpenter
    "eks-auth",             # Pod Identity
    "ssm",                  # Session Manager、Karpenter の AMI 検索
    "ssmmessages",          # Session Manager
    "ec2messages",          # Session Manager
    "sqs",                  # Karpenter の中断キュー
    "elasticloadbalancing", # LB Controller
  ]
}

variable "extra_interface_endpoint_services" {
  description = "interface_endpoint_services に加えて作るインターフェイスエンドポイント（例: HyperPod 用の logs / monitoring）"
  type        = list(string)
  default     = []
}

variable "docker_hub_credentials_secret_arn" {
  description = <<-EOT
    閉域構成で Docker Hub のイメージを ECR pull through cache 経由で取るための、Docker Hub の認証情報（Secrets Manager）の ARN。
    シークレット名は ecr-pullthroughcache/ で始め、値は {"username": "...", "accessToken": "..."}。null なら Docker Hub 用のルールを作らない
  EOT
  type        = string
  default     = null

  validation {
    condition     = var.docker_hub_credentials_secret_arn == null || can(regex(":secret:ecr-pullthroughcache/", coalesce(var.docker_hub_credentials_secret_arn, "x")))
    error_message = "Secrets Manager のシークレット名は ecr-pullthroughcache/ で始める必要があります（ECR の要件）。"
  }
}

variable "interface_endpoint_az_count" {
  description = "インターフェイスエンドポイントを置く AZ の数（1〜3）。1 つあたり約 $10/月/AZ。1 にすると他の AZ のノードは AZ をまたいで使う"
  type        = number
  default     = 3

  validation {
    condition     = var.interface_endpoint_az_count >= 1 && var.interface_endpoint_az_count <= 3
    error_message = "interface_endpoint_az_count は 1〜3 です。"
  }
}

################################################################################
# Pod Security Standards（pod_security.tf）
################################################################################
variable "pod_security_namespaces" {
  description = "Pod Security Standards のラベルを付ける namespace（作られていれば）。kube-system は入れないこと（特権の Pod が動くため）"
  type        = list(string)
  default     = ["default"]
  nullable    = false

  validation {
    condition     = !contains(var.pod_security_namespaces, "kube-system")
    error_message = "kube-system には aws-node・kube-proxy など特権が必要な Pod があるため、対象にできません。"
  }
}

variable "pod_security_enforce" {
  description = "違反する Pod を作らせないレベル（privileged / baseline / restricted）"
  type        = string
  default     = "baseline"

  validation {
    condition     = contains(["privileged", "baseline", "restricted"], var.pod_security_enforce)
    error_message = "privileged / baseline / restricted のいずれかを指定してください。"
  }
}

variable "pod_security_warn" {
  description = "警告と監査ログの記録だけを行うレベル（privileged / baseline / restricted）。enforce より厳しくしておくと、次に上げるときの影響が分かる"
  type        = string
  default     = "restricted"

  validation {
    condition     = contains(["privileged", "baseline", "restricted"], var.pod_security_warn)
    error_message = "privileged / baseline / restricted のいずれかを指定してください。"
  }
}

