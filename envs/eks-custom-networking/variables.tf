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

variable "pod_cidr" {
  description = "Pod 用のセカンダリ CIDR（RFC 6598）"
  type        = string
  default     = "100.64.0.0/16"
}
