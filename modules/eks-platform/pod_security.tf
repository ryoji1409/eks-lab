################################################################################
# Pod Security Standards（Kubernetes 標準の Pod Security Admission）
#
# namespace にラベルを付けると、その namespace で作る Pod の設定を API サーバーが検査する。
#   enforce : 違反する Pod を作らせない
#   warn    : 作れるが、kubectl に警告を出す
#   audit   : 作れるが、監査ログ（コントロールプレーンログの audit）に記録する
#
# レベル:
#   privileged : 制限なし
#   baseline   : 特権コンテナ・hostNetwork・hostPath などノードを乗っ取れる設定を禁止
#   restricted : さらに root での実行禁止・capabilities の削除などを必須にする
#
# 既定は「enforce = baseline、warn / audit = restricted」。
# 普通のイメージ（root で動く nginx など）は動き、restricted に足りない点は警告で分かる。
#
# kube-system は対象にしない（aws-node・kube-proxy など特権が必要な Pod が動くため）。
# EKS は API サーバーの起動オプションを変えられないので、クラスター全体の既定値は設定できない。
# 新しく作る namespace には、自分でラベルを付ける（docs/security.md の「Pod Security Standards」を参照）。
################################################################################
locals {
  pod_security_labels = {
    "pod-security.kubernetes.io/enforce"         = var.pod_security_enforce
    "pod-security.kubernetes.io/enforce-version" = "latest"
    "pod-security.kubernetes.io/warn"            = var.pod_security_warn
    "pod-security.kubernetes.io/warn-version"    = "latest"
    "pod-security.kubernetes.io/audit"           = var.pod_security_warn
    "pod-security.kubernetes.io/audit-version"   = "latest"
  }
}

# 既存の namespace（default など）にラベルだけを付ける。
#   server_side_apply : ラベルのフィールドだけを OpenTofu の持ち物にする（ほかの設定は触らない）
#   apply_only        : destroy で namespace を消さない（default は消せない。中身ごと消える事故も防ぐ）
resource "kubectl_manifest" "pod_security_namespace" {
  for_each = toset(var.pod_security_namespaces)

  yaml_body = yamlencode({
    apiVersion = "v1"
    kind       = "Namespace"
    metadata = {
      name   = each.value
      labels = local.pod_security_labels
    }
  })

  server_side_apply = true
  field_manager     = "opentofu-pod-security"
  force_conflicts   = true
  apply_only        = true

  depends_on = [module.eks]
}
