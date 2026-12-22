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

これとは別に、アカウント全体で 1 回だけ作るもの（CloudTrail）を `envs/account-baseline` に置いています（「[CloudTrail](docs/security.md#cloudtrailenvsaccount-baseline)」を参照）。

共通部分は `modules/eks-platform`（HyperPod は `modules/hyperpod`）にまとめ、各環境はそれを呼び出すだけです。state も環境ごとに別々です。
コードの中身は「[コードの読み方（OpenTofu）](docs/development.md#コードの読み方opentofu)」で説明しています。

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
└── docs/                        # ドキュメント（下の一覧）と構成図
```

![EKS のみの構成](docs/architecture-eks.svg)

ほかの構成の図は「[アーキテクチャ](docs/architecture.md)」にあります。

## ドキュメント

| 話題 | ファイル | 内容 |
|---|---|---|
| アーキテクチャ | [docs/architecture.md](docs/architecture.md) | 各構成の図、Karpenter の動き |
| コスト | [docs/cost.md](docs/cost.md) | コストパフォーマンスのための選択、費用の目安 |
| セキュリティ | [docs/security.md](docs/security.md) | 入っている対策、IAM、Pod Security Standards、CloudTrail、NetworkPolicy、ログ、DNS Firewall、割り切っているところ |
| IAM の考え方 | [docs/iam.md](docs/iam.md) | AWS の権限と Kubernetes の権限、IAM Identity Center |
| ネットワークの考え方 | [docs/network.md](docs/network.md) | VPC CNI、ENI と IP の上限、100.64.0.0/16、IP アドレスの設計 |
| ロードバランサー | [docs/load-balancer.md](docs/load-balancer.md) | AWS Load Balancer Controller、ELB が作られるサブネット |
| クラスターへのアクセス | [docs/access.md](docs/access.md) | kubectl・UI へのアクセス方法（IP 制限、SSM ポートフォワード、VPN） |
| GPU | [docs/gpu.md](docs/gpu.md) | `envs/eks-gpu` |
| カスタムネットワーキング | [docs/custom-networking.md](docs/custom-networking.md) | `envs/eks-custom-networking` |
| SageMaker HyperPod | [docs/hyperpod.md](docs/hyperpod.md) | `envs/eks-hyperpod` |
| 小さい VPC | [docs/small-vpc.md](docs/small-vpc.md) | `envs/eks-small-vpc` |
| 閉域構成 | [docs/private.md](docs/private.md) | `envs/eks-private`: 構築手順、DNS Firewall、Docker Hub、Argo CD、HyperPod |
| 開発 | [docs/development.md](docs/development.md) | コードの読み方（OpenTofu）、テスト、構成図の更新 |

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
