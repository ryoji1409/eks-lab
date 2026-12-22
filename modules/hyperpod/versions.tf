terraform {
  required_version = ">= 1.10.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = ">= 6.0"
    }
    helm = {
      source  = "hashicorp/helm"
      version = ">= 3.0"
    }
    # SageMaker HyperPod クラスターは AWS Cloud Control API（awscc）のリソースで作る
    awscc = {
      source  = "hashicorp/awscc"
      version = ">= 1.67"
    }
  }
}
