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
# SageMaker HyperPod
################################################################################
variable "hyperpod_instance_groups" {
  description = "HyperPod のインスタンスグループ。instance_type は ml.* で指定する"
  type = list(object({
    name                  = string
    instance_type         = string
    instance_count        = number
    threads_per_core      = optional(number, 1)
    ebs_volume_size_in_gb = optional(number, 100)      # /opt/sagemaker にマウントされる追加ボリューム
    deep_health_checks    = optional(list(string), []) # 例: ["InstanceStress", "InstanceConnectivity"]（時間がかかる）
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
  description = "HyperPod 依存コンポーネントの Helm チャート（aws/sagemaker-hyperpod-cli の helm_chart/HyperPodHelmChart）のローカルパス。modules/hyperpod/scripts/fetch-helm-chart.sh で取得する"
  type        = string
  default     = "../../.cache/sagemaker-hyperpod-cli/helm_chart/HyperPodHelmChart"
}
