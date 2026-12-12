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

################################################################################
# GPU
################################################################################
variable "gpu_instance_families" {
  description = "GPU NodePool で使うインスタンスファミリー（NVIDIA）。g4dn: T4 / g5: A10G / g6: L4 / g6e: L40S"
  type        = list(string)
  default     = ["g6", "g5", "g4dn"]
}

variable "gpu_capacity_types" {
  description = "GPU ノードの購入オプション"
  type        = list(string)
  default     = ["spot", "on-demand"]
}

variable "gpu_limit" {
  description = "GPU NodePool が同時に起動できる GPU の合計数（費用の上限ガード）"
  type        = number
  default     = 2
}

variable "gpu_root_volume_size" {
  description = "GPU ノードのルートボリューム（GiB）"
  type        = number
  default     = 100
}

variable "nvidia_device_plugin_version" {
  description = "NVIDIA k8s-device-plugin Helm チャートのバージョン"
  type        = string
  default     = "0.20.2"
}
