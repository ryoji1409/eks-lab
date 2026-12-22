################################################################################
# 変数の組み合わせのチェック（plan の時点でエラーにする）
################################################################################
resource "terraform_data" "network_mode_check" {
  lifecycle {
    # 小さい VPC モードとカスタムネットワーキングは、どちらもセカンダリ CIDR を使うため同時には使わない
    precondition {
      condition     = !(local.small_vpc && var.enable_custom_networking)
      error_message = "nonroutable_cidr（小さい VPC モード）と enable_custom_networking は同時に指定できません。小さい VPC モードではノード自体が nonroutable_cidr にあるため、カスタムネットワーキングは不要です。"
    }

    # パブリックエンドポイントを開けるなら、許可する IP を必ず絞る（空だと 0.0.0.0/0 と同じ扱いになりうる）
    precondition {
      condition     = !var.endpoint_public_access || length(var.endpoint_public_access_cidrs) > 0
      error_message = "endpoint_public_access = true のときは endpoint_public_access_cidrs に 1 つ以上の CIDR を指定してください（例: 自宅のグローバル IP/32）。"
    }
  }
}
