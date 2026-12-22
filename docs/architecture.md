# アーキテクチャ

## EKS のみ（`envs/eks`）

![EKS のみ](architecture-eks.svg)

## EKS + GPU（`envs/eks-gpu`）

![EKS + GPU](architecture-gpu.svg)

## EKS + カスタムネットワーキング（`envs/eks-custom-networking`）

![EKS + カスタムネットワーキング](architecture-custom-networking.svg)

## EKS + SageMaker HyperPod（`envs/eks-hyperpod`）

![EKS + SageMaker HyperPod](architecture-hyperpod.svg)

## 小さい VPC（`envs/eks-small-vpc`）

![小さい VPC](architecture-small-vpc.svg)

## EKS + SageMaker HyperPod + カスタムネットワーキング（構想のみ）

![EKS + SageMaker HyperPod + カスタムネットワーキング](architecture-hyperpod-custom-networking.svg)

> この組み合わせの `envs` はまだありません。HyperPod のドキュメントには VPC CNI のカスタムネットワーキング
> （ENIConfig）への言及がなく、HyperPod ノードの Pod が Pod subnet から IP を受け取れるかは未検証です。
> HyperPod で 100.64 を使うなら、HyperPod のサブネット自体を 100.64 に置く方法が確実です
> （[ネットワークの考え方](network.md#ネットワークの考え方vpc-cni-と-ip-アドレスの設計)を参照）。

## 閉域構成（`envs/eks-private`）

![閉域構成](architecture-private.svg)

インターネットへの経路（IGW・NAT）を持たない構成です。
[EKS のプライベートクラスター](https://docs.aws.amazon.com/eks/latest/userguide/private-clusters.html) として公式にサポートされています。
ノード・Pod は小さい VPC と同じく 100.64.0.0/16 に置きます。詳しくは「[閉域構成の使い方](private.md#閉域構成の使い方envseks-private)」を参照してください。
Argo CD（`enable_argocd = true`）は GitHub を直接見ず、GitHub Actions が ECR に push したマニフェスト（OCI）を取ります
（「[Argo CD で GitOps をする](private.md#argo-cd-で-gitops-をするgithub-を直接見ない)」を参照）。

## 閉域構成 + SageMaker HyperPod（`envs/eks-private`、`enable_hyperpod = true`）

![閉域構成 + SageMaker HyperPod](architecture-private-hyperpod.svg)

**HyperPod は EKS と同じ VPC に置きます。** HyperPod のインスタンス自体は SageMaker のサービスアカウントで動きますが、
ENI は `vpc_config` で指定したこの VPC のサブネットに作られ、EKS のノードとして参加します。
AWS のドキュメントには別 VPC（ピアリングや Transit Gateway）の構成は書かれておらず、EFA の通信は VPC をまたげません。

AWS の参考実装（[awsome-distributed-ai の hyperpod-eks-tf](https://github.com/awslabs/awsome-distributed-ai/tree/main/architectures/sagemaker-hyperpod-eks/terraform-modules/hyperpod-eks-tf)）と同じく、
HyperPod 専用のサブネットを分けています。

| 項目 | 内容 | 理由 |
|---|---|---|
| HyperPod 専用サブネット | ノードと同じセカンダリ CIDR の後ろ側 `100.64.192.0/19`（約 8,000 IP）を、1 つの AZ に作る | GPU インスタンスは 1 台で多くの IP を使う（P5 は 1 台 81 個）。サブネットの大きさは後から変えられない |
| AZ | 1 つ（`hyperpod_subnet_az_index`、既定は 3 番目の AZ） | HyperPod は既定でクラスターのインスタンスを 1 つの AZ に置く。EFA は AZ をまたげない |
| セキュリティグループ | クラスター SG + ノード SG + EFA 用（SG 内の全通信を許可する自己参照） | EFA の要件 |
| 追加の VPC エンドポイント | logs / monitoring | 参考実装の閉域構成で作っているもの |

ライフサイクルスクリプトは S3 から取るので、HyperPod のサブネットもノードと同じルートテーブル（S3 ゲートウェイエンドポイントの経路あり）に関連付けています。

`envs/eks-hyperpod` は、検証用に 1 台だけなので、EKS ノードと同じ Private subnet（/20）を使っています。

- **コントロールプレーン**は AWS 管理アカウントの VPC で動作し、各 AZ の Intra subnet（/28）に作られる
  X-ENI 経由でノードと通信します（ノード → API server、API server → kubelet の `logs` / `exec` / webhook）。
- **システムノード**（マネージドノードグループ、Graviton・Spot、2 台）には Karpenter controller・CoreDNS・AWS Load Balancer Controller だけを載せます。
- **アプリ用ノード**は Karpenter が Pod の要求に応じて起動し、不要になれば削除します（Spot 優先、Graviton / x86 の安い方）。
- **GPU ノード**は GPU を要求する Pod が来たときだけ起動します（0 台から）。taint を付けているので GPU 以外の Pod は載りません。
- **外向き通信**は既定で fck-nat（OSS の NAT インスタンス）経由です。閉域構成には外向きの経路がありません。
- **ELB** は Service（type: LoadBalancer）や Ingress を作成したときに、AWS Load Balancer Controller が作ります。
  internet-facing は Public subnet、internal はプライベート側（小さい VPC ではルーティング可能な /24）に作られます。
- **S3 宛ての通信**（ECR のイメージ本体を含む）は S3 ゲートウェイエンドポイント経由で、NAT を通りません。
- **VPC フローログ**と **DNS クエリログ**は S3 に保存します（7 日で削除）。
- **DNS** は VPC の Route 53 Resolver に **DNS Firewall** を付け、DNS トンネリングと DGA を止めます。閉域構成では許可リスト方式にします。
- **カスタムネットワーキング**では、ノードは Private subnet（10.0.x.x）、Pod は Pod subnet（100.64.x.x）から IP を受け取ります。
  ノードと同じ AZ の ENIConfig を見て、Pod 用 ENI をその AZ の Pod subnet に作ります。
- **HyperPod** のインスタンスは SageMaker のサービスアカウントで動き、ENI だけがこの VPC の Private subnet に入って
  EKS のノードとして参加します。サブネットは渡した中から HyperPod が選びます（図では AZ d）。

## Karpenter の動き

```mermaid
sequenceDiagram
    autonumber
    participant P as Pod (Pending)
    participant K as Karpenter controller<br/>(システムノード上)
    participant EC2 as Amazon EC2
    participant EB as EventBridge
    participant Q as SQS 中断キュー

    P->>K: スケジュールできない Pod を検知
    K->>EC2: NodePool の条件に合う最安のインスタンスを起動<br/>(Spot 優先)
    EC2-->>K: ノード参加 (アクセスエントリでノードロールを認証)
    K->>P: Pod がノードにスケジュールされる
    Note over K: 空き・低使用率ノードは統合 (consolidation)
    EC2->>EB: Spot 中断通知 (2 分前)
    EB->>Q: イベントを転送
    K->>Q: ポーリング
    K->>EC2: 代替ノードを起動し、対象ノードを drain・終了
```

[← README に戻る](../README.md)
