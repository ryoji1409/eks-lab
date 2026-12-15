# eks-lab

OpenTofu で Amazon EKS を構築・運用する検証用リポジトリです。

- **目的**: EKS の構築・運用の練習と、コストパフォーマンスのよい構成の検証
- **準拠**: [Amazon EKS ベストプラクティスガイド](https://docs.aws.amazon.com/ja_jp/eks/latest/best-practices/)（BPG）。コスト優先で外した点は明記

## 構成は 5 つ

| 環境 | ディレクトリ | 内容 |
|---|---|---|
| EKS のみ | `envs/eks` | VPC + EKS 1.37 + システムノード + Karpenter（汎用 NodePool） |
| EKS + GPU | `envs/eks-gpu` | 上記 + GPU NodePool（Karpenter）+ NVIDIA device plugin |
| EKS + カスタムネットワーキング | `envs/eks-custom-networking` | Pod の IP を 100.64.0.0/16（セカンダリ CIDR）から割り当てる |
| EKS + SageMaker HyperPod | `envs/eks-hyperpod` | EKS に HyperPod の ml.* GPU インスタンス群をつなぐ |
| 小さい VPC | `envs/eks-small-vpc` | オンプレミスからルーティングできる CIDR が /24 しか無い場合。ノード・Pod を 100.64.0.0/16 に置く |

共通部分は `modules/eks-platform` にまとめ、各環境はそれを呼び出すだけです。state も環境ごとに別々です。

```
.
├── modules/eks-platform/        # VPC, NAT, EKS, システムノード, Karpenter
│   ├── vpc.tf  nat.tf  eks.tf  system_nodes.tf  karpenter.tf
│   ├── custom_networking.tf     # enable_custom_networking = true のときだけ作られる
│   ├── security.tf              # VPC フローログ, S3 ゲートウェイエンドポイント
│   ├── small_vpc.tf             # nonroutable_cidr を指定したときだけ作られる
│   └── variables.tf             # 細かい調整項目はここ（既定値はコスト優先）
├── envs/
│   ├── eks/                     # EKS のみ
│   ├── eks-gpu/                 # + gpu.tf
│   ├── eks-custom-networking/   # main.tf で enable_custom_networking = true
│   ├── eks-hyperpod/            # + hyperpod.tf, lifecycle/, scripts/
│   └── eks-small-vpc/           # main.tf で vpc_cidr = /24, nonroutable_cidr = 100.64.0.0/16
│       └── tests/               # 各環境にモックで plan するテスト
└── docs/                        # 構成図
```

## アーキテクチャ

### EKS のみ（`envs/eks`）

![EKS のみ](docs/architecture-eks.svg)

### EKS + GPU（`envs/eks-gpu`）

![EKS + GPU](docs/architecture-gpu.svg)

### EKS + カスタムネットワーキング（`envs/eks-custom-networking`）

![EKS + カスタムネットワーキング](docs/architecture-custom-networking.svg)

### EKS + SageMaker HyperPod（`envs/eks-hyperpod`）

![EKS + SageMaker HyperPod](docs/architecture-hyperpod.svg)

### 小さい VPC（`envs/eks-small-vpc`）

![小さい VPC](docs/architecture-small-vpc.svg)

### EKS + SageMaker HyperPod + カスタムネットワーキング（構想のみ）

![EKS + SageMaker HyperPod + カスタムネットワーキング](docs/architecture-hyperpod-custom-networking.svg)

> この組み合わせの `envs` はまだありません。HyperPod のドキュメントには VPC CNI のカスタムネットワーキング
> （ENIConfig）への言及がなく、HyperPod ノードの Pod が Pod subnet から IP を受け取れるかは未検証です。

### 完全プライベート（構想のみ）

![EKS 完全プライベート](docs/architecture-private.svg)

インターネットへの経路（IGW・NAT）を持たない構成です。
[EKS のプライベートクラスター](https://docs.aws.amazon.com/eks/latest/userguide/private-clusters.html) として公式にサポートされています。
`envs` はまだありません。今の構成から変わる点は次のとおりです。

| 項目 | 今の構成 | 完全プライベート |
|---|---|---|
| API エンドポイント | パブリック（IP 制限）+ プライベート | プライベートのみ |
| kubectl / tofu の実行場所 | 手元の PC | VPC 内（SSM で入る踏み台、Client VPN、VPC 内の CI ランナーなど） |
| AWS API への通信 | NAT 経由 | VPC エンドポイント（ec2 / ecr.api / ecr.dkr / sts / eks / eks-auth / ssm / ssmmessages / sqs、S3 はゲートウェイ型） |
| コンテナイメージ | ECR Public・Docker Hub などから直接 | ECR（プライベート）。pull through cache か、事前にコピー |
| Karpenter | 既定の設定 | `settings.isolatedVPC = true`。IAM API のエンドポイントが無いため、EC2NodeClass は `role` ではなく事前に作った `instanceProfile` を指定 |
| ELB | インターネット向けも作れる | internal のみ |
| 費用 | fck-nat 約 $5/月 | インターフェイスエンドポイント 9 種 × 3 AZ で約 $280/月（1 AZ に絞れば約 $90/月） |

外向きの通信を完全に止められるのでセキュリティは高くなりますが、費用と手間が大きく増えます。
コストパフォーマンスを重視するこのラボでは、既定の構成（fck-nat + S3 ゲートウェイエンドポイント）にしています。

### 完全プライベート + SageMaker HyperPod（構想のみ）

![EKS 完全プライベート + SageMaker HyperPod](docs/architecture-private-hyperpod.svg)

**HyperPod は EKS と同じ VPC に置きます。** HyperPod のインスタンス自体は SageMaker のサービスアカウントで動きますが、
ENI は `vpc_config` で指定したこの VPC のサブネットに作られ、EKS のノードとして参加します。
AWS のドキュメントには別 VPC（ピアリングや Transit Gateway）の構成は書かれておらず、EFA の通信は VPC をまたげません。

AWS の参考実装（[awsome-distributed-ai の hyperpod-eks-tf](https://github.com/awslabs/awsome-distributed-ai/tree/main/architectures/sagemaker-hyperpod-eks/terraform-modules/hyperpod-eks-tf)）と同じく、
この図では HyperPod 専用のサブネットを分けています。

| 項目 | 内容 | 理由 |
|---|---|---|
| HyperPod 専用サブネット | 同じ VPC にセカンダリ CIDR（10.1.0.0/16）を追加し、1 つの AZ に大きなサブネットを作る | GPU インスタンスは 1 台で多くの IP を使う（P5 は 1 台 81 個）。サブネットの大きさは後から変えられない |
| AZ | 1 つ | HyperPod は既定でクラスターのインスタンスを 1 つの AZ に置く。EFA は AZ をまたげない |
| セキュリティグループ | SG 内の全通信を許可（自己参照） | EFA の要件 |
| 追加の VPC エンドポイント | logs / monitoring / ec2messages | 参考実装の閉域構成で作っているもの |

ライフサイクルスクリプトは S3 から取るので、S3 ゲートウェイエンドポイントが必須です。

今の `envs/eks-hyperpod` は、検証用に 1 台だけなので、EKS ノードと同じ Private subnet（/20）を使っています。

- **コントロールプレーン**は AWS 管理アカウントの VPC で動作し、各 AZ の Intra subnet（/28）に作られる
  X-ENI 経由でノードと通信します（ノード → API server、API server → kubelet の `logs` / `exec` / webhook）。
- **システムノード**（マネージドノードグループ、Graviton・Spot、2 台）には Karpenter controller と CoreDNS だけを載せます。
- **アプリ用ノード**は Karpenter が Pod の要求に応じて起動し、不要になれば削除します（Spot 優先、Graviton / x86 の安い方）。
- **GPU ノード**は GPU を要求する Pod が来たときだけ起動します（0 台から）。taint を付けているので GPU 以外の Pod は載りません。
- **外向き通信**は既定で fck-nat（OSS の NAT インスタンス）経由です。
- **ELB** は Service（type: LoadBalancer）や Ingress を作成したときに Public subnet に作られます。
- **S3 宛ての通信**（ECR のイメージ本体を含む）は S3 ゲートウェイエンドポイント経由で、NAT を通りません。
- **VPC フローログ**は S3 に保存します（7 日で削除）。
- **カスタムネットワーキング**では、ノードは Private subnet（10.0.x.x）、Pod は Pod subnet（100.64.x.x）から IP を受け取ります。
  ノードと同じ AZ の ENIConfig を見て、Pod 用 ENI をその AZ の Pod subnet に作ります。
- **HyperPod** のインスタンスは SageMaker のサービスアカウントで動き、ENI だけがこの VPC の Private subnet に入って
  EKS のノードとして参加します。サブネットは渡した中から HyperPod が選びます（図では AZ d）。

### Karpenter の動き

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

## コストパフォーマンスのための選択

| 項目 | この構成 | 理由 / BPG との関係 |
|---|---|---|
| NAT | **fck-nat**（t4g.nano 1 台） | NAT Gateway は約 $45/月 + $0.062/GB。fck-nat は数ドル/月。BPG は「AZ ごとに NAT Gateway」だが検証ではコスト優先。`nat_type` で切り替え可 |
| システムノード | **Graviton（t4g.medium 等）・Spot・2 台** | x86 On-Demand より大幅に安い。Spot の確保率を上げるためインスタンスタイプを複数指定 |
| アプリ用ノード | **Karpenter・Spot 優先・arm64 / amd64** | 必要な分だけ、その時点で安いタイプを起動。空けば 1 分で削除 |
| GPU ノード | **Karpenter・Spot 優先・0 台から** | GPU は高いので「使うときだけ」。空になって 5 分で削除。`gpu_limit` で同時台数の上限を設定 |
| コントロールプレーンログ | **audit / authenticator のみ・7 日** | api / controllerManager / scheduler は量が多い。BPG の監査ログ推奨は満たす |
| Kubernetes | **最新（1.37）** | 古いバージョンは延長サポート料金（コントロールプレーン料金が約 6 倍）がかかる |

`modules/eks-platform/variables.tf` の既定値を、各環境の `main.tf` の `module "platform"` で上書きすれば、BPG 寄りの構成にも変えられます。

### 費用の目安（東京リージョン、概算）

> 価格は変わるため、正確には [AWS Pricing Calculator](https://calculator.aws/) で確認してください。

| 項目 | 1 時間あたり | 備考 |
|---|---|---|
| EKS コントロールプレーン | $0.10 | 固定。止める手段は削除のみ |
| システムノード ×2（t4g.medium Spot） | 約 $0.03〜0.04 | Spot 価格は変動 |
| fck-nat（t4g.nano + パブリック IPv4） | 約 $0.01 | NAT Gateway なら約 $0.067 + 転送料 |
| EBS・KMS・CloudWatch Logs | 約 $0.01 | |
| VPC フローログ（S3）・S3 ゲートウェイエンドポイント | ほぼ $0 | フローログは量に比例（検証の通信量ならごくわずか）。エンドポイントは無料 |
| **合計（EKS のみ、アイドル時）** | **約 $0.15（約 $110/月）** | Karpenter ノードを起動すればその分追加 |

GPU は起動している間だけ課金されます。Spot 価格は次のコマンドで確認できます。

```sh
aws ec2 describe-spot-price-history --region ap-northeast-1 \
  --instance-types g4dn.xlarge g5.xlarge g6.xlarge \
  --product-descriptions "Linux/UNIX" --start-time "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
  --query 'SpotPriceHistory[].[InstanceType,AvailabilityZone,SpotPrice]' --output table
```

**使わないときは `tofu destroy`** が最も効きます。作り直しは 20 分程度です。

## セキュリティ

### 入っているもの

| 項目 | 設定 |
|---|---|
| ノードの置き場所 | プライベートサブネットのみ。パブリック IP は付かない |
| コントロールプレーンの ENI | 専用の /28 サブネット（intra）。インターネットへの経路なし |
| API エンドポイント | パブリック側は `endpoint_public_access_cidrs` の IP だけ。ノードはプライベート側を使う |
| デフォルト SG | VPC モジュールがルールを空にして無効化 |
| ノード SG | 受信はノード同士とコントロールプレーンからのみ |
| fck-nat | 受信は VPC 内からのみ。SSH は無効 |
| ノードへのログイン | SSH キーなし。SSM で入る |
| IMDS | IMDSv2・hop limit 1（Pod からノードの IAM 認証情報を取れない） |
| 認証・権限 | アクセスエントリのみ（作成者に自動で管理者権限を付けない）。Pod の権限は Pod Identity |
| 暗号化・監査 | Secrets を KMS で暗号化。監査ログを CloudWatch Logs に出力 |
| **NetworkPolicy** | VPC CNI の NetworkPolicy 機能を有効化（`enable_network_policy`） |
| **VPC フローログ** | VPC 内の通信を S3 に記録。7 日で削除（`enable_flow_logs`, `flow_log_retention_days`） |
| **S3 ゲートウェイエンドポイント** | S3 宛て（ECR のイメージ本体を含む）の通信を NAT を通さず AWS 内で済ませる（`enable_s3_gateway_endpoint`） |

下の 3 つは `modules/eks-platform/variables.tf` の変数でオン・オフできます（既定はすべてオン）。

### NetworkPolicy を試す

有効にしただけでは通信は制限されません。NetworkPolicy を作ったところから効きます。
まず「名前空間内の受信をすべて拒否」して、必要な通信だけ許可するのが基本です。

```sh
kubectl create namespace np-test
kubectl -n np-test run web --image=nginx --port=80 --expose
kubectl -n np-test run client --rm -it --image=busybox --restart=Never -- wget -qO- -T 3 web   # 成功する

kubectl -n np-test apply -f - <<'YAML'
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata:
  name: default-deny-ingress
spec:
  podSelector: {}
  policyTypes: ["Ingress"]
YAML

kubectl -n np-test run client --rm -it --image=busybox --restart=Never -- wget -qO- -T 3 web   # タイムアウトする
kubectl delete namespace np-test
```

### フローログを見る

10 分ほどまとめてから S3 に書かれます。

```sh
aws s3 ls "s3://$(tofu output -raw flow_log_bucket)/AWSLogs/" --recursive | tail
```

### 割り切っているところ

検証用としてコストと手間を優先し、次のものは入れていません。本番で使うなら検討してください。

| 項目 | 今の状態 | 本番での対策 |
|---|---|---|
| 外向きの通信 | ノードも fck-nat も、インターネットへは宛先を問わず出られる | AWS Network Firewall や、プロキシ（Squid など）で宛先を許可リスト化。NetworkPolicy の Egress ルールで Pod 単位に絞る |
| API エンドポイント | IP で絞っているがインターネットから見える | プライベートのみにして、VPN（Client VPN・WireGuard など）や SSM の踏み台から操作する。自宅の IP が変わったら `endpoint_public_access_cidrs` を直すこと |
| 実行時の脅威検知 | なし | OSS の Falco（または GuardDuty の EKS Runtime Monitoring） |
| NAT の冗長性 | fck-nat 1 台（1 AZ）。障害時は ASG が作り直すまで数分間外に出られない | `nat_type = "nat-gateway-per-az"` |
| VPC インターフェイスエンドポイント（ECR・STS など） | なし（NAT 経由） | 1 つあたり約 $10/月/AZ かかるため検証では省略。完全プライベートにするなら必要 |
| ログの保管 | フローログ 7 日、コントロールプレーンログ 7 日、監査ログは audit / authenticator のみ | 保管期間の延長、別アカウントへの集約 |
| HyperPod 実行ロール | AWS 管理ポリシー中心の簡略版 | 最小権限化（HyperPod の「注意」を参照） |

## 前提

- OpenTofu >= 1.10（`brew install opentofu`）
- AWS CLI と認証情報（`aws sts get-caller-identity` で確認）
- kubectl

AWS を初めて使う場合は、先に **AWS Budgets で月額の予算アラート**を設定しておくと安心です（例: $50 を超えたらメール通知）。

## 使い方

```sh
cd envs/eks            # ほかの構成なら envs/eks-gpu などに読み替え
cp terraform.tfvars.example terraform.tfvars
# endpoint_public_access_cidrs と cluster_admin_principal_arns を必ず編集
tofu init
tofu plan
tofu apply             # 20 分程度

$(tofu output -raw configure_kubectl)
kubectl get nodes
kubectl get nodepools,ec2nodeclasses
```

`cluster_admin_principal_arns` に tofu を実行するプリンシパルが入っていないと、
Helm / kubectl プロバイダーがクラスターにアクセスできず apply が失敗します。

### Karpenter の動作確認

```sh
kubectl create deployment inflate --image=public.ecr.aws/eks-distro/kubernetes/pause:3.10 --replicas=0
kubectl set resources deployment inflate --requests=cpu=1
kubectl scale deployment inflate --replicas=5
kubectl get nodeclaims -w             # Karpenter がノードを起動する
kubectl delete deployment inflate     # 1 分後に統合されノードが削除される
```

## GPU（`envs/eks-gpu`）

### 事前準備: GPU インスタンスの上限緩和

新しい AWS アカウントでは、GPU インスタンス（G 系）の vCPU 上限が 0 か、とても小さいことがあります。
その場合 Karpenter はノードを起動できません。先に **Service Quotas** で緩和申請してください（承認まで数時間〜数日）。

| クォータ | コード | 目安 |
|---|---|---|
| Running On-Demand G and VT instances | `L-DB2E81BA` | 8 vCPU（g4dn/g5/g6.xlarge × 2 台分） |
| All G and VT Spot Instance Requests | `L-3819A6DF` | 8 vCPU |

```sh
aws service-quotas get-service-quota --region ap-northeast-1 --service-code ec2 --quota-code L-DB2E81BA
aws service-quotas get-service-quota --region ap-northeast-1 --service-code ec2 --quota-code L-3819A6DF
```

### 仕組み

- **GPU NodePool**（`gpu.tf`）: g6（L4）/ g5（A10G）/ g4dn（T4）から、Spot 優先で安いものを Karpenter が選びます
- **AMI**: `al2023@latest` を指定すると、GPU インスタンスには NVIDIA ドライバ入りの AL2023 が自動で選ばれます
- **NVIDIA device plugin**（OSS）: GPU を `nvidia.com/gpu` リソースとして Kubernetes に公開します。
  ドライバは AMI に入っているので GPU Operator は不要です

### 動作確認

```sh
kubectl apply -f - <<'EOF'
apiVersion: v1
kind: Pod
metadata:
  name: gpu-test
spec:
  restartPolicy: Never
  tolerations:
    - key: nvidia.com/gpu
      operator: Exists
      effect: NoSchedule
  containers:
    - name: cuda
      image: nvcr.io/nvidia/cuda:12.6.3-base-ubuntu24.04
      command: ["nvidia-smi"]
      resources:
        limits:
          nvidia.com/gpu: 1
EOF
kubectl get nodeclaims -w     # GPU ノードが起動する（数分）
kubectl logs gpu-test         # nvidia-smi の出力
kubectl delete pod gpu-test   # 5 分後に GPU ノードが削除される
```

## カスタムネットワーキング（`envs/eks-custom-networking`）

[BPG: Custom Networking](https://docs.aws.amazon.com/eks/latest/best-practices/custom-networking.html) の、
VPC にセカンダリ CIDR（100.64.0.0/16）を追加して Pod 専用のサブネットを作る構成です。
通常の VPC CNI は Pod にノードと同じサブネットの IP を割り当てるため、Pod が増えると VPC の IP を使い切ります。
カスタムネットワーキングでは Pod だけを別の CIDR に逃がせます。

```mermaid
flowchart LR
    subgraph VPC["VPC"]
        subgraph P["10.0.0.0/16（プライマリ）"]
            N1["Private subnet /20 × 3<br/>ノードのプライマリ ENI"]
            I["Intra subnet /28 × 3<br/>コントロールプレーン X-ENI"]
        end
        subgraph S["100.64.0.0/16（セカンダリ）"]
            PS["Pod subnet /18 × 3<br/>Pod 用のセカンダリ ENI"]
        end
    end
    E["ENIConfig（AZ 名ごと）<br/>subnet: Pod subnet<br/>securityGroups: ノード SG"]
    C["VPC CNI<br/>AWS_VPC_K8S_CNI_CUSTOM_NETWORK_CFG=true<br/>ENI_CONFIG_LABEL_DEF=topology.kubernetes.io/zone"]
    C -- ノードの AZ ラベルで選ぶ --> E
    E -- ENI を作る --> PS
```

### OpenTofu として見どころ

| ポイント | 場所 |
|---|---|
| **機能フラグ**: `enable_custom_networking` が false なら `for_each = {}` で何も作らない | `modules/eks-platform/custom_networking.tf` |
| **作成順序**: ENIConfig → システムノード → CoreDNS の順に `depends_on` で並べる。ENIConfig より先にノードが起動すると、そのノードの Pod は通常のサブネットから IP を取ってしまう | `system_nodes.tf` |
| **暗黙の依存**: Pod サブネットの CIDR を `module.vpc.vpc_secondary_cidr_blocks` から計算し、セカンダリ CIDR の関連付けを待たせる | `custom_networking.tf` |
| **アドオン設定**: `configuration_values` に JSON で VPC CNI の環境変数を渡す | `eks.tf` |
| **Karpenter**: `reservedENIs: "1"` で、Pod に使えないプライマリ ENI を max-pods の計算から外す | `karpenter.tf` |

### 確認

```sh
kubectl get eniconfigs                         # AZ 名の ENIConfig が 3 つ
kubectl get pods -A -o wide                    # hostNetwork 以外の Pod の IP が 100.64.x.x
kubectl get nodes -o wide                      # ノードの IP は 10.0.x.x
```

### 注意

- プライマリ ENI を Pod に使わない分、**1 ノードあたりの最大 Pod 数が減ります**（例: t3.medium は 17 → 12）。
  多くの Pod を詰めたい場合は VPC CNI のプレフィックス委任（`ENABLE_PREFIX_DELEGATION`）と組み合わせます
- Pod から VPC 外への通信は、ノードのプライマリ IP（10.0.x.x）に SNAT されてから NAT へ出ます

## SageMaker HyperPod（`envs/eks-hyperpod`）

HyperPod（EKS オーケストレーション）は、既存の EKS クラスターに SageMaker 管理の GPU ノード群（`ml.*` インスタンス）を
つなぐ仕組みです。故障ノードの自動検知・交換や、大規模分散学習向けの機能があります。

```mermaid
flowchart TB
    subgraph tofu["OpenTofu（hyperpod.tf）"]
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

### 事前準備

1. **Service Quotas** で HyperPod のインスタンス上限を緩和します（新規アカウントは 0 のことが多い）。
   「SageMaker」の **`ml.g5.xlarge for cluster usage`** を 1 以上に（使うインスタンスタイプごとに別のクォータです）。
2. **Helm チャートを取得**します。HyperPod の依存コンポーネントは Helm リポジトリではなく GitHub で配布されています。

```sh
cd envs/eks-hyperpod
./scripts/fetch-helm-chart.sh      # .cache/sagemaker-hyperpod-cli に固定リビジョンで clone
cp terraform.tfvars.example terraform.tfvars
tofu init && tofu apply             # HyperPod ノードの起動までさらに 10〜20 分
```

### 確認

```sh
kubectl get nodes -L sagemaker.amazonaws.com/compute-type,node.kubernetes.io/instance-type
aws sagemaker list-cluster-nodes --cluster-name "$(tofu output -raw hyperpod_cluster_name)"
```

### Karpenter + GPU インスタンス（`envs/eks-gpu`）との比較

| | Karpenter + GPU インスタンス | SageMaker HyperPod |
|---|---|---|
| 向いている用途 | 単発の学習・推論、検証 | 数十〜数百 GPU の長時間分散学習 |
| コスト | Spot・0 台からで最小限 | `ml.*` 料金。`instance_count` の台数が常時起動 |
| 運用 | ノード障害時は Karpenter が作り直す | ヘルスチェックと自動復旧を SageMaker が担う |
| 依存 | EC2（基盤レイヤー） | SageMaker（AWS 固有の上位サービス） |

### 注意

- **HyperPod ノードは `instance_count` の台数が常に起動して課金されます**。使い終わったら `tofu destroy`
- ライフサイクルスクリプトは検証用の最小構成（ログ出力のみ）です。本格的には AWS のサンプル
  （containerd のデータを `/opt/sagemaker` の追加ボリュームへ移すなど）を参考にしてください
- 実行ロールの権限は AWS 管理ポリシー中心の簡略版です。最小権限化は
  [awsome-distributed-ai の Terraform モジュール](https://github.com/awslabs/awsome-distributed-ai/tree/main/architectures/sagemaker-hyperpod-eks/terraform-modules) を参照
- HyperPod の依存コンポーネントに amd64 のみのイメージがある場合に備え、この環境では Karpenter の汎用ノードを x86 に限定しています

## 小さい VPC（`envs/eks-small-vpc`）

IP 管理の都合で、オンプレミスや他の VPC からルーティングできる CIDR が /24 しかもらえない場合の構成です。
AWS のブログ [Addressing IPv4 address exhaustion in Amazon EKS clusters using private NAT gateways](https://aws.amazon.com/blogs/containers/addressing-ipv4-address-exhaustion-in-amazon-eks-clusters-using-private-nat-gateways/) と同じ考え方です。

- **/24（ルーティング可）** には、オンプレミスとやり取りするものだけを置く
- **ノード・Pod** は、オンプレミスからはルーティングしない 100.64.0.0/16（セカンダリ CIDR）の大きなサブネットに置く
- オンプレミス宛ての通信は **プライベート NAT Gateway** で /24 の IP に変換し、Transit Gateway 経由でオンプレミスへ出す

| サブネット | CIDR | 置くもの |
|---|---|---|
| Intra（ルーティング可） | 10.0.0.192/28 × 3 | コントロールプレーンの X-ENI |
| Routable（ルーティング可） | 10.0.0.0/26 × 3 | オンプレミス向け ELB（internal）、プライベート NAT Gateway（任意） |
| Node（非ルーティング） | 100.64.0.0/18 × 3 | ノードと Pod（1 AZ あたり約 1.6 万 IP） |
| Public（非ルーティング） | 100.64.192.0/24 × 3 | NAT（fck-nat / NAT Gateway）、インターネット向け ELB |

### カスタムネットワーキング（`envs/eks-custom-networking`）との違い

| | カスタムネットワーキング | 小さい VPC |
|---|---|---|
| ノードの IP | プライマリ CIDR | 100.64（非ルーティング） |
| Pod の IP | 100.64（ENIConfig で別サブネット） | ノードと同じサブネット |
| 設定の手間 | ENIConfig・VPC CNI の環境変数・ノードの起動順 | なし（通常の VPC CNI のまま） |
| ノード 1 台あたりの Pod 数 | プライマリ ENI を使えないので減る | 減らない |
| /24 から使う IP | ノード 1 台につき 1 個 | なし |
| HyperPod | 未検証 | そのまま使える（AWS の参考構成と同じ考え方） |

/24 からノードの IP も消費しないので、ノード数が増えても /24 は足りなくなりません。

### オンプレミスにつなぐ場合

Transit Gateway が既にある場合は、`terraform.tfvars` で次を指定します。

```hcl
enable_private_nat_gateway = true                              # 約 $45/月
onprem_cidrs               = ["10.0.0.0/8", "172.16.0.0/12"]
transit_gateway_id         = "tgw-0123456789abcdef0"
```

ノードのルートテーブルに「オンプレミス宛て → プライベート NAT Gateway」、
ルーティング可能なサブネットのルートテーブルに「オンプレミス宛て → Transit Gateway」の経路が作られます。
Transit Gateway 側（オンプレミスからの戻りの経路）は、この VPC の /24 だけを広報すれば足ります。

### 確認

```sh
kubectl get nodes -o wide          # INTERNAL-IP が 100.64.x.x
kubectl get pods -A -o wide        # Pod の IP も 100.64.x.x
tofu output routable_subnets       # オンプレミス向け ELB を置くサブネット
```

### 注意

- `nonroutable_cidr` と `enable_custom_networking` は同時に使えません（どちらもセカンダリ CIDR を使うため、plan でエラーにしています）
- オンプレミス向けの internal ELB は、サブネットのタグ（`kubernetes.io/role/internal-elb`）でルーティング可能なサブネットに作られます。
  ALB はサブネットが /27 以上必要なので、Routable subnet は /26 にしています
- プライベート NAT Gateway は検証用に 1 台（AZ a）です。本番では AZ ごとに置いてください
- 100.64.0.0/10 をオンプレミスで既に使っている場合は、198.19.0.0/16 など別の非ルーティング用の範囲を選びます

## テスト（モックで plan）

各環境の `tests/plan.tftest.hcl` は、AWS に接続せずにモックプロバイダーで plan を評価します。
変数の組み合わせ（`nat_type` など）や `for_each`・参照の誤りを認証情報なしで確認できます。

```sh
cd envs/eks-custom-networking
tofu init
tofu test
```

## 削除

Karpenter が起動したノードは OpenTofu の管理外です。先にワークロードと NodePool を消して、
ノードが無くなったことを確認してから destroy してください。

```sh
kubectl delete svc,ingress --all -A   # ELB が残ると VPC を削除できない
kubectl delete nodepool --all
kubectl get nodeclaims                # 空になるまで待つ
tofu destroy
```

## バージョンアップ

`kubernetes_version` を 1 つずつ上げます。Karpenter は
[互換性表](https://karpenter.sh/docs/upgrading/compatibility/) を確認し、先に `karpenter_version` を上げてください。

## 構成図の更新

構成図は [AWS Architecture Icons](https://aws.amazon.com/jp/architecture/icons/) を使って生成しています。
アイコンパッケージを展開して実行すると、`docs/architecture-*.svg`（EKS のみ・GPU・カスタムネットワーキング・
HyperPod・HyperPod + カスタムネットワーキング・完全プライベート・完全プライベート + HyperPod・小さい VPC の 8 枚）を出力します。

```sh
python3 docs/diagram/generate_architecture.py --icons /path/to/Icon-package_xxxx
```
