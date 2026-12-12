# eks-lab

OpenTofu で Amazon EKS を構築・運用する検証用リポジトリです。

- **目的**: EKS の構築・運用の練習と、コストパフォーマンスのよい構成の検証
- **準拠**: [Amazon EKS ベストプラクティスガイド](https://docs.aws.amazon.com/ja_jp/eks/latest/best-practices/)（BPG）。コスト優先で外した点は明記

## 構成は 2 つ

| 環境 | ディレクトリ | 内容 |
|---|---|---|
| EKS のみ | `envs/eks` | VPC + EKS 1.37 + システムノード + Karpenter（汎用 NodePool） |
| EKS + GPU | `envs/eks-gpu` | 上記 + GPU NodePool（Karpenter）+ NVIDIA device plugin |

共通部分は `modules/eks-platform` にまとめ、各環境はそれを呼び出すだけです。state も環境ごとに別々です。

```
.
├── modules/eks-platform/   # VPC, NAT, EKS, システムノード, Karpenter
│   ├── vpc.tf  nat.tf  eks.tf  karpenter.tf
│   └── variables.tf        # 細かい調整項目はここ（既定値はコスト優先）
├── envs/
│   ├── eks/                # EKS のみ
│   └── eks-gpu/            # EKS + GPU（gpu.tf が差分）
└── docs/                   # 構成図
```

## アーキテクチャ

### EKS のみ（`envs/eks`）

![EKS のみ](docs/architecture-eks.svg)

### EKS + GPU（`envs/eks-gpu`）

![EKS + GPU](docs/architecture-gpu.svg)

- **コントロールプレーン**は AWS 管理アカウントの VPC で動作し、各 AZ の Intra subnet（/28）に作られる
  X-ENI 経由でノードと通信します（ノード → API server、API server → kubelet の `logs` / `exec` / webhook）。
- **システムノード**（マネージドノードグループ、Graviton・Spot、2 台）には Karpenter controller と CoreDNS だけを載せます。
- **アプリ用ノード**は Karpenter が Pod の要求に応じて起動し、不要になれば削除します（Spot 優先、Graviton / x86 の安い方）。
- **GPU ノード**は GPU を要求する Pod が来たときだけ起動します（0 台から）。taint を付けているので GPU 以外の Pod は載りません。
- **外向き通信**は既定で fck-nat（OSS の NAT インスタンス）経由です。
- **ELB** は Service（type: LoadBalancer）や Ingress を作成したときに Public subnet に作られます。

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
| **合計（EKS のみ、アイドル時）** | **約 $0.15（約 $110/月）** | Karpenter ノードを起動すればその分追加 |

GPU は起動している間だけ課金されます。Spot 価格は次のコマンドで確認できます。

```sh
aws ec2 describe-spot-price-history --region ap-northeast-1 \
  --instance-types g4dn.xlarge g5.xlarge g6.xlarge \
  --product-descriptions "Linux/UNIX" --start-time "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
  --query 'SpotPriceHistory[].[InstanceType,AvailabilityZone,SpotPrice]' --output table
```

**使わないときは `tofu destroy`** が最も効きます。作り直しは 20 分程度です。

## 前提

- OpenTofu >= 1.10（`brew install opentofu`）
- AWS CLI と認証情報（`aws sts get-caller-identity` で確認）
- kubectl

AWS を初めて使う場合は、先に **AWS Budgets で月額の予算アラート**を設定しておくと安心です（例: $50 を超えたらメール通知）。

## 使い方

```sh
cd envs/eks            # GPU 込みなら envs/eks-gpu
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

### SageMaker HyperPod について

HyperPod（EKS オーケストレーション）は、既存の EKS クラスターに SageMaker 管理の GPU ノード群（`ml.*` インスタンス）を
つなぐ仕組みです。故障ノードの自動検知・交換や、大規模分散学習向けの機能があります。

| | Karpenter + GPU インスタンス（この構成） | SageMaker HyperPod |
|---|---|---|
| 向いている用途 | 単発の学習・推論、検証 | 数十〜数百 GPU の長時間分散学習 |
| コスト | Spot・0 台からで最小限 | `ml.*` 料金。常時確保が前提 |
| 運用 | ノード障害時は Karpenter が作り直す | ヘルスチェックと自動復旧を SageMaker が担う |
| 依存 | EC2（基盤レイヤー） | SageMaker（AWS 固有の上位サービス） |

検証段階ではコストと方針の両面から Karpenter + GPU インスタンスを採用しています。
大規模な分散学習を試す段階になったら、この EKS クラスターに HyperPod を追加する形で検証できます。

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
アイコンパッケージを展開して実行すると、`docs/architecture-eks.svg` と `docs/architecture-gpu.svg` を出力します。

```sh
python3 docs/diagram/generate_architecture.py --icons /path/to/Icon-package_xxxx
```
