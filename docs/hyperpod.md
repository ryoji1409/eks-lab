# SageMaker HyperPod（`envs/eks-hyperpod`）

HyperPod（EKS オーケストレーション）は、既存の EKS クラスターに SageMaker 管理の GPU ノード群（`ml.*` インスタンス）を
つなぐ仕組みです。故障ノードの自動検知・交換や、大規模分散学習向けの機能があります。

```mermaid
flowchart TB
    subgraph tofu["OpenTofu（modules/hyperpod）"]
        S3["1. S3<br/>ライフサイクルスクリプト<br/>lifecycle/on_create.sh"]
        IAM["2. IAM 実行ロール<br/>sagemaker.amazonaws.com"]
        H["3. Helm: hyperpod-dependencies<br/>ヘルスモニタリング / 自動再開<br/>NVIDIA device plugin / Training Operator"]
        HP["4. awscc_sagemaker_cluster<br/>orchestrator: EKS"]
    end
    EKS["EKS クラスター<br/>（modules/eks-platform）"]
    ML["ml.g5.xlarge など<br/>HyperPod ノード"]
    S3 --> HP
    IAM --> HP
    H --> HP
    EKS --> H
    HP -- ノードを起動し EKS に参加 --> ML
    ML -. ENI .-> EKS
```

## 事前準備

1. **Service Quotas** で HyperPod のインスタンス上限を緩和します（新規アカウントは 0 のことが多い）。
   「SageMaker」の **`ml.g5.xlarge for cluster usage`** を 1 以上に（使うインスタンスタイプごとに別のクォータです）。
2. **Helm チャートを取得**します。HyperPod の依存コンポーネントは Helm リポジトリではなく GitHub で配布されています。

```sh
cd envs/eks-hyperpod
../../modules/hyperpod/scripts/fetch-helm-chart.sh   # .cache/sagemaker-hyperpod-cli に固定リビジョンで clone
cp terraform.tfvars.example terraform.tfvars
tofu init && tofu apply             # HyperPod ノードの起動までさらに 10〜20 分
```

## 確認

```sh
kubectl get nodes -L sagemaker.amazonaws.com/compute-type,node.kubernetes.io/instance-type
aws sagemaker list-cluster-nodes --cluster-name "$(tofu output -raw hyperpod_cluster_name)"
```

## Karpenter + GPU インスタンス（`envs/eks-gpu`）との比較

| | Karpenter + GPU インスタンス | SageMaker HyperPod |
|---|---|---|
| 向いている用途 | 単発の学習・推論、検証 | 数十〜数百 GPU の長時間分散学習 |
| コスト | Spot・0 台からで最小限 | `ml.*` 料金。`instance_count` の台数が常時起動 |
| 運用 | ノード障害時は Karpenter が作り直す | ヘルスチェックと自動復旧を SageMaker が担う |
| 依存 | EC2（基盤レイヤー） | SageMaker（AWS 固有の上位サービス） |

## 注意

- **HyperPod ノードは `instance_count` の台数が常に起動して課金されます**。使い終わったら `tofu destroy`
- ライフサイクルスクリプトは検証用の最小構成（ログ出力のみ）です。本格的には AWS のサンプル
  （containerd のデータを `/opt/sagemaker` の追加ボリュームへ移すなど）を参考にしてください
- 実行ロールの権限は AWS 管理ポリシー中心の簡略版です。最小権限化は
  [awsome-distributed-ai の Terraform モジュール](https://github.com/awslabs/awsome-distributed-ai/tree/main/architectures/sagemaker-hyperpod-eks/terraform-modules) を参照
- HyperPod の依存コンポーネントに amd64 のみのイメージがある場合に備え、この環境では Karpenter の汎用ノードを x86 に限定しています
- HyperPod の部分は `modules/hyperpod` にあり、閉域構成（`envs/eks-private`）からも使っています。
  以前の `envs/eks-hyperpod/hyperpod.tf` で作った state は、`main.tf` の `moved` ブロックでそのまま引き継がれます

[← README に戻る](../README.md)
