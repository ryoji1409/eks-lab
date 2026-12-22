terraform {
  required_version = ">= 1.10.0" # OpenTofu

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = ">= 6.0"
    }
    helm = {
      source  = "hashicorp/helm"
      version = ">= 3.0"
    }
    kubectl = {
      source  = "alekc/kubectl"
      version = ">= 2.0"
    }
    # SageMaker HyperPod（enable_hyperpod = true のとき）は AWS Cloud Control API（awscc）のリソースで作る
    awscc = {
      source  = "hashicorp/awscc"
      version = ">= 1.67"
    }
  }

  # 複数人・複数端末で使う場合はリモート state を推奨（OpenTofu 1.10+ は S3 ネイティブロック対応）
  # backend "s3" {
  #   bucket       = "my-tfstate-bucket"
  #   key          = "eks-lab/eks-private/terraform.tfstate"
  #   region       = "ap-northeast-1"
  #   use_lockfile = true
  #   encrypt      = true
  # }
}
