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

variable "endpoint_public_access_cidrs" {
  description = "API サーバーのパブリックエンドポイントへのアクセスを許可する CIDR"
  type        = list(string)
}

variable "cluster_admin_principal_arns" {
  description = "クラスター管理者の IAM ロール/ユーザー ARN（tofu 実行者を必ず含める）"
  type        = list(string)
}

variable "nat_type" {
  description = "fck-nat / nat-gateway-single / nat-gateway-per-az"
  type        = string
  default     = "fck-nat"
}

variable "tags" {
  description = "全リソースに付与する追加タグ"
  type        = map(string)
  default     = {}
}

variable "vpc_cidr" {
  description = "オンプレミスからルーティングできる VPC の CIDR（/24 を想定）"
  type        = string
  default     = "10.0.0.0/24"
}

variable "nonroutable_cidr" {
  description = "ノード・Pod 用のセカンダリ CIDR（オンプレミスからはルーティングしない。RFC 6598 の 100.64.0.0/10 から）"
  type        = string
  default     = "100.64.0.0/16"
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
