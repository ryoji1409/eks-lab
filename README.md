# eks-lab

OpenTofu で Amazon EKS を構築・運用する検証用リポジトリです。

- **目的**: EKS の構築・運用の練習と、コストパフォーマンスのよい構成の検証
- **準拠**: [Amazon EKS ベストプラクティスガイド](https://docs.aws.amazon.com/ja_jp/eks/latest/best-practices/)（BPG）。コスト優先で外した点は明記

## 構成は 6 つ

| 環境 | ディレクトリ | 内容 |
|---|---|---|
| EKS のみ | `envs/eks` | VPC + EKS 1.37 + システムノード + Karpenter（汎用 NodePool） |
| EKS + GPU | `envs/eks-gpu` | 上記 + GPU NodePool（Karpenter）+ NVIDIA device plugin |
| EKS + カスタムネットワーキング | `envs/eks-custom-networking` | Pod の IP を 100.64.0.0/16（セカンダリ CIDR）から割り当てる |
| EKS + SageMaker HyperPod | `envs/eks-hyperpod` | EKS に HyperPod の ml.* GPU インスタンス群をつなぐ |
| 小さい VPC | `envs/eks-small-vpc` | オンプレミスからルーティングできる CIDR が /24 しか無い場合。ノード・Pod を 100.64.0.0/16 に置く |
| 閉域構成 | `envs/eks-private` | インターネットへの経路なし。AWS API は VPC エンドポイント、DNS は許可リスト。ノード・Pod・HyperPod（任意）を 100.64.0.0/16 に置く |

これとは別に、アカウント全体で 1 回だけ作るもの（CloudTrail）を `envs/account-baseline` に置いています（「[CloudTrail](#cloudtrailenvsaccount-baseline)」を参照）。

共通部分は `modules/eks-platform`（HyperPod は `modules/hyperpod`）にまとめ、各環境はそれを呼び出すだけです。state も環境ごとに別々です。
コードの中身は「[コードの読み方（OpenTofu）](#コードの読み方opentofu)」で説明しています。

```
.
├── modules/eks-platform/        # VPC, NAT, EKS, システムノード, Karpenter
│   ├── vpc.tf  nat.tf  eks.tf  system_nodes.tf  karpenter.tf
│   ├── custom_networking.tf     # enable_custom_networking = true のときだけ作られる
│   ├── security.tf              # ログ用 S3 バケット, VPC フローログ, S3 ゲートウェイエンドポイント
│   ├── dns_firewall.tf          # Route 53 Resolver DNS Firewall, DNS クエリログ
│   ├── small_vpc.tf             # nonroutable_cidr を指定したときだけ作られる
│   ├── private_cluster.tf       # enable_private_cluster = true のときだけ（VPC エンドポイント, ECR pull through cache）
│   ├── lb_controller.tf         # AWS Load Balancer Controller
│   ├── iam.tf                   # Pod Identity の信頼ポリシー, VPC CNI のロール
│   ├── pod_security.tf          # Pod Security Standards（namespace のラベル）
│   ├── checks.tf                # 変数の組み合わせのチェック
│   ├── policies/                # 公式の IAM ポリシー（AWS Load Balancer Controller）
│   └── variables.tf             # 細かい調整項目はここ（既定値はコスト優先）
├── modules/hyperpod/            # SageMaker HyperPod（eks-hyperpod と eks-private から使う）
│   ├── main.tf                  # S3, 実行ロール, 依存コンポーネント（Helm）, HyperPod クラスター
│   ├── lifecycle/               # ライフサイクルスクリプト
│   └── scripts/                 # Helm チャートの取得
├── envs/
│   ├── account-baseline/        # アカウントに 1 つ: CloudTrail（EKS とは独立）
│   ├── eks/                     # EKS のみ
│   ├── eks-gpu/                 # + gpu.tf
│   ├── eks-custom-networking/   # main.tf で enable_custom_networking = true
│   ├── eks-hyperpod/            # main.tf で modules/hyperpod を呼ぶ
│   ├── eks-small-vpc/           # main.tf で vpc_cidr = /24, nonroutable_cidr = 100.64.0.0/16
│   └── eks-private/             # main.tf で enable_private_cluster = true, + hyperpod.tf・argocd.tf（任意）
│       └── tests/               # 各環境にモックで plan するテスト
├── examples/load-balancer/      # NLB（internal / internet-facing）を試すマニフェスト
├── examples/argocd-oci/         # 閉域構成の Argo CD: GitHub Actions のワークフロー, マニフェスト, Application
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
> HyperPod で 100.64 を使うなら、HyperPod のサブネット自体を 100.64 に置く方法が確実です
> （[ネットワークの考え方](#ネットワークの考え方vpc-cni-と-ip-アドレスの設計)を参照）。

### 閉域構成（`envs/eks-private`）

![閉域構成](docs/architecture-private.svg)

インターネットへの経路（IGW・NAT）を持たない構成です。
[EKS のプライベートクラスター](https://docs.aws.amazon.com/eks/latest/userguide/private-clusters.html) として公式にサポートされています。
ノード・Pod は小さい VPC と同じく 100.64.0.0/16 に置きます。詳しくは「[閉域構成の使い方](#閉域構成の使い方envseks-private)」を参照してください。
Argo CD（`enable_argocd = true`）は GitHub を直接見ず、GitHub Actions が ECR に push したマニフェスト（OCI）を取ります
（「[Argo CD で GitOps をする](#argo-cd-で-gitops-をするgithub-を直接見ない)」を参照）。

### 閉域構成 + SageMaker HyperPod（`envs/eks-private`、`enable_hyperpod = true`）

![閉域構成 + SageMaker HyperPod](docs/architecture-private-hyperpod.svg)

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
| 認証・権限 | アクセスエントリのみ（作成者に自動で管理者権限を付けない）。Pod の権限は Pod Identity（VPC CNI を含む。下の「IAM」を参照） |
| 暗号化・監査 | Secrets を KMS で暗号化。監査ログを CloudWatch Logs に出力 |
| **NetworkPolicy** | VPC CNI の NetworkPolicy 機能を有効化（`enable_network_policy`） |
| **VPC フローログ** | VPC 内の通信を S3 に記録。7 日で削除（`enable_flow_logs`, `log_retention_days`） |
| **DNS Firewall** | VPC の DNS への問い合わせのうち、DNS トンネリングと DGA（マルウェアが自動生成するドメイン）の疑いがあるものを止める（`enable_dns_firewall`）。閉域構成では許可リスト方式 |
| **DNS クエリログ** | どの IP がどのドメインを問い合わせたか、DNS Firewall の判定を S3 に記録（`enable_dns_query_logs`） |
| **Pod Security Standards** | `default` namespace で特権コンテナなどを禁止（enforce = baseline）、restricted に足りない点は警告（`pod_security_namespaces`、下の「Pod Security Standards」を参照） |
| **S3 ゲートウェイエンドポイント** | S3 宛て（ECR のイメージ本体を含む）の通信を NAT を通さず AWS 内で済ませる（`enable_s3_gateway_endpoint`） |

太字のものは `modules/eks-platform/variables.tf` の変数でオン・オフできます（既定はすべてオン）。

アカウント全体の操作記録（CloudTrail）は、EKS の環境とは別の `envs/account-baseline` で作ります（下の「CloudTrail」を参照）。

### IAM

EKS の IAM は「人 → クラスター」「Pod → AWS」「ノード → AWS」の 3 つに分けて考えます。
IAM そのものの説明は「[IAM の考え方](#iam-の考え方aws-の権限と-kubernetes-の権限)」にあります。
原則はどれも、**長期の認証情報（アクセスキー）を使わず、必要な相手に必要な分だけ渡す**ことです。

| 対象 | このリポジトリの設定 | 場所 |
|---|---|---|
| 人 → クラスター（kubectl） | アクセスエントリのみ（`authentication_mode = "API"`、`aws-auth` ConfigMap は使わない）。作成者に自動で管理者権限を付けず、`cluster_admin_principal_arns` のロールにだけ `AmazonEKSClusterAdminPolicy` を付ける | `eks.tf` |
| Pod → AWS | **EKS Pod Identity**。ServiceAccount ごとに専用のロールを作る（Karpenter・AWS Load Balancer Controller・VPC CNI） | `karpenter.tf`、`lb_controller.tf`、`iam.tf` |
| ノード → AWS | ノードの参加・ECR からの取得・SSM に必要な権限だけ。**VPC CNI の権限（`AmazonEKS_CNI_Policy`）はノードのロールに付けない** | `system_nodes.tf`、`karpenter.tf` |
| Pod がノードの権限を使うのを防ぐ | IMDSv2 必須・hop limit 1 | 同上 |

**VPC CNI の権限をノードのロールから外す理由**

`AmazonEKS_CNI_Policy` は ENI の作成・削除や IP の割り当てができる強い権限です。
ノードのロールに付けると、そのノードの IMDS に届くプロセスなら誰でも使えてしまいます。
そこで aws-node（VPC CNI の DaemonSet）だけが Pod Identity でこの権限を受け取るようにしています（BPG 推奨）。
IMDS の hop limit 1 と組み合わせると、普通の Pod はノードのロールにも CNI の権限にも届きません。

確認:

```sh
# aws-node に関連付けられたロール
aws eks list-pod-identity-associations --cluster-name <cluster_name> --namespace kube-system --service-account aws-node
# ノードのロールに AmazonEKS_CNI_Policy が付いていないこと（Karpenter ノードのロール）
aws iam list-attached-role-policies --role-name "$(tofu output -raw karpenter_node_iam_role_name)"
```

**注意**

- 権限の受け渡しは Pod Identity Agent（`eks-pod-identity-agent` アドオン）が担います。ノード起動の直後は Agent が動き出すまで aws-node が数秒リトライすることがありますが、そのうち Ready になります。
- 既存のクラスターに適用すると、ノードのロールから CNI ポリシーが外れるのと、aws-node に Pod Identity が付くのが同時に起こります。順番によっては一瞬 IP の割り当てが失敗するので、検証用クラスターで試してから適用してください。
- HyperPod の実行ロールには、これまでどおり `AmazonEKS_CNI_Policy` を付けています（HyperPod のノードは SageMaker が管理するため）。HyperPod のノード上の aws-node が Pod Identity とノードのロールのどちらを使うかは未検証です。
- 人の権限は今は「管理者」1 種類だけです。本番では IAM Identity Center（SSO）のロールを登録し、閲覧者（`AmazonEKSViewPolicy`）や namespace 単位の開発者（`AmazonEKSEditPolicy`、`access_scope.type = "namespace"`）などに分けてください。
- CI から tofu を実行するなら、アクセスキーではなく GitHub Actions の OIDC でロールを引き受けます。

### Pod Security Standards

Kubernetes 標準の **Pod Security Admission** で、namespace ごとに Pod の設定を検査します。追加のソフトは要りません。
namespace にラベルを付けると、Pod を作るときに API サーバーが確認します（`pod_security.tf`）。

| レベル | 禁止するもの | 例 |
|---|---|---|
| privileged | なし | kube-system（aws-node・kube-proxy は特権が必要） |
| **baseline** | ノードを乗っ取れる設定: 特権コンテナ、hostNetwork / hostPID、hostPath ボリューム、危険な capabilities の追加 | 普通のアプリ（root で動く nginx なども動く） |
| **restricted** | baseline に加えて: root での実行、権限の昇格（`allowPrivilegeEscalation`）、capabilities を全部落としていないこと、seccomp の未指定 | セキュリティを意識して作ったアプリ |

ラベルには 3 つのモードがあります。

| モード | 違反したとき | このリポジトリの既定 |
|---|---|---|
| enforce | Pod を作らせない | baseline（`pod_security_enforce`） |
| warn | 作れるが、kubectl に警告を出す | restricted（`pod_security_warn`） |
| audit | 作れるが、監査ログ（コントロールプレーンログの audit）に記録する | restricted（`pod_security_warn`） |

「enforce は緩め、warn / audit は厳しめ」にしておくと、今のアプリを止めずに、restricted に上げたときに何が引っかかるかが分かります。
警告が出なくなったら `pod_security_enforce = "restricted"` に上げます。

**試す**

```sh
kubectl get ns default --show-labels

# 特権コンテナは baseline で拒否される
kubectl run priv --image=public.ecr.aws/docker/library/busybox:stable --restart=Never \
  --overrides='{"spec":{"containers":[{"name":"priv","image":"public.ecr.aws/docker/library/busybox:stable","command":["sleep","3600"],"securityContext":{"privileged":true}}]}}'
# Error from server (Forbidden): ... violates PodSecurity "baseline:latest": privileged ...

# 普通の Pod は作れるが、restricted に足りない点が警告される
kubectl run web --image=public.ecr.aws/nginx/nginx:stable
# Warning: would violate PodSecurity "restricted:latest": allowPrivilegeEscalation != false, ...
kubectl delete pod web
```

**自分で作る namespace**

対象は `pod_security_namespaces` に書いた namespace（既定は `default`）だけです。
EKS では API サーバーの起動オプションを変えられないため、「すべての namespace の既定値」は設定できません。
アプリ用の namespace は、作るときにラベルを付けてください。

```yaml
apiVersion: v1
kind: Namespace
metadata:
  name: my-app
  labels:
    pod-security.kubernetes.io/enforce: baseline
    pod-security.kubernetes.io/warn: restricted
    pod-security.kubernetes.io/audit: restricted
```

モジュールで付けたい場合は、namespace を作ってから `pod_security_namespaces` に足します
（`main.tf` の `module "platform"` に `pod_security_namespaces = ["default", "my-app"]`）。
ラベルを付けるだけで、namespace 自体は作りも消しもしません（`apply_only`）。

**注意**

- kube-system は対象にできません（変数のチェックでエラーになります）。GPU の device plugin（`nvidia-device-plugin`）や
  HyperPod の依存コンポーネントのように、特権が必要なものはラベルの無い namespace で動かしています。
- ラベルを付けても、**すでに動いている Pod は止まりません**。検査されるのは新しく作る Pod だけです（上げる前に `kubectl label --dry-run=server --overwrite ns default pod-security.kubernetes.io/enforce=restricted` を実行すると、違反している Pod が警告で表示されます）。
- 「許可したレジストリのイメージだけ」「`:latest` 禁止」のような細かいルールは Pod Security Standards ではできません。Kyverno（OSS）などのポリシーエンジンを使います。

### CloudTrail（`envs/account-baseline`）

CloudTrail は、AWS の API の呼び出し（**誰が・いつ・どこから・何をしたか**）を記録します。
「ロールを引き受けた」「セキュリティグループを開けた」「EKS のアクセスエントリを足した」といった操作はすべてここに残ります。
事故の調査は、まずここから始まります。

```
人・CI・Pod（Pod Identity）・AWS のサービス
   └ AWS の API を呼ぶ ─→ CloudTrail ─→ S3（envs/account-baseline のバケット）
                                         └ ダイジェストファイルで改ざん・削除を検知できる
```

CloudTrail のコンソールの「イベント履歴」でも、90 日分は証跡を作らなくても無料で見られます。
証跡を作る意味は、**90 日より長く残すこと**と、**改ざんを検知できる形で自分の S3 に残すこと**です。

| 設定 | 値 | 理由 |
|---|---|---|
| 対象リージョン | 全リージョン（`is_multi_region_trail`） | 使っていないリージョンでの不審な操作（GPU で暗号資産を掘るなど）も記録する |
| グローバルサービス | 含める | IAM・STS の操作を記録する |
| イベント | 管理イベント（読み取り・書き込み） | 最初の 1 つの証跡は無料。データイベント（S3 のオブジェクトの読み書きなど）は量が多く有料なので記録しない |
| ログファイルの検証 | 有効 | 1 時間ごとのダイジェストファイルで、ログの改ざん・削除を後から確かめられる |
| 保存期間 | 365 日（`log_retention_days`） | 事故の調査は後から始まることが多いので、ほかのログ（7 日）より長くする |
| S3 バケット | パブリックアクセスのブロック、ACL 無効、バージョニング、HTTPS のみ、`force_destroy = false` | 監査ログなので、誤って消さないようにする |

EKS の環境とは別の state にしています。証跡は**アカウントに 1 つあれば十分**で、EKS のクラスターを作り直しても残しておきたいからです。

```sh
cd envs/account-baseline
cp terraform.tfvars.example terraform.tfvars
tofu init && tofu apply
```

**見てみる**

```sh
# 直近の操作（イベント履歴。証跡がなくても 90 日分見られる）
aws cloudtrail lookup-events --region ap-northeast-1 --max-results 20 \
  --query 'Events[].[EventTime,Username,EventName]' --output table

# EKS のアクセスエントリを誰が作ったか
aws cloudtrail lookup-events --region ap-northeast-1 \
  --lookup-attributes AttributeKey=EventName,AttributeValue=CreateAccessEntry \
  --query 'Events[].[EventTime,Username]' --output table

# S3 のログが改ざん・削除されていないか（ダイジェストファイルで検証）
aws cloudtrail validate-logs --trail-arn "$(tofu output -raw trail_arn)" \
  --start-time "$(date -u -v-1d +%Y-%m-%dT%H:%M:%SZ)"   # Linux は date -u -d '1 day ago' ...
```

S3 に溜まったログを検索するには、Athena でテーブルを作ります（CloudTrail のコンソールの「イベント履歴」→「Athena テーブルを作成」）。

**注意**

- **AWS Organizations で組織の証跡がすでにある場合は不要**です（二重の証跡は有料です）。会社のアカウントなら管理者に確認してください。
- Kubernetes の中の操作（`kubectl apply` など）は CloudTrail には残りません。それはコントロールプレーンログの audit（CloudWatch Logs）に残ります。
  CloudTrail が AWS の操作、audit ログがクラスターの中の操作、と覚えておくと区別しやすいです。
- 本番では、ログを**別のアカウント**（ログ専用アカウント）の S3 に送り、そのアカウントの管理者以外は消せないようにします（S3 Object Lock を使うこともあります）。
- バケットは `force_destroy = false` なので、`tofu destroy` の前にバケットを空にする必要があります（バージョニングしているので古いバージョンも消す）。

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

### フローログ・DNS クエリログを見る

どちらも同じ S3 バケットに、数分〜10 分ほどまとめて書かれます。

```sh
B=$(tofu output -raw log_bucket)
aws s3 ls "s3://$B/AWSLogs/" --recursive | grep vpcflowlogs | tail     # フローログ
aws s3 ls "s3://$B/AWSLogs/" --recursive | grep vpcdnsquerylogs | tail # DNS クエリログ
```

### DNS Firewall

VPC の DNS（Route 53 Resolver、VPC の CIDR の +2 番目のアドレス）は、**インターネットへの経路が無い VPC でも**
外部のドメインを名前解決します。そのため、問い合わせるドメイン名にデータを埋め込む **DNS トンネリング**で、
閉域の VPC からでもデータを持ち出せてしまいます。

```
Pod → CoreDNS → Route 53 Resolver（VPC 内）→ インターネットの DNS サーバー
                     ↑ DNS Firewall はここで判定する     ↑ 経路が無くてもここは通る
```

`*.cluster.local`（Service の名前）は CoreDNS がクラスター内で答えるので、DNS Firewall には届きません。

#### 何を見ているか

- 対象は、VPC 内から VPC の DNS に届く問い合わせです（オンプレミスから Resolver エンドポイント経由で入ってくる問い合わせも対象）。
- 見ているのは**ドメイン名だけ**です。HTTPS などの通信の中身や、IP アドレスを直接指定した通信は見ません。
- OS や Resolver のキャッシュが答えた問い合わせは DNS Firewall まで届かないので、評価もされません。

#### 部品

| 部品 | 中身 | このリポジトリ（`dns_firewall.tf`） |
|---|---|---|
| ドメインリスト | ドメインの一覧（`*.amazonaws.com` のようなワイルドカード可） | `allowed`（許可リスト）、`all`（`*` = すべて） |
| ルール | ドメインリスト（または脅威の検知）＋ アクション ＋ 優先度 | 100 トンネリング / 110 DGA / 200 許可 / 300 それ以外 |
| ルールグループ | ルールの束 | 1 つ（`<クラスター名>-dns-firewall`） |
| 関連付け | ルールグループを VPC に付ける。関連付けごとに優先度を持つ | 優先度 101 |

脅威を検知するルール（DNS Firewall Advanced）は、ドメインリストではなく問い合わせの形から DNS トンネリングや DGA を判定します。
使えるアクションは BLOCK と ALERT だけです（ALLOW は不可）。

#### 評価の順番

```
VPC に関連付けたルールグループを、関連付けの優先度が小さい順に
  └ グループ内のルールを、ルールの優先度が小さい順に
      └ 最初に一致したルールのアクションで確定（ここで評価は終わり）
どれにも一致しなければ、普通に名前解決する
```

**ALLOW・BLOCK・ALERT のどれに一致しても、その時点で評価は終わります。**

| アクション | 動き |
|---|---|
| ALLOW | 評価をやめて通す |
| BLOCK | 評価をやめて止める。応答は NODATA（このリポジトリ）、NXDOMAIN、別の名前に差し替える OVERRIDE から選ぶ |
| ALERT | 評価をやめて通し、ログに記録する |

ALERT は「記録して次のルールへ進む」わけではありません。ALERT のルールを ALLOW より前に置くと、後ろの ALLOW は評価されなくなります。
「それ以外すべて」のルールを最後（300）に置いているのはそのためです。
ルールグループが複数ある場合も同じで、前のグループで ALLOW されると、後のグループの BLOCK は効きません。

ルールの一覧:

| 優先度 | ルール | 既定の構成 | 閉域構成 |
|---|---|---|---|
| 100 | DNS トンネリングの疑い（DNS Firewall Advanced） | BLOCK | BLOCK |
| 110 | DGA の疑い（DNS Firewall Advanced） | BLOCK | BLOCK |
| 200 | 許可リスト（`amazonaws.com`、`api.aws`、`*.compute.internal` など） | なし | ALLOW |
| 300 | それ以外すべて | なし | `dns_firewall_default_action`（既定 ALERT → 確認して BLOCK） |

#### 例（閉域構成・`dns_firewall_default_action = "ALERT"`）

| Pod が問い合わせた名前 | 100 | 110 | 200 | 300 | 結果 |
|---|---|---|---|---|---|
| `sts.ap-northeast-1.amazonaws.com` | – | – | **ALLOW** | | 解決される（VPC エンドポイントの IP） |
| `github.com` | – | – | – | **ALERT** | 解決され、ログに残る（BLOCK にすれば NODATA） |
| `c2VjcmV0.attacker.example` | **BLOCK** | | | | NODATA。データは外に出ない |
| `web.default.svc.cluster.local` | | | | | CoreDNS が答える（DNS Firewall に届かない） |

通常の構成（`eks` など）には 200・300 が無いので、脅威に当たらなければ普通に解決されます。

Pod の resolv.conf にはノードの検索ドメイン（`ap-northeast-1.compute.internal`）も入っています。
そのため Pod が `github.com` を引くと、先に `github.com.ap-northeast-1.compute.internal` のような問い合わせも Resolver に届きます。
これは許可リストの `*.compute.internal` で ALLOW になり「存在しない」と返るだけなので問題ありませんが、クエリログには多く出てきます。

#### 気をつけるところ

- **CNAME（別名）の先も検査される**：既定（INSPECT_REDIRECTION_DOMAIN）では、CNAME の先のドメインも 1 つずつ検査します。
  許可リスト方式で BLOCK にすると、許可したドメインが許可リスト外の名前を CNAME で指している場合に、途中で止まります。
  対処は、CNAME の先も許可リストに足すか、許可ルールを「最初の名前だけ検査し、先は信用する」（TRUST_REDIRECTION_DOMAIN）にするかです。
  今の許可ルールは既定のままなので、ALERT のログで確認してから BLOCK にしてください。
- **脅威のルールを許可リストより前に置いている**：`amazonaws.com` 宛てでも、トンネリングに見える問い合わせは BLOCK されます。
  安全側の設計ですが、誤検知すると AWS の API が引けなくなるため、確度を HIGH（誤検知が少ない）にしています。
  検知の確度は `dns_firewall_confidence_threshold` で変えられます。
- **許可リストは ALERT で作る**：いきなり BLOCK にせず ALERT（記録だけ）で動かし、DNS クエリログで必要なドメインを洗い出してから BLOCK に切り替えます。
- **DNS Firewall 自体が応答できないとき**は、問い合わせを通します（`dns_firewall_fail_open = true`。可用性を優先）。
- **DNS Firewall が見るのは名前解決だけ**です。IP アドレスを直接指定した通信や、Pod が自前で行う DNS over HTTPS は止められません。
  経路の制御（閉域構成、Network Firewall、NetworkPolicy の Egress）と組み合わせて初めて意味があります。

参考:
[How Resolver DNS Firewall works](https://docs.aws.amazon.com/Route53/latest/DeveloperGuide/resolver-dns-firewall-overview.html) /
[Rule actions](https://docs.aws.amazon.com/Route53/latest/DeveloperGuide/resolver-dns-firewall-rule-actions.html) /
[Rule settings](https://docs.aws.amazon.com/Route53/latest/DeveloperGuide/resolver-dns-firewall-rule-settings.html)

### 割り切っているところ

検証用としてコストと手間を優先し、次のものは入れていません。本番で使うなら検討してください。

| 項目 | 今の状態 | 本番での対策 |
|---|---|---|
| 外向きの通信 | ノードも fck-nat も、インターネットへは宛先を問わず出られる（DNS Firewall は脅威の検知だけ） | 閉域構成（`envs/eks-private`）にするか、AWS Network Firewall・プロキシ（Squid など）で宛先を許可リスト化。NetworkPolicy の Egress ルールで Pod 単位に絞る |
| API エンドポイント | IP で絞っているがインターネットから見える | プライベートのみにして、VPN（Client VPN・WireGuard など）や SSM のポートフォワードから操作する（`envs/eks-private` はこの形）。自宅の IP が変わったら `endpoint_public_access_cidrs` を直すこと |
| 実行時の脅威検知 | なし | OSS の Falco（または GuardDuty の EKS Runtime Monitoring） |
| アカウントの脅威検知 | なし（CloudTrail で記録だけ） | GuardDuty（盗まれた認証情報の悪用、不審な API の呼び出しを検知）、AWS Budgets のアラート |
| Pod Security Standards | `default` namespace だけ、enforce は baseline | アプリの namespace すべてに付け、restricted に上げる。付け忘れは Kyverno などで防ぐ |
| NAT の冗長性 | fck-nat 1 台（1 AZ）。障害時は ASG が作り直すまで数分間外に出られない | `nat_type = "nat-gateway-per-az"` |
| VPC インターフェイスエンドポイント（ECR・STS など） | なし（NAT 経由）。`envs/eks-private` だけ 1 AZ に置く | 1 つあたり約 $10/月/AZ。本番では各 AZ に置く（`interface_endpoint_az_count = 3`） |
| エンドポイントポリシー | 既定（すべて許可） | 自分のアカウント・組織のリソースだけに絞る（データペリメーター。`aws:ResourceAccount` など） |
| ログの保管 | フローログ・DNS クエリログ 7 日、コントロールプレーンログ 7 日、監査ログは audit / authenticator のみ | 保管期間の延長、別アカウントへの集約 |
| HyperPod 実行ロール | AWS 管理ポリシー中心の簡略版 | 最小権限化（HyperPod の「注意」を参照） |
| クラスターの権限の種類 | 管理者（`AmazonEKSClusterAdminPolicy`）のみ | 閲覧者・namespace 単位の開発者などのアクセスエントリを分ける。登録するのは SSO のロール |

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

## ロードバランサー（AWS Load Balancer Controller）

[AWS Load Balancer Controller](https://kubernetes-sigs.github.io/aws-load-balancer-controller/)（`lb_controller.tf`）を全環境に入れています。
Service（type: LoadBalancer）から NLB、Ingress から ALB を作ります。
入れないと EKS 標準の仕組みで古い Classic Load Balancer が作られ、Pod の IP へ直接転送する（`target-type: ip`）こともできません。
ELB は AWS の基盤なので、コントローラーも AWS 公式のものを使います。

| 項目 | 設定 |
|---|---|
| バージョン | チャート 3.8.0（`aws_load_balancer_controller_version`） |
| 権限 | Pod Identity。IAM ポリシーは公式のものをそのまま `policies/` に置いている |
| 載せるノード | システムノード（Karpenter が作るノードに依存しない） |
| リージョン・VPC | 明示している（IMDS のホップ制限が 1 なので、Pod から EC2 メタデータを取れないため） |
| 無効にする | `enable_aws_load_balancer_controller = false` |

### ELB が作られるサブネット

コントローラーはサブネットのタグで作る先を決めます（OpenTofu 側でタグを付けています）。

| scheme | タグ | 通常の構成 | 小さい VPC（`eks-small-vpc`） | 閉域構成（`eks-private`） |
|---|---|---|---|---|
| internet-facing | `kubernetes.io/role/elb` | Public subnet | Public subnet（100.64.192.0/24 など） | 作れない（パブリックサブネットなし） |
| internal | `kubernetes.io/role/internal-elb` | Private subnet（ノードと同じ） | Routable subnet（10.0.0.0/26 など）。**オンプレミスから届く** | Routable subnet（小さい VPC と同じ） |

### 試す

```sh
kubectl apply -f examples/load-balancer/app.yaml
kubectl apply -f examples/load-balancer/service-internal.yaml
# internet-facing は loadBalancerSourceRanges を自分の IP に書き換えてから
kubectl apply -f examples/load-balancer/service-internet-facing.yaml

kubectl -n lb-demo get svc        # EXTERNAL-IP に NLB の DNS 名が出る（数分かかる）

# internal: クラスター内（VPC 内）から確認
kubectl -n lb-demo run client --rm -it --image=public.ecr.aws/docker/library/busybox:stable --restart=Never -- \
  wget -qO- "http://$(kubectl -n lb-demo get svc web-internal -o jsonpath='{.status.loadBalancer.ingress[0].hostname}')"

# internet-facing: 手元から確認
curl "http://$(kubectl -n lb-demo get svc web-public -o jsonpath='{.status.loadBalancer.ingress[0].hostname}')"

kubectl delete namespace lb-demo  # NLB も削除される
```

### 注意

- NLB は 1 つあたり約 $18/月 + 通信量に応じた料金がかかります。試したら消してください
- コントローラーが作った ELB・セキュリティグループは OpenTofu の管理外です。`tofu destroy` の前に Service・Ingress を消し、
  ELB が消えたことを確認してください（コントローラーを先に消すと ELB が残り、VPC を削除できません）
- バージョンを上げるときは、同じバージョンの[公式 IAM ポリシー](https://github.com/kubernetes-sigs/aws-load-balancer-controller/blob/main/docs/install/iam_policy.json)で
  `policies/aws-load-balancer-controller.json` も更新してください

## クラスターへのアクセス（オンプレミスと接続しない場合）

オンプレミスとの接続（Transit Gateway・VPN・Direct Connect）が認められない場合に、
kubectl や Argo CD などの UI へアクセスする方法です。

### kubectl

| 方法 | 仕組み | 費用 | 向いている場面 |
|---|---|---|---|
| **① パブリックエンドポイント + IP 制限**（今の構成） | `endpoint_public_access_cidrs` にオフィス・自宅のグローバル IP を入れる | 無料 | 一番手軽。オフィスの出口の IP が決まっていれば十分 |
| **② SSM ポートフォワード** | SSM で VPC 内の EC2 を経由し、手元の `localhost:8443` をプライベートエンドポイントの 443 につなぐ | ほぼ無料（経由する EC2 は t4g.nano で数ドル/月。ノード自体を経由にも使える） | API を完全にプライベートにしたい場合。受け付けるポートを開けず、IAM で認証し、操作は CloudTrail に残る |
| **③ CloudShell（VPC 環境）** | AWS コンソールの CloudShell を VPC の中で起動して kubectl を使う | 無料 | たまのメンテナンス |
| **④ VPN** | WireGuard（OSS）や Tailscale / Headscale を小さな EC2 に立てる。AWS Client VPN もある | WireGuard は EC2 代のみ。Client VPN は約 $110/月〜 | 常時・複数人で使う |

②の手順（踏み台用の EC2 か、ノードの 1 台を経由する。ノードのロールには SSM のポリシーを付けてある）:

```sh
# エンドポイント名（https:// を除いたもの）
aws eks describe-cluster --name <クラスター名> --query cluster.endpoint --output text

aws ssm start-session --target i-0123456789abcdef0 \
  --document-name AWS-StartPortForwardingSessionToRemoteHost \
  --parameters '{"host":["XXXX.gr7.ap-northeast-1.eks.amazonaws.com"],"portNumber":["443"],"localPortNumber":["8443"]}'

# 別のターミナルで: 接続先を localhost にし、証明書の検証にはエンドポイント名を使う
kubectl config set-cluster <クラスターの ARN> --server=https://localhost:8443 \
  --tls-server-name=XXXX.gr7.ap-northeast-1.eks.amazonaws.com
```

`aws ssm start-session` には、手元に [Session Manager プラグイン](https://docs.aws.amazon.com/systems-manager/latest/userguide/session-manager-working-with-install-plugin.html) が必要です。
Karpenter のノードは入れ替わるので、常用するなら踏み台用の小さな EC2 を置くほうが安定します。

### Argo CD などの UI（LB Service）

| 方法 | 仕組み | 向いている場面 |
|---|---|---|
| **① `kubectl port-forward`** | `kubectl -n argocd port-forward svc/argocd-server 8080:443` で `https://localhost:8080` を開く | kubectl が使えればすぐ使える。LB は不要。**検証ならこれで十分** |
| **② SSM ポートフォワードで internal LB へ** | kubectl の②と同じ方法で、宛先を internal NLB の DNS 名にする | kubectl を使わない人にも UI を見せたい場合 |
| **③ internet-facing ALB + 認証** | ALB に ACM の証明書を付けて HTTPS にし、`loadBalancerSourceRanges` で送信元 IP を絞る。ログインは Argo CD の SSO（Dex / OIDC） | チームで常用する場合。IP 制限と SSO の二重で守る |
| **④ VPN** | VPN の中から internal LB に直接つなぐ | kubectl の④と同じ環境をそのまま使える |

Cloudflare Tunnel のような外向きトンネルのサービスもありますが、外部の SaaS を経由するので、組織のポリシーで認められているか確認してください。

### おすすめ

- **検証中**: kubectl は①（IP 制限）、UI は `kubectl port-forward`。追加の費用はかからない
- **API を完全にプライベートにするなら**: kubectl の②（SSM ポートフォワード）。受け付けるポートを開けず、AWS の基盤の機能だけで済む（`envs/eks-private` はこの形）
- **チームで常用するなら**: WireGuard などの VPN（OSS）か、ALB + SSO

「オンプレミスとの接続」は禁止でも、「手元の PC からインターネット経由で、IP を絞った公開エンドポイントにアクセスする」のは認められていることが多いです。
どこまで許されるかは組織の情報セキュリティの方針次第なので、確認しておくと安心です。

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

## IAM の考え方（AWS の権限と Kubernetes の権限）

IAM は AWS の「**誰が**」「**何を**」「**どのリソースに対して**」してよいかを決める仕組みです。
EKS ではこれに Kubernetes 自身の権限（RBAC）が重なるので、混乱しやすいところです。
このリポジトリでの具体的な設定は「[セキュリティ > IAM](#iam)」を参照してください。

### 登場人物

| 用語 | 何か | たとえると |
|---|---|---|
| IAM ユーザー | 人（やプログラム）に対応する固定のアカウント。パスワードやアクセスキー（長期の鍵）を持つ | 社員証 |
| IAM ロール | 鍵を持たず、**引き受けた（AssumeRole）相手に一時的な鍵を渡す**「役割」 | 作業中だけ借りる入館証 |
| ポリシー | 何をしてよいかを書いた JSON | 入館証に書かれた「入ってよい部屋の一覧」 |
| プリンシパル | AWS を操作する主体（ユーザー、ロール、AWS のサービスなど）の総称 | 入館証を持つ人 |

「ロールを使え」と言われるのは、ロールの鍵が一時的（数分〜数時間で失効）だからです。
アクセスキーは漏れると無効にするまでずっと使えますが、一時的な鍵なら被害が限られます。

### ポリシー

```json
{
  "Effect": "Allow",
  "Action": ["s3:GetObject"],
  "Resource": "arn:aws:s3:::my-bucket/*"
}
```

- 上は「my-bucket の中のオブジェクトを読んでよい」という意味です。
- **書いていないことはすべて禁止**です（既定は拒否）。
- `Deny` は `Allow` より強く、どこかに 1 つでも Deny があれば拒否されます。
- `Condition` で「この IP から」「TLS のときだけ」のような条件を付けられます。

ポリシーを付ける場所は 2 種類あります。

| 種類 | 付ける先 | 意味 | このリポジトリの例 |
|---|---|---|---|
| アイデンティティベース | ユーザー・ロール | 「この人は○○できる」 | LB Controller のロールに付けた公式ポリシー |
| リソースベース | S3 バケットなどのリソース | 「このリソースには○○がアクセスできる」 | フローログのバケットポリシー（ログ配信サービスだけが書き込める。TLS 以外は拒否） |

### ロールには 2 種類のポリシーが付く

1. **信頼ポリシー**：**誰が**このロールを引き受けてよいか
2. **権限ポリシー**：引き受けた後に**何ができるか**

たとえば VPC CNI 用のロール（`iam.tf`）は、次の 2 つを組み合わせたものです。
- 信頼ポリシー：`pods.eks.amazonaws.com`（EKS Pod Identity の仕組み）だけが引き受けられる
- 権限ポリシー：`AmazonEKS_CNI_Policy`（ENI と IP を操作してよい）

### EKS は 2 階建て

```
┌──────────────────────────────────────────────┐
│ Kubernetes の権限（RBAC）                      │  kubectl get pods してよいか、など
│   誰が: Kubernetes のユーザー・ServiceAccount   │
├──────────────────────────────────────────────┤
│ AWS の権限（IAM）                              │  EC2 を起動してよいか、ELB を作ってよいか、など
│   誰が: IAM ユーザー・ロール                    │
└──────────────────────────────────────────────┘
```

この 2 つは、方向ごとに別の仕組みでつながっています。

**人 → クラスター：アクセスエントリ**

kubectl は、手元の **IAM の認証情報**で EKS にログインします（`aws eks update-kubeconfig` が設定するのはこれ）。
EKS はその IAM ロールを見て、アクセスエントリに従って Kubernetes の権限を決めます。

```
あなた → IAM ロール → アクセスエントリ → AmazonEKSClusterAdminPolicy（クラスター管理者）
```

`cluster_admin_principal_arns` に入れる ARN が、この「IAM ロール」です。
**IAM の管理者でも、アクセスエントリがなければ kubectl では何もできません**。逆に、クラスターの管理者だからといって AWS を操作できるわけでもありません。

**Pod → AWS：Pod Identity**

Pod の中のプログラム（Karpenter、LB Controller、aws-node）が AWS の API を呼ぶ方向です。

```
Pod（ServiceAccount: aws-load-balancer-controller）
  → ノード上の Pod Identity Agent に鍵を求める
  → EKS が関連付け（ServiceAccount ↔ IAM ロール）を確認
  → そのロールの一時的な鍵を Pod に渡す
  → Pod が ELB を作る
```

関連付けは `aws_eks_pod_identity_association` などで登録します。
**ServiceAccount 単位**なので、LB Controller の Pod は ELB を作れても、他の Pod は作れません。

### ノードのロールと IMDS

EC2 インスタンス（ノード）にも IAM ロールが付いています。
ノードはその一時的な鍵を **IMDS**（インスタンスの中からだけ見える `169.254.169.254`）から取り出し、クラスターへの参加や ECR からのイメージ取得に使います。

問題は、何もしないと **Pod からも IMDS に届く**ことです。そのままだと、ノードのロールの権限をそのノード上の全 Pod が使えてしまいます。
このリポジトリでは 2 段で防いでいます。

| 対策 | 効果 |
|---|---|
| IMDSv2 必須・hop limit 1 | Pod（コンテナ）からは IMDS に届かない |
| VPC CNI の権限をノードのロールに付けない | 万一 IMDS に届いても、ENI を操作する強い権限はノードのロールにない |

aws-node だけは CNI の権限が必要なので、Pod Identity で aws-node にだけ渡しています。

### IAM Identity Center を使う場合

IAM Identity Center（旧 AWS SSO）を使っても、**変わるのは「人がどうやってロールの鍵を手に入れるか」だけ**です。
ロールから先（ポリシー、アクセスエントリ、RBAC）は同じです。

```
            【人がログインする部分】                【ここから先は同じ】
IAM ユーザー     ─ アクセスキー ─────┐
                                  ├→ IAM ロール → アクセスエントリ → Kubernetes の権限
Identity Center ─ ブラウザでログイン ┘
```

| 部分 | IAM ユーザー | Identity Center |
|---|---|---|
| 本人確認 | IAM ユーザーのパスワード・アクセスキー | Identity Center のログイン（MFA や外部の IdP と連携できる） |
| ロールを作るのは | 自分（信頼ポリシーも自分で書く） | 許可セット（Permission Set）から自動で作られる |
| 鍵 | アクセスキーは長期。ロールを引き受ければ一時的 | 最初から一時的な鍵だけ |

Identity Center は**人のためだけの仕組み**です。Pod Identity・ノードのロールなど、プログラムが使う IAM には関係しません。

**仕組み**

許可セットをアカウントに割り当てると、そのアカウントに `AWSReservedSSO_<許可セット名>_<ランダムな文字列>` という IAM ロールが作られます。
`aws sso login` すると、このロールの一時的な鍵がもらえます。

```sh
aws configure sso                          # 最初だけ。プロファイル名を例えば eks-admin にする
aws sso login --profile eks-admin          # ブラウザでログイン（鍵は数時間で切れる）
aws sts get-caller-identity --profile eks-admin
#  → arn:aws:sts::123456789012:assumed-role/AWSReservedSSO_EKSAdmin_1a2b.../<ユーザー名>
aws eks update-kubeconfig --name <cluster_name> --profile eks-admin
kubectl get nodes
```

`update-kubeconfig` に `--profile` を付けると kubeconfig にそのプロファイルが記録され、kubectl も同じロールで動きます。

**アクセスエントリに登録するときの注意**

- ロールの ARN には `aws-reserved/sso.amazonaws.com/<リージョン>/` というパスが入ります。
  - EKS のドキュメントでは、アクセスエントリの ARN にはパスを含めてよいとされています（パスを含められないのは古い `aws-auth` ConfigMap）。
  - 一方、AWS の re:Post の記事は「パスを除く」と案内しています。
  - うまくいかなければ両方を試してください。
- 末尾がランダムなうえ、許可セットの割り当てを作り直すと別のロールになります。そのため ARN は手で書き写さず、tofu で検索して取るのが安全です。

  ```hcl
  data "aws_iam_roles" "sso_eks_admin" {
    name_regex  = "AWSReservedSSO_EKSAdmin_.*"
    path_prefix = "/aws-reserved/sso.amazonaws.com/"
  }
  # cluster_admin_principal_arns = tolist(data.aws_iam_roles.sso_eks_admin.arns)
  ```

- 割り当てを作り直したら、アクセスエントリも作り直します。同じ名前でも、作り直したロールには古いアクセスエントリが効きません。

**役割の分け方の例**

| 許可セット | AWS 側でできること | アクセスエントリ（Kubernetes の権限） |
|---|---|---|
| EKSAdmin | tofu で EKS・VPC などを作れる | `AmazonEKSClusterAdminPolicy`（クラスター全体） |
| EKSDeveloper | `eks:DescribeCluster` 程度 | `AmazonEKSEditPolicy`（自分の namespace だけ） |
| EKSViewer | `eks:DescribeCluster` 程度 | `AmazonEKSViewPolicy` |

- kubectl を使うだけなら、AWS 側の権限はほとんど要りません。Kubernetes の中で何ができるかは、アクセスエントリの側で決まります。
- 人の追加や削除は Identity Center のグループで行うので、EKS のアクセスエントリは許可セットごとに 1 つで済みます。
- 監査ログや CloudTrail には `AWSReservedSSO_EKSAdmin_.../<ユーザー名>` と記録されるので、「どのロールで」だけでなく「誰が」操作したかもわかります。

参考:
[Referencing permission sets（IAM Identity Center）](https://docs.aws.amazon.com/singlesignon/latest/userguide/referencingpermissionsets.html) /
[Create access entries（EKS）](https://docs.aws.amazon.com/eks/latest/userguide/creating-access-entries.html) /
[Cluster access management（EKS Best Practices）](https://docs.aws.amazon.com/eks/latest/best-practices/cluster-access-management.html)

## ネットワークの考え方（VPC CNI と IP アドレスの設計）

カスタムネットワーキング・小さい VPC・HyperPod の構成を選ぶ前提になる話をまとめます。

### VPC CNI とは

**CNI（Container Network Interface）** は、Kubernetes が Pod のネットワークを外部のプラグインに任せるための規格です。
EKS の標準のプラグインが **Amazon VPC CNI** で、各ノードで `aws-node` という DaemonSet として動きます。

```
ノード（EC2）
 ├─ プライマリ ENI   10.0.1.10（ノードの IP）
 │    ├─ 10.0.1.11 → Pod A
 │    └─ 10.0.1.12 → Pod B
 └─ セカンダリ ENI   ← IP が足りなくなると VPC CNI が追加で付ける
      ├─ 10.0.1.20 → Pod C
      └─ ...
```

VPC CNI はノードに ENI（仮想 NIC）を付け、ENI に追加した IP を 1 個ずつ Pod に渡します。
そのため Pod の IP は **VPC のサブネットから取った本物の IP** になります。

| | VPC CNI | オーバーレイ型（Calico・Flannel など） |
|---|---|---|
| Pod の IP | VPC のサブネットの IP | VPC とは別の仮想ネットワークの IP |
| VPC 内のリソースからの通信 | 直接届く（ELB・RDS・別の VPC からも） | ノードを経由した変換が必要 |
| 性能 | カプセル化が無いので速い | カプセル化の分だけ重い |
| 弱点 | **サブネットの IP をどんどん使う**。ノード 1 台の Pod 数は ENI 数 × ENI ごとの IP 数で決まる | IP は使わない |

この「サブネットの IP が足りなくなる」ことへの対策が、カスタムネットワーキングや 100.64.0.0/16 の利用です。
なお、HyperPod がサポートする CNI は VPC CNI だけです。

### ENI と IP の上限

ENI には IP を複数付けられます。1 つの ENI に **プライマリ IP が 1 個**と、**セカンダリ IP が複数**付き、
VPC CNI はこのセカンダリ IP を Pod に配ります。ENI の数と ENI あたりの IP 数の上限はインスタンスタイプで決まります。

| インスタンスタイプ | ENI 数 | ENI あたりの IP 数 | 最大 Pod 数 |
|---|---|---|---|
| t3.medium | 3 | 6 | 3 × (6 − 1) + 2 = **17** |
| m5.large | 3 | 10 | 3 × (10 − 1) + 2 = **29** |
| m5.xlarge | 4 | 15 | 4 × (15 − 1) + 2 = **58** |

- 計算式は `ENI 数 × (ENI あたりの IP 数 − 1) + 2`
  - **− 1**: 各 ENI のプライマリ IP は Pod に配らない
  - **+ 2**: ノードの IP をそのまま使う Pod（`aws-node`・`kube-proxy`）の分
- 上限の確認方法:

```sh
aws ec2 describe-instance-types --instance-types t3.medium m5.large \
  --query 'InstanceTypes[].[InstanceType,NetworkInfo.MaximumNetworkInterfaces,NetworkInfo.Ipv4AddressesPerInterface]' \
  --output table
```

ENI の性質で、この後の話に関係するもの:

- **1 つの ENI は 1 つのサブネットに属し、付けられる IP もそのサブネットの範囲だけ**。
  そのためカスタムネットワーキングで Pod を 100.64 に置くときは、ノードの ENI（10.x）に 100.64 の IP を足すのではなく、
  100.64 のサブネットに別の ENI を作って付ける。プライマリ ENI を Pod に使えなくなるので、
  上の式の「ENI 数」が 1 つ減る（t3.medium なら 17 → 12）
- **セキュリティグループは ENI 単位で付く**。ENIConfig で SG を指定するのはこのため
- **プレフィックス委任**（`ENABLE_PREFIX_DELEGATION=true`）を使うと、IP を 1 個ずつではなく /28（16 個）単位で ENI に付けるので、
  同じ ENI 数でも Pod を多く載せられる（m5.large で 110 まで）。ただし連続した /28 の空きが必要なので、
  小さいサブネットでは確保できなくなりやすい

### 100.64.0.0/16 とカスタムネットワーキングは別の話

- **100.64.0.0/10** は、もともと通信事業者向けに予約されたアドレス範囲（RFC 6598）です。
  オンプレミスで使われていることが少ないので、「オンプレミスと重ならない、オンプレミスへルーティングしない」アドレスとしてよく使われます。
  AWS では VPC のセカンダリ CIDR として追加できます
- **カスタムネットワーキング**は、VPC CNI の「Pod 用の ENI をノードとは別のサブネットに作る」モードです（作る先は ENIConfig で指定）

2 つは独立していて、組み合わせは自由です。

| | 100.64 を使わない | 100.64 を使う |
|---|---|---|
| **カスタムネットワーキングなし** | 普通の EKS（`envs/eks`） | ノードごと 100.64 に置く（`envs/eks-small-vpc`）。Pod はノードと同じサブネットから IP を取る |
| **カスタムネットワーキングあり** | Pod を 10.x の別サブネットに分ける（SG やサブネットを分けたい場合） | ノードは 10.x、Pod は 100.64（`envs/eks-custom-networking`） |

### Pod に 100.64 の IP を持たせる 3 つの方法

| 方法 | ノードの IP | Pod の IP | 設定 | このラボ |
|---|---|---|---|---|
| ① カスタムネットワーキング（ENIConfig） | 10.x | 100.64 のみ | ENIConfig・VPC CNI の環境変数・ノードの起動順 | `eks-custom-networking` |
| ② 拡張サブネット検出（ESD） | 10.x | 10.x と 100.64 が混在 | サブネットに `kubernetes.io/role/cni=1` タグを付けるだけ | なし |
| ③ ノードを 100.64 に置く | 100.64 | 100.64 | なし（普通の VPC CNI のまま） | `eks-small-vpc` |

③の本質は「**ネットワーク管理者から払い出された IP は、オンプレミスとやり取りする窓口だけに使う**」ことです。
窓口（コントロールプレーンの X-ENI・internal ELB・プライベート NAT Gateway）だけを払い出された /24 に置き、
数が増えるノード・Pod は払い出しと関係の無い 100.64 に置きます。家庭のルーターが中の機器にプライベート IP を配り、
外へ出るときだけ 1 つの IP に変換しているのと同じ考え方です。

**② ESD の注意点**（[VPC CNI の README](https://github.com/aws/amazon-vpc-cni-k8s) と[リリースノート](https://github.com/aws/amazon-vpc-cni-k8s/releases)で確認）

- VPC CNI v1.18.0 以降で、既定で有効（`ENABLE_SUBNET_DISCOVERY=true`）
- 追加の ENI を作る先は、「ノードのサブネット」と「タグ付きサブネット」のうち空き IP が最も多いもの。
  ノードのサブネットはタグが無くても候補に入るので、**Pod の IP がすべて 100.64 になるとは限らない**。
  v1.22.1 以降はノードのサブネットに `kubernetes.io/role/cni=0` を付けて候補から外せる
  （プライマリ ENI に載る Pod まで 100.64 になるかは未確認）
- HyperPod では v1.22.0〜v1.22.3 に ESD の不具合があり、**v1.22.4 以降**が必要
- HyperPod の「動的 ENI アタッチ」（ノードあたりの Pod 数を増やす機能）は `ENABLE_SUBNET_DISCOVERY=false` が前提なので、ESD とは両立しない
- ①と②を両方有効にしたときにどちらが優先されるかは、ドキュメントで確認できなかった。どちらか一方に統一する

**HyperPod で 100.64 を使うなら**、③（HyperPod のサブネット自体を 100.64 に置く）が最も確実です。
AWS の参考実装も同じ考え方で、動的 ENI アタッチとも両立します。①は HyperPod での動作がドキュメントに無いので、使うなら AWS サポートに確認してください。

### VPC に設定できる IP アドレス

VPC の CIDR は /16〜/28 の範囲で自分で決められます。

| 範囲 | 使えるか | 備考 |
|---|---|---|
| 10.0.0.0/8・172.16.0.0/12・192.168.0.0/16（RFC 1918） | ○ | 一般的なプライベートアドレス |
| 100.64.0.0/10（RFC 6598） | ○ | セカンダリ CIDR によく使う |
| インターネットで使われているグローバルな範囲 | 設定はできる | **おすすめしない**。その範囲を持つ本物のサーバーに VPC から届かなくなる |

プライマリとセカンダリの組み合わせには制約があります（例: プライマリが 10.x なら、セカンダリに 172.16.0.0/12 や 192.168.0.0/16 は追加できない。100.64 は追加できる）。

### ネットワーク管理者から IP の範囲を指定される理由

**ルーティングは、つながっている範囲の中で IP が重ならないことが前提**だからです。

```
オンプレミス 10.1.0.0/16 ──┐
                           ├── 両方 10.1.0.0/16 だと、10.1.2.3 宛ての通信をどちらへ送るか決められない
VPC          10.1.0.0/16 ──┘
```

VPN・Direct Connect・Transit Gateway でオンプレミスとつなぐなら、VPC のアドレスはオンプレミスの拠点・データセンター・他の VPC と
重なってはいけません。それを保証するのが IP 管理（IPAM）の担当者で、大きな組織ではプライベートアドレス自体が
足りなくなっているため、払い出しが /24 程度に絞られます。

### オンプレミスとつながないなら

基本的に何を設定してもかまいません。ただし次の点に気を付けます。

1. **後から変えられない**: VPC のプライマリ CIDR は変更できず、作り直しになる。「いつかオンプレミスとつなぐかも」なら最初から払い出してもらう
2. **自分の VPC 同士でも重なるとつなげない**: VPC ピアリングや Transit Gateway は CIDR が重ならないことが前提。
   **このラボの全環境は既定で 10.0.0.0/16** なので、環境同士をピアリングする検証をするなら `vpc_cidr` を環境ごとに変える（10.0.0.0/16・10.1.0.0/16 など）
3. **周りで使われている範囲を避ける**: Client VPN で家から入るなら家の LAN（192.168.0.0/24 など）と重ねない。
   Docker の既定のブリッジ（172.17.0.0/16）や、Kubernetes の Service CIDR（EKS の既定は 10.100.0.0/16 か 172.20.0.0/16）とも重ねない
4. **インターネットとの通信には関係しない**: VPC 内のプライベート IP は NAT・IGW で公開 IP に変換されて出ていくので、インターネットからは見えない

まとめると、問題になるのは「つなぐ相手と重ならないか」だけです。
オンプレミスとつなぐなら払い出しに従い、つながないなら自由に選べます。
③（`eks-small-vpc`）は「オンプレミスとつなぐ必要はあるが、払い出しが少ない」場合に両方を満たす方法です。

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

### 事前準備

1. **Service Quotas** で HyperPod のインスタンス上限を緩和します（新規アカウントは 0 のことが多い）。
   「SageMaker」の **`ml.g5.xlarge for cluster usage`** を 1 以上に（使うインスタンスタイプごとに別のクォータです）。
2. **Helm チャートを取得**します。HyperPod の依存コンポーネントは Helm リポジトリではなく GitHub で配布されています。

```sh
cd envs/eks-hyperpod
../../modules/hyperpod/scripts/fetch-helm-chart.sh   # .cache/sagemaker-hyperpod-cli に固定リビジョンで clone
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
- HyperPod の部分は `modules/hyperpod` にあり、閉域構成（`envs/eks-private`）からも使っています。
  以前の `envs/eks-hyperpod/hyperpod.tf` で作った state は、`main.tf` の `moved` ブロックでそのまま引き継がれます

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

## 閉域構成の使い方（`envs/eks-private`）

インターネットへの経路（IGW・NAT・パブリックサブネット）を作らない構成です。モジュールの `enable_private_cluster = true` で切り替わります。
アドレスの使い方は小さい VPC と同じで、**ノード・Pod・HyperPod・VPC エンドポイントはすべてセカンダリ CIDR（100.64.0.0/16）**に置きます。

| サブネット | CIDR | 置くもの |
|---|---|---|
| Intra（AZ ごと） | 10.0.0.192/28 〜 | コントロールプレーンの X-ENI |
| Routable（AZ ごと） | 10.0.0.0/26 〜 | internal ELB、プライベート NAT Gateway（オンプレミス向け・任意） |
| Node（AZ ごと） | 100.64.0.0/18 〜 | システムノード・Karpenter ノード・Pod・インターフェイスエンドポイントの ENI |
| HyperPod（1 AZ、任意） | 100.64.192.0/19 | HyperPod ノードの ENI |

### 通常の構成との違い

| 項目 | 通常の構成 | 閉域構成 |
|---|---|---|
| インターネットへの経路 | fck-nat / NAT Gateway | なし |
| API エンドポイント | パブリック（IP 制限）+ プライベート | プライベートのみ（`endpoint_public_access = false`） |
| AWS API への通信 | NAT 経由 | インターフェイスエンドポイント 11 個（ec2 / ecr.api / ecr.dkr / sts / eks / eks-auth / ssm / ssmmessages / ec2messages / sqs / elasticloadbalancing）。S3 はゲートウェイ型 |
| Karpenter・LB Controller のイメージ | ECR Public から直接 | **ECR pull through cache**（`<アカウント>.dkr.ecr.<リージョン>.amazonaws.com/ecr-public/...`）。上流からの取り込みは AWS 側が行う |
| EKS アドオンのイメージ | AWS の ECR | 同じ（ecr のエンドポイント経由） |
| Karpenter | 既定 | `settings.isolatedVPC = true`（料金 API・IAM API を呼ばない）。EC2NodeClass は `role` ではなく、事前に作ったインスタンスプロファイル（`instanceProfile`） |
| LB Controller | 既定 | WAF・Shield の API を呼ばない（エンドポイントを用意していないため）。internal の ELB だけ作れる |
| DNS Firewall | 脅威（DNS トンネリング・DGA）だけ BLOCK | 加えて許可リスト方式（既定は ALERT。確認して BLOCK） |
| 費用（エンドポイント） | なし | 11 個 × 1 AZ で約 $110/月（`interface_endpoint_az_count = 3` なら約 $330/月） |

### 構築の手順

API エンドポイントがプライベートだけなので、手元の PC から Helm / kubectl プロバイダは直接つながりません。
**SSM のポートフォワード**で、手元の `127.0.0.1:8443` を API エンドポイントにつないで実行します。
ポートフォワードの中継にはシステムノード（SSM エージェントが動いている）を使うので、最初にノードまでを作ります。

```sh
cd envs/eks-private
cp terraform.tfvars.example terraform.tfvars
tofu init

# 1. VPC・エンドポイント・EKS・システムノードまでを作る（Helm / kubectl を使う部分はまだ作らない）
tofu apply -target=module.platform.module.system_node_group

# 2. システムノードを 1 台選び、別のターミナルでポートフォワードを張る
ID=$(aws ec2 describe-instances --region ap-northeast-1 \
  --filters "Name=tag:eks:cluster-name,Values=$(tofu output -raw cluster_name)" "Name=instance-state-name,Values=running" \
  --query 'Reservations[0].Instances[0].InstanceId' --output text)
$(tofu output -raw api_port_forward_command | sed "s/<instance-id>/$ID/")

# 3. ポートフォワード経由で残り（CoreDNS・Karpenter・LB Controller・DNS Firewall の確認など）を作る
tofu apply -var kube_api_server_override=https://127.0.0.1:8443
```

`kube_api_server_override` を指定すると、Helm / kubectl プロバイダは `127.0.0.1:8443` に接続し、
証明書の検証にはクラスターのエンドポイントのホスト名を使います（`tls_server_name`）。
以降の `tofu plan` / `apply` も、ポートフォワードを張ったうえで同じ `-var` を付けて実行します。

kubectl も同じ方法で使います。

```sh
aws eks update-kubeconfig --region ap-northeast-1 --name "$(tofu output -raw cluster_name)"
kubectl config set-cluster "$(kubectl config view --minify -o jsonpath='{.clusters[0].name}')" \
  --server=https://127.0.0.1:8443 --tls-server-name="$(tofu output -raw cluster_endpoint | sed 's#https://##')"
kubectl get nodes
```

手順を簡単にしたい場合は、最初の構築だけ `endpoint_public_access = true` と `endpoint_public_access_cidrs`（自分の IP）を指定し、
終わったら `false` に戻して apply する方法もあります。

### DNS Firewall を BLOCK にする

既定は `dns_firewall_default_action = "ALERT"` で、許可リストに無いドメインは通したうえで DNS クエリログに記録します。
しばらく動かしてログを確認し、必要なドメインを `dns_firewall_allowed_domains` に足してから `"BLOCK"` にします。

```sh
B=$(tofu output -raw log_bucket)
aws s3 cp "s3://$B/AWSLogs/" /tmp/dnslogs --recursive --exclude "*" --include "*vpcdnsquerylogs*"
# ALERT になった問い合わせのドメインを数える
find /tmp/dnslogs -name '*.gz' -exec gzcat {} + | grep '"firewall_rule_action":"ALERT"' \
  | grep -o '"query_name":"[^"]*"' | sort | uniq -c | sort -rn | head
```

### 自分のアプリのイメージ

- ECR Public にあるイメージは、`<アカウント>.dkr.ecr.ap-northeast-1.amazonaws.com/ecr-public/<元のパス>` に書き換えれば取れます
  （例: `public.ecr.aws/nginx/nginx:stable` → `.../ecr-public/nginx/nginx:stable`）。最初の pull でリポジトリが自動で作られます。
- quay.io と registry.k8s.io のイメージも同じように取れます（`.../quay/<元のパス>`、`.../k8s/<元のパス>`）。
  接頭辞の一覧は `tofu output pull_through_cache_repository_prefixes` で確認できます。
- Docker Hub のイメージは、次の「Docker Hub のイメージを使う」の設定をすると同じように取れます。
  それ以外（ghcr.io など認証が要るもの）は、ルールを足すかイメージを ECR に push してください。
- Helm チャートは tofu を実行する手元の PC が取得するので、取得元はインターネットでかまいません（クラスターに届くのはマニフェストだけです）。

### Docker Hub のイメージを使う

VPC からインターネットへの経路は開けずに、**ECR の pull through cache に Docker Hub から取り込ませます**。
取り込みは AWS 側が行い、ノードは VPC エンドポイント経由で自分の ECR から取るだけです。

```
Pod（image: <アカウント>.dkr.ecr.ap-northeast-1.amazonaws.com/docker-hub/library/nginx:latest）
  → ecr のエンドポイント（VPC 内）→ ECR
      → キャッシュに無ければ、AWS が Docker Hub から取り込む（VPC の外）
```

DNS は ECR（`amazonaws.com`）を引くだけなので、DNS Firewall の許可リストも変えずに済みます。
一度取り込んだイメージはキャッシュから配るので、Docker Hub の pull 回数の制限にも当たりにくくなります。

**1. Docker Hub のアクセストークンを Secrets Manager に保存する**

Docker Hub の Account settings → Personal access tokens で、読み取り専用（Public Repo Read-only）のトークンを作ります。
シークレット名は **`ecr-pullthroughcache/` で始める**必要があります（ECR の決まり）。

```sh
aws secretsmanager create-secret --region ap-northeast-1 \
  --name ecr-pullthroughcache/docker-hub \
  --secret-string '{"username":"<Docker Hub のユーザー名>","accessToken":"<アクセストークン>"}' \
  --query ARN --output text
```

トークンは tfvars や state に入れないため、シークレットは OpenTofu の外で作り、ARN だけを渡します。

**2. ARN を指定して apply する**

```hcl
# terraform.tfvars
docker_hub_credentials_secret_arn = "arn:aws:secretsmanager:ap-northeast-1:123456789012:secret:ecr-pullthroughcache/docker-hub-AbCdEf"
```

`docker-hub` を接頭辞にした pull through cache のルールができ、ノードの権限（`ecr:CreateRepository`・`ecr:BatchImportUpstreamImage`）の対象に
`docker-hub/*` のリポジトリが加わります。

**3. イメージ名を書き換える**

| Docker Hub | 書き換え後 |
|---|---|
| `nginx:latest`（公式イメージ） | `<アカウント>.dkr.ecr.ap-northeast-1.amazonaws.com/docker-hub/library/nginx:latest` |
| `bitnami/redis:7.2` | `<アカウント>.dkr.ecr.ap-northeast-1.amazonaws.com/docker-hub/bitnami/redis:7.2` |

公式イメージには **`library/` が付く**点に注意してください。接頭辞は `tofu output docker_hub_cache_repository_prefix` で確認できます。

```sh
kubectl run nginx --image="$(tofu output -raw docker_hub_cache_repository_prefix)/library/nginx:latest"
kubectl get pod nginx -w   # 初回は取り込みのぶん少し時間がかかる
```

**注意**

- ルールがある限り、Docker Hub 上の**どのイメージでも**取れてしまいます。本番では、CI でスキャンしてから ECR にコピーする
  （`crane copy`・`skopeo copy`）か、使ってよいイメージを Kyverno（OSS）などのポリシーで絞ってください。
- Helm チャートの既定のイメージ（`docker.io/...`）は、values でイメージのリポジトリを書き換えます。
  すべてのマニフェストを書き換えたくない場合は、Kyverno の mutate ポリシーでイメージ名を自動で書き換える方法もあります。
- 自動で作られたリポジトリ（`docker-hub/...`）は OpenTofu の管理外です。削除の手順は「[削除](#削除)」を参照してください。
- 実際の AWS では未検証です（モックの plan のみ確認）。

### Argo CD で GitOps をする（GitHub を直接見ない）

Argo CD は普通、Git のリポジトリ（GitHub）を見に行きます。閉域構成では GitHub に届かないので、
**GitHub Actions がマニフェストを ECR に OCI 形式で push し、Argo CD は ECR から取る**形にしています（`argocd.tf`）。

```
GitHub（マニフェストのリポジトリ）
  └ main に merge
     └ GitHub Actions ── OIDC でロールを引き受け ──→ ECR に push（oras push、タグ main と コミット SHA）
                                                       │
閉域の VPC                                              ▼
  Argo CD ── ecr のエンドポイント ──→ ECR（gitops/apps）──→ クラスターに適用
     ↑ 6 時間ごとに CronJob が ECR のトークンを取り直す（Pod Identity）
```

- VPC には何も足しません。ECR はもともとエンドポイントで届きます。DNS も `amazonaws.com` を引くだけです。
- 受信の口も要りません。GitHub に届くのは GitHub Actions だけで、AWS 側には push しに来るだけです。
- 「Git が正しい状態」という GitOps の考え方はそのままです。ECR のアーティファクトは、Git の内容を CI が詰めたものです。

**作られるもの**（`enable_argocd = true`）

| もの | 内容 |
|---|---|
| ECR リポジトリ `gitops/apps` | マニフェストを OCI アーティファクトとして置く。タグは付け替えられる（MUTABLE）。最新 50 個だけ残す |
| Argo CD（Helm） | イメージは pull through cache から取る（本体: quay.io → `<ECR>/quay`、redis: `<ECR>/ecr-public`）。SSO の dex は使わない（イメージが ghcr.io にあり、認証情報が要るため） |
| CronJob `ecr-token-refresher` | Argo CD には ECR の認証の仕組みが無いので、6 時間ごとに ECR のトークン（12 時間有効）を取り、Argo CD のリポジトリの Secret を書き換える。権限は Pod Identity で `gitops/apps` の読み取りだけ |
| GitHub Actions 用のロール（`github_repository` を指定したとき） | GitHub の OIDC で、指定したリポジトリの指定したブランチ（既定は main）のワークフローだけが引き受けられる。権限は `gitops/apps` への push だけ |

pull through cache には、Argo CD 用に **Quay（quay.io）** と **registry.k8s.io**（CronJob の kubectl）のルールも追加しています（認証は不要）。

**1. apply する**

```hcl
# terraform.tfvars
enable_argocd     = true
github_repository = "your-org/your-gitops-repo"   # マニフェストを置く GitHub のリポジトリ
# GitHub の OIDC プロバイダがすでにアカウントにあるなら（1 アカウントに 1 つしか作れない）
# github_oidc_provider_arn = "arn:aws:iam::123456789012:oidc-provider/token.actions.githubusercontent.com"
```

```sh
tofu apply -var kube_api_server_override=https://127.0.0.1:8443   # ポートフォワードを張った状態で
# 最初のトークンをすぐに作る（CronJob の初回を待たない）
kubectl -n argocd create job --from=cronjob/ecr-token-refresher ecr-token-init
```

**2. GitHub のリポジトリを準備する**

[`examples/argocd-oci/`](examples/argocd-oci/) をマニフェストのリポジトリにコピーします。

```
your-gitops-repo/
├── .github/workflows/push-manifests.yaml   # examples/argocd-oci/.github/workflows/ から
└── manifests/                              # Argo CD が適用するマニフェスト（ACCOUNT_ID と REGION を置き換える）
```

GitHub のリポジトリの Settings → Secrets and variables → Actions の **Variables** に、次の 3 つを登録します（秘密の値はありません）。

| 名前 | 値 |
|---|---|
| `AWS_ROLE_ARN` | `tofu output -raw github_actions_role_arn` |
| `AWS_REGION` | `ap-northeast-1` |
| `ECR_REPOSITORY` | `tofu output -raw argocd_gitops_repository_url` |

main に push すると、ワークフローが `manifests/` を 1 つのレイヤーにまとめて ECR に push します。タグはコミットの SHA と `main` の 2 つです。

**3. Application を作る**

```sh
sed -e "s/ACCOUNT_ID/$(aws sts get-caller-identity --query Account --output text)/" -e "s/REGION/ap-northeast-1/" \
  examples/argocd-oci/application.yaml | kubectl apply -f -
```

`repoURL: oci://<ECR>/gitops/apps`、`targetRevision: main`、`path: .` を指定しています。

**4. 確認する**

```sh
kubectl -n argocd get applications
kubectl -n argocd get secret argocd-initial-admin-secret -o jsonpath='{.data.password}' | base64 -d; echo
kubectl -n argocd port-forward svc/argocd-server 8080:443   # https://localhost:8080 を開き、admin でログイン
```

**戻すとき**は、戻したいコミットの SHA のタグに `main` を付け直します（`oras tag <ECR>/gitops/apps:<SHA> main`）。Git で revert して push しても同じです。

**注意（未検証の点）**

- 実際の AWS では未検証です（モックの plan のみ確認）。
- 普通のマニフェストを OCI から取る機能は、Argo CD の新しい機能です（このチャートは Argo CD v3.6）。
  リポジトリの Secret の書き方（`type: oci`、`url: oci://...`）は、ドキュメントに宣言的な例が無く、CLI の例から合わせています。
- 付け替えたタグ（`main`）を Argo CD がどの間隔で読み直すかは、ドキュメントに書かれていません。
  反映されない場合は、画面の「Refresh」を押すか、`targetRevision` をコミットの SHA にして CI で書き換える方法にしてください。
- GitHub の Webhook は届かないので、変更の検知はポーリングです（既定は 3 分ごと）。
- CronJob の Role は、Secret の作成（create）を名前で絞れません（Kubernetes の制約）。そのため、`argocd` namespace の Secret を作る権限を持ちます。

### GitHub につなぐほかの方法

今回は ECR に push する方法を実装しましたが、ほかにも次の方法があります。

| 方法 | 閉域のまま | 費用 | 内容 | 向いている場面 |
|---|---|---|---|---|
| **ECR に OCI で push**（実装済み） | ○ | ほぼ $0 | 上の方法 | 閉域を崩したくない場合。おすすめ |
| **CodeCommit にミラー** | ○ | ほぼ $0 | GitHub Actions で CodeCommit に `git push --mirror` し、Argo CD は VPC エンドポイント（`git-codecommit`）経由で Git として取る。Argo CD の設定は普通の Git と同じ | Git のまま使いたい場合。CodeCommit は 2024 年に新規受付を止め、2025 年に再開した経緯があるので、使えるか確認する |
| **プロキシ（Squid などの OSS）** | × | 約 $10/月〜 | パブリックサブネットの EC2 に置き、`github.com` などのドメインだけ許可する。Argo CD の repo-server に `HTTPS_PROXY` を設定する。DNS Firewall の許可リストにも足す | 費用を抑えて GitHub を直接見たい場合 |
| **NAT + AWS Network Firewall** | × | 約 $300/月/AZ〜 | TLS の SNI で `github.com` などだけを許可する | 組織の標準が Network Firewall の場合 |

GitHub の IP アドレスは変わり、ほかのサービスと共用の範囲もあるので、セキュリティグループの IP 制限では絞りにくいです。
プロキシと Network Firewall は「インターネットへの経路が無い」という前提が崩れるので、閉域構成の意味はかなり薄れます。

### HyperPod（`enable_hyperpod = true`）

`envs/eks-hyperpod` と同じく、Helm チャートの取得と Service Quotas の緩和が必要です（[SageMaker HyperPod](#sagemaker-hyperpodenvseks-hyperpod) を参照）。
HyperPod 専用のサブネットとセキュリティグループは `hyperpod.tf` で作ります（[アーキテクチャ](#閉域構成--sagemaker-hyperpodenvseks-privateenable_hyperpod--true)を参照）。

### 注意（未検証の点）

この環境は実際の AWS では apply していません（モックの plan のみ確認）。特に次の点は未検証です。

- **HyperPod の依存コンポーネント（Helm）のイメージ**：リージョンの values で AWS の ECR を指すものは取れますが、
  Docker Hub や nvcr.io を指すもの（Training Operator・MPI Operator・NVIDIA device plugin など）は閉域では取れない可能性があります。
  その場合はイメージを ECR にコピーし、チャートの values で書き換えてください。
- HyperPod ノードに必要なエンドポイント（AWS のドキュメントに一覧が無いため、参考実装に合わせて logs / monitoring を追加）
- LB Controller が TLS 証明書（ACM）を使う場合は `acm` のエンドポイントも必要です
- DNS Firewall の許可リスト：既定の一覧で足りるかは、ALERT のログで確認してください

## コードの読み方（OpenTofu）

ディレクトリ構成は「[構成は 6 つ](#構成は-6-つ)」を参照してください。
共通部分はモジュールに 1 回だけ書き、環境ごとの違いは次のどちらかで表しています。
- **変数を変える**：`eks-custom-networking`、`eks-small-vpc`、`eks-private`
- **環境側にファイルやモジュールを足す**：`eks-gpu` の `gpu.tf`、`eks-hyperpod` と `eks-private` の `module "hyperpod"`

### 環境（`envs/xxx`）のファイル

| ファイル | 役割 |
|---|---|
| `versions.tf` | OpenTofu とプロバイダのバージョン。リモート state（S3）の設定例はコメントで置いている |
| `providers.tf` | AWS・Helm・kubectl プロバイダの設定 |
| `main.tf` | `module "platform"` を呼び出す。共通タグもここで作る |
| `variables.tf` | 環境ごとに変える値（クラスター名、リージョン、アクセスを許可する IP など） |
| `terraform.tfvars.example` | 変数の記入例。コピーして `terraform.tfvars` にする（コミットしない） |
| `outputs.tf` | `tofu output` で見る値 |
| `tests/*.tftest.hcl` | AWS に接続しないモックのテスト |

`providers.tf` の要点:

- AWS プロバイダの `default_tags` で、作るリソースすべてに `Project`・`ManagedBy` タグが自動で付きます。
- Helm と kubectl のプロバイダは、**同じ apply の中で作ったクラスター**（`module.platform.cluster_endpoint`）につなぎます。
- 認証は `aws eks get-token` です。つまり「IAM の認証情報 → アクセスエントリ」の流れです（[IAM の考え方](#iam-の考え方aws-の権限と-kubernetes-の権限)）。
- tofu を実行する人のロールが `cluster_admin_principal_arns` に入っていないと、ここで失敗します。

### モジュール（`modules/eks-platform`）：作られる順番

```
① vpc.tf / nat.tf / small_vpc.tf / security.tf   ネットワーク
        ▼
② iam.tf → eks.tf → pod_security.tf             クラスター本体＋ノード不要のアドオン、namespace のラベル
        ▼
③ custom_networking.tf                          ENIConfig（カスタムネットワーキングのときだけ）
        ▼
④ system_nodes.tf                               システムノード → CoreDNS
        ▼
⑤ karpenter.tf / lb_controller.tf               Helm でコントローラーを入れる → NodePool
```

| ファイル | 内容と見どころ |
|---|---|
| `vpc.tf` | 公式の VPC モジュールを使う。サブネットの CIDR は `cidrsubnet()` で計算する。`local.small_vpc` で切り方を 2 通りに分ける。サブネットのタグ（`kubernetes.io/role/elb`、`karpenter.sh/discovery`）を、LB Controller と Karpenter がサブネットを探すのに使う |
| `nat.tf` | `nat_type = "fck-nat"` のときだけ fck-nat を作る（`count`）。NAT Gateway は VPC モジュール側で作る |
| `small_vpc.tf` | 小さい VPC モードのときだけ作るもの（ルーティング可能なサブネット、プライベート NAT Gateway、オンプレミスへの経路） |
| `security.tf` | フローログ用の S3 バケットとフローログ、S3 ゲートウェイエンドポイント |
| `iam.tf` | Pod Identity の共通の信頼ポリシーと、VPC CNI（aws-node）のロール |
| `eks.tf` | 公式の EKS モジュールを使う。アクセスエントリは変数の ARN の数だけ `for` で作る。アドオンは「ノードがなくても動くもの」だけ（`before_compute = true`）を入れる |
| `custom_networking.tf` | Pod 用サブネットと ENIConfig（`for_each`。無効時は空の map なので何も作られない） |
| `system_nodes.tf` | Karpenter を動かすための Graviton のマネージドノードグループと、CoreDNS |
| `karpenter.tf` | ① `module "karpenter"`：AWS 側のロール・SQS・EventBridge ② `helm_release`：コントローラー本体 ③ `kubectl_manifest`：EC2NodeClass と NodePool |
| `lb_controller.tf` | 公式の IAM ポリシー → ロール → Pod Identity の関連付けを作り、Helm で入れる |
| `dns_firewall.tf` | DNS Firewall のルールグループ・ルール・VPC への関連付けと、DNS クエリログ |
| `private_cluster.tf` | 閉域構成のときだけ: インターフェイスエンドポイントとその SG、ECR pull through cache（ECR Public・Quay・registry.k8s.io・任意で Docker Hub）とノード用の権限 |
| `pod_security.tf` | 既存の namespace に Pod Security Standards のラベルだけを付ける（`server_side_apply` と `apply_only`） |
| `checks.tf` | 変数の組み合わせのチェック（`precondition`） |
| `variables.tf` | すべての変数と既定値。オン・オフできる機能の一覧にもなっている |
| `outputs.tf` | 環境側（`providers.tf`・`gpu.tf`・`hyperpod.tf` など）に渡す値 |

**順番を意識している理由**

- CoreDNS は Pod なので、動かすノードが必要です。そのため EKS モジュールのアドオンには入れず、ノードの後（`system_nodes.tf`）で入れています。
- ノードグループを EKS モジュールの外に出しているのも順番のためです。カスタムネットワーキングでは、ENIConfig ができてからノードを起動しないと、Pod が正しいサブネットから IP を取れません（`depends_on = [kubectl_manifest.eni_config]`）。
- Karpenter と LB Controller は、システムノードと CoreDNS ができてから入れます。

### 環境側に足しているファイル

- `envs/eks-gpu/gpu.tf`
  - GPU 用の EC2NodeClass と NodePool、NVIDIA device plugin を追加します。
  - モジュールの出力（`module.platform.karpenter_node_iam_role_name` など）を受け取って使います。
  - GPU は高いので、0 台から始め、空になったノードだけを消します（`WhenEmpty`）。
- `modules/hyperpod`（`envs/eks-hyperpod` と `envs/eks-private` から呼ぶ）
  - S3（ライフサイクルスクリプト）→ 実行ロール → 依存コンポーネント（Helm）→ HyperPod クラスター の順で作ります。
  - HyperPod には通常の AWS プロバイダのリソースがないため、Cloud Control API の `awscc` プロバイダを使います。
  - サブネットとセキュリティグループは呼び出す側で渡します（`eks-hyperpod` はノードと同じサブネット、`eks-private` は専用サブネット）。
- `envs/eks-private/hyperpod.tf`
  - HyperPod 専用サブネット（100.64.192.0/19）と EFA 用のセキュリティグループを作り、`module "hyperpod"` を `count` で条件付きにしています。
- `envs/eks-private/argocd.tf`
  - Argo CD（Helm）と、GitOps 用の ECR リポジトリ、ECR のトークンを取り直す CronJob、GitHub Actions 用の OIDC のロールを作ります。
  - CronJob は aws-cli（トークンを取る）と kubectl（Secret に書く）の 2 段です。kubectl のイメージにはシェルが無いため、間に emptyDir のファイルを挟みます。
- `envs/eks-private/providers.tf`
  - `kube_api_server_override` を指定すると、Helm / kubectl プロバイダの接続先を SSM ポートフォワードの `127.0.0.1:8443` に変えます。

### よく使っている書き方

| 書き方 | 使いどころ | 例 |
|---|---|---|
| `count = 条件 ? 1 : 0` | 1 つのものを作るか作らないか | `nat.tf`、`lb_controller.tf` |
| `for_each = 条件 ? {...} : {}` | AZ ごとなど複数のものを条件付きで作る。キーが AZ 名なので、AZ を増やしても他が作り直されない | `custom_networking.tf`、`small_vpc.tf` |
| `merge(条件 ? {...} : null, ...)` | オンの設定だけを足し合わせる（`merge` は `null` を無視する） | `eks.tf` の VPC CNI の設定 |
| `cidrsubnet(親, 足すビット数, 番号)` | CIDR を手書きせず計算する。例: `/16` に 4 ビット足して `/20` の i 番目 | `vpc.tf` |
| `setproduct()` | 「ルートテーブル × 宛先 CIDR」の全組み合わせを作る | `small_vpc.tf` |
| `precondition` | 一緒に使えない変数の組み合わせを、plan の時点でエラーにする | `checks.tf` |
| `moved` | リソースの場所（アドレス）を変えても、作り直さずに state を引き継ぐ | `security.tf`、`envs/eks-hyperpod/main.tf` |
| `nullable = false` | 呼び出し側が `null` を渡したら既定値を使う | `variables.tf` の `dns_firewall_allowed_domains` |
| `depends_on` | 参照だけでは表せない順番を指定する | ノード → CoreDNS → Karpenter |
| モジュールの出力を参照する | 参照することで順番を作る | Pod サブネットが `module.vpc.vpc_secondary_cidr_blocks` を参照し、セカンダリ CIDR の追加を待つ |
| `yamlencode()` / ヒアドキュメント | Helm の values や Kubernetes のマニフェストを書く | `lb_controller.tf` / `karpenter.tf` |
| `mock_provider` | AWS に接続せずに plan を評価するテスト | `tests/*.tftest.hcl` |

### 読む順番のおすすめ

1. `envs/eks/main.tf` と `providers.tf`：入口
2. `modules/eks-platform/variables.tf`：何を変えられるか
3. `vpc.tf` → `eks.tf` → `system_nodes.tf` → `karpenter.tf`：基本の流れ
4. `lb_controller.tf`、`iam.tf`、`security.tf`、`dns_firewall.tf`：付け足した機能
5. `custom_networking.tf`、`small_vpc.tf`、`private_cluster.tf`：応用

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
aws elbv2 describe-load-balancers --query 'LoadBalancers[].LoadBalancerName'   # 空になるまで待つ
kubectl delete nodepool --all
kubectl get nodeclaims                # 空になるまで待つ
tofu destroy
```

`envs/account-baseline`（CloudTrail）は EKS を消しても残しておく想定です。消す場合は、先にバケットを空にします（監査ログなので `force_destroy = false` にしています）。

閉域構成（`envs/eks-private`）では、kubectl・tofu ともに SSM ポートフォワードを張ったうえで実行し、
`tofu destroy -var kube_api_server_override=https://127.0.0.1:8443` とします。
ECR pull through cache が自動で作ったリポジトリ（`ecr-public/...`・`quay/...`・`k8s/...`・`docker-hub/...`）は OpenTofu の管理外なので、残ったら消してください。
Argo CD を使っていた場合は、先に Application を消してから destroy します（Argo CD が作ったリソースは OpenTofu の管理外です）。

```sh
aws ecr describe-repositories \
  --query "repositories[?starts_with(repositoryName, 'ecr-public/') || starts_with(repositoryName, 'quay/') || starts_with(repositoryName, 'k8s/') || starts_with(repositoryName, 'docker-hub/')].repositoryName" --output text \
  | tr '\t' '\n' | xargs -I{} aws ecr delete-repository --repository-name {} --force
```

Docker Hub の認証情報のシークレット（`ecr-pullthroughcache/docker-hub`）も OpenTofu の外で作ったものなので、不要なら消してください。

## バージョンアップ

`kubernetes_version` を 1 つずつ上げます。Karpenter は
[互換性表](https://karpenter.sh/docs/upgrading/compatibility/) を確認し、先に `karpenter_version` を上げてください。
AWS Load Balancer Controller は、IAM ポリシー（`policies/`）もあわせて更新します。

## 構成図の更新

構成図は [AWS Architecture Icons](https://aws.amazon.com/jp/architecture/icons/) を使って生成しています。
アイコンパッケージを展開して実行すると、`docs/architecture-*.svg`（EKS のみ・GPU・カスタムネットワーキング・
HyperPod・HyperPod + カスタムネットワーキング・閉域構成・閉域構成 + HyperPod・小さい VPC の 8 枚）を出力します。
アイコンは SVG の中に `<symbol>` として埋め込むので、GitHub の raw ファイル（`raw.githubusercontent.com`）として開いても表示されます
（`data:` URI の画像は、raw ファイルの配信に付く CSP で表示されません）。

```sh
python3 docs/diagram/generate_architecture.py --icons /path/to/Icon-package_xxxx
```
