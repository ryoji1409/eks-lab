variable "cluster_name" {
  description = "EKS クラスター名。HyperPod クラスター名は <これ>-hyperpod になる"
  type        = string
}

variable "cluster_arn" {
  description = "EKS クラスターの ARN（HyperPod のオーケストレーター）"
  type        = string
}

variable "cluster_ready" {
  description = "EKS 側の準備（ノード・CoreDNS・Karpenter）の完了を示す値。Helm チャートはこれができてから入れる"
  type        = string
}

variable "region" {
  description = "AWS リージョン（HyperPod の Helm チャートのイメージの選択に使う）"
  type        = string
}

variable "subnet_ids" {
  description = "HyperPod ノードの ENI を作るサブネット"
  type        = list(string)
}

variable "security_group_ids" {
  description = "HyperPod ノードの ENI に付けるセキュリティグループ（最低限クラスター SG とノード SG）"
  type        = list(string)
}

variable "instance_groups" {
  description = "HyperPod のインスタンスグループ。instance_type は ml.* で指定する"
  type = list(object({
    name                  = string
    instance_type         = string
    instance_count        = number
    threads_per_core      = optional(number, 1)
    ebs_volume_size_in_gb = optional(number, 100)      # /opt/sagemaker にマウントされる追加ボリューム
    deep_health_checks    = optional(list(string), []) # 例: ["InstanceStress", "InstanceConnectivity"]（時間がかかる）
  }))
}

variable "node_recovery" {
  description = "Automatic: 故障ノードを自動で交換 / None: 交換しない"
  type        = string
  default     = "Automatic"
}

variable "helm_chart_path" {
  description = "HyperPod 依存コンポーネントの Helm チャート（aws/sagemaker-hyperpod-cli の helm_chart/HyperPodHelmChart）のローカルパス。scripts/fetch-helm-chart.sh で取得する"
  type        = string
}

variable "additional_execution_role_policy_arns" {
  description = "HyperPod 実行ロールに追加で付ける IAM ポリシー（名前 => ARN）"
  type        = map(string)
  default     = {}
}

variable "tags" {
  description = "HyperPod クラスター（awscc）に付けるタグ"
  type        = map(string)
  default     = {}
}
