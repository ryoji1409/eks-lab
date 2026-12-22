variable "region" {
  description = "証跡（トレイル）とログ用バケットを作るリージョン。証跡は全リージョンのイベントを記録する"
  type        = string
  default     = "ap-northeast-1"
}

variable "trail_name" {
  description = "CloudTrail の証跡の名前"
  type        = string
  default     = "account-trail"
}

variable "log_retention_days" {
  description = "CloudTrail のログを S3 に残す日数。事故の調査は後から始まることが多いので、ほかのログより長めにする"
  type        = number
  default     = 365

  validation {
    condition     = var.log_retention_days >= 1
    error_message = "1 以上を指定してください。"
  }
}

variable "tags" {
  description = "すべてのリソースに付けるタグ"
  type        = map(string)
  default = {
    Project   = "eks-lab"
    ManagedBy = "opentofu"
  }
}
