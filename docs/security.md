# セキュリティ

## 入っているもの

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

## IAM

EKS の IAM は「人 → クラスター」「Pod → AWS」「ノード → AWS」の 3 つに分けて考えます。
IAM そのものの説明は「[IAM の考え方](iam.md#iam-の考え方aws-の権限と-kubernetes-の権限)」にあります。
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

## Pod Security Standards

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

## CloudTrail（`envs/account-baseline`）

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

## NetworkPolicy を試す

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

## フローログ・DNS クエリログを見る

どちらも同じ S3 バケットに、数分〜10 分ほどまとめて書かれます。

```sh
B=$(tofu output -raw log_bucket)
aws s3 ls "s3://$B/AWSLogs/" --recursive | grep vpcflowlogs | tail     # フローログ
aws s3 ls "s3://$B/AWSLogs/" --recursive | grep vpcdnsquerylogs | tail # DNS クエリログ
```

## DNS Firewall

VPC の DNS（Route 53 Resolver、VPC の CIDR の +2 番目のアドレス）は、**インターネットへの経路が無い VPC でも**
外部のドメインを名前解決します。そのため、問い合わせるドメイン名にデータを埋め込む **DNS トンネリング**で、
閉域の VPC からでもデータを持ち出せてしまいます。

```
Pod → CoreDNS → Route 53 Resolver（VPC 内）→ インターネットの DNS サーバー
                     ↑ DNS Firewall はここで判定する     ↑ 経路が無くてもここは通る
```

`*.cluster.local`（Service の名前）は CoreDNS がクラスター内で答えるので、DNS Firewall には届きません。

### 何を見ているか

- 対象は、VPC 内から VPC の DNS に届く問い合わせです（オンプレミスから Resolver エンドポイント経由で入ってくる問い合わせも対象）。
- 見ているのは**ドメイン名だけ**です。HTTPS などの通信の中身や、IP アドレスを直接指定した通信は見ません。
- OS や Resolver のキャッシュが答えた問い合わせは DNS Firewall まで届かないので、評価もされません。

### 部品

| 部品 | 中身 | このリポジトリ（`dns_firewall.tf`） |
|---|---|---|
| ドメインリスト | ドメインの一覧（`*.amazonaws.com` のようなワイルドカード可） | `allowed`（許可リスト）、`all`（`*` = すべて） |
| ルール | ドメインリスト（または脅威の検知）＋ アクション ＋ 優先度 | 100 トンネリング / 110 DGA / 200 許可 / 300 それ以外 |
| ルールグループ | ルールの束 | 1 つ（`<クラスター名>-dns-firewall`） |
| 関連付け | ルールグループを VPC に付ける。関連付けごとに優先度を持つ | 優先度 101 |

脅威を検知するルール（DNS Firewall Advanced）は、ドメインリストではなく問い合わせの形から DNS トンネリングや DGA を判定します。
使えるアクションは BLOCK と ALERT だけです（ALLOW は不可）。

### 評価の順番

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

### 例（閉域構成・`dns_firewall_default_action = "ALERT"`）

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

### 気をつけるところ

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

## 割り切っているところ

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

[← README に戻る](../README.md)
