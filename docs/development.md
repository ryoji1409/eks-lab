# 開発（コードの読み方・テスト・構成図の更新）

## コードの読み方（OpenTofu）

ディレクトリ構成は「[構成は 6 つ](../README.md#構成は-6-つ)」を参照してください。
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
- 認証は `aws eks get-token` です。つまり「IAM の認証情報 → アクセスエントリ」の流れです（[IAM の考え方](iam.md#iam-の考え方aws-の権限と-kubernetes-の権限)）。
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

## 構成図の更新

構成図は [AWS Architecture Icons](https://aws.amazon.com/jp/architecture/icons/) を使って生成しています。
アイコンパッケージを展開して実行すると、`docs/architecture-*.svg`（EKS のみ・GPU・カスタムネットワーキング・
HyperPod・HyperPod + カスタムネットワーキング・閉域構成・閉域構成 + HyperPod・小さい VPC の 8 枚）を出力します。
Argo CD のロゴは [CNCF のアートワーク](https://github.com/cncf/artwork/blob/main/examples/graduated.md#argo-logos)のものを使います。リポジトリには入れていないので、取得して `--argo-icon` で指定します（省略するとロゴなしで描きます）。
アイコンは SVG の中に `<symbol>` として埋め込むので、GitHub の raw ファイル（`raw.githubusercontent.com`）として開いても表示されます
（`data:` URI の画像は、raw ファイルの配信に付く CSP で表示されません）。

```sh
curl -sSL -o /tmp/argo-icon-color.svg \
  https://raw.githubusercontent.com/cncf/artwork/main/projects/argo/icon/color/argo-icon-color.svg
python3 docs/diagram/generate_architecture.py --icons /path/to/Icon-package_xxxx --argo-icon /tmp/argo-icon-color.svg
```


[← README に戻る](../README.md)
