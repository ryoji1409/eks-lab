provider "aws" {
  region = var.region

  default_tags {
    tags = local.tags
  }
}

provider "awscc" {
  region = var.region
}

# Helm / kubectl は aws eks get-token で認証する（実行端末に AWS CLI が必要）。
# tofu を実行する IAM プリンシパルは cluster_admin_principal_arns に含めること。
#
# API エンドポイントがプライベートのみ（endpoint_public_access = false）のときは、VPC の外から直接は届かない。
# SSM のポートフォワードで手元の 127.0.0.1:8443 を API エンドポイントにつなぎ、
# kube_api_server_override = "https://127.0.0.1:8443" で tofu を実行する（docs/private.md を参照）。
# 証明書はエンドポイントのホスト名で発行されているので、tls_server_name で検証先の名前を合わせる。
locals {
  kube_host            = coalesce(var.kube_api_server_override, module.platform.cluster_endpoint)
  kube_tls_server_name = var.kube_api_server_override != null ? trimprefix(module.platform.cluster_endpoint, "https://") : null
}

provider "helm" {
  kubernetes = {
    host                   = local.kube_host
    tls_server_name        = local.kube_tls_server_name
    cluster_ca_certificate = base64decode(module.platform.cluster_certificate_authority_data)
    exec = {
      api_version = "client.authentication.k8s.io/v1beta1"
      command     = "aws"
      args        = ["eks", "get-token", "--cluster-name", module.platform.cluster_name, "--region", var.region]
    }
  }
}

provider "kubectl" {
  host                   = local.kube_host
  tls_server_name        = local.kube_tls_server_name
  cluster_ca_certificate = base64decode(module.platform.cluster_certificate_authority_data)
  load_config_file       = false
  exec {
    api_version = "client.authentication.k8s.io/v1beta1"
    command     = "aws"
    args        = ["eks", "get-token", "--cluster-name", module.platform.cluster_name, "--region", var.region]
  }
}
