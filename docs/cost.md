# コストパフォーマンスのための選択

| 項目 | この構成 | 理由 / BPG との関係 |
|---|---|---|
| NAT | **fck-nat**（t4g.nano 1 台） | NAT Gateway は約 $45/月 + $0.062/GB。fck-nat は数ドル/月。BPG は「AZ ごとに NAT Gateway」だが検証ではコスト優先。`nat_type` で切り替え可 |
| システムノード | **Graviton（t4g.medium 等）・Spot・2 台** | x86 On-Demand より大幅に安い。Spot の確保率を上げるためインスタンスタイプを複数指定 |
| アプリ用ノード | **Karpenter・Spot 優先・arm64 / amd64** | 必要な分だけ、その時点で安いタイプを起動。空けば 1 分で削除 |
| GPU ノード | **Karpenter・Spot 優先・0 台から** | GPU は高いので「使うときだけ」。空になって 5 分で削除。`gpu_limit` で同時台数の上限を設定 |
| コントロールプレーンログ | **audit / authenticator のみ・7 日** | api / controllerManager / scheduler は量が多い。BPG の監査ログ推奨は満たす |
| Kubernetes | **最新（1.37）** | 古いバージョンは延長サポート料金（コントロールプレーン料金が約 6 倍）がかかる |

`modules/eks-platform/variables.tf` の既定値を、各環境の `main.tf` の `module "platform"` で上書きすれば、BPG 寄りの構成にも変えられます。

## 費用の目安（東京リージョン、概算）

> 価格は変わるため、正確には [AWS Pricing Calculator](https://calculator.aws/) で確認してください。

| 項目 | 1 時間あたり | 備考 |
|---|---|---|
| EKS コントロールプレーン | $0.10 | 固定。止める手段は削除のみ |
| システムノード ×2（t4g.medium Spot） | 約 $0.03〜0.04 | Spot 価格は変動 |
| fck-nat（t4g.nano + パブリック IPv4） | 約 $0.01 | NAT Gateway なら約 $0.067 + 転送料 |
| EBS・KMS・CloudWatch Logs | 約 $0.01 | |
| VPC フローログ・DNS クエリログ（S3）・S3 ゲートウェイエンドポイント | ほぼ $0 | ログは量に比例（検証の通信量ならごくわずか）。エンドポイントは無料 |
| DNS Firewall | ほぼ $0 | 問い合わせ数に応じた従量。検証の量ならごくわずか |
| CloudTrail（`envs/account-baseline`） | ほぼ $0 | 管理イベントの最初の証跡は無料。S3 の保存料のみ（EKS を消しても残す想定） |
| **合計（EKS のみ、アイドル時）** | **約 $0.15（約 $110/月）** | Karpenter ノードを起動すればその分追加 |

閉域構成（`envs/eks-private`）は fck-nat の代わりに、インターフェイスエンドポイント 11 個 × 1 AZ（約 $0.15/時、約 $110/月）が加わります。3 AZ に置くとその 3 倍です。

GPU は起動している間だけ課金されます。Spot 価格は次のコマンドで確認できます。

```sh
aws ec2 describe-spot-price-history --region ap-northeast-1 \
  --instance-types g4dn.xlarge g5.xlarge g6.xlarge \
  --product-descriptions "Linux/UNIX" --start-time "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
  --query 'SpotPriceHistory[].[InstanceType,AvailabilityZone,SpotPrice]' --output table
```

**使わないときは `tofu destroy`** が最も効きます。作り直しは 20 分程度です。

[← README に戻る](../README.md)
