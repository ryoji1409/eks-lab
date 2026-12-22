# 閉域構成の使い方（`envs/eks-private`）

インターネットへの経路（IGW・NAT・パブリックサブネット）を作らない構成です。モジュールの `enable_private_cluster = true` で切り替わります。
アドレスの使い方は小さい VPC と同じで、**ノード・Pod・HyperPod・VPC エンドポイントはすべてセカンダリ CIDR（100.64.0.0/16）**に置きます。

| サブネット | CIDR | 置くもの |
|---|---|---|
| Intra（AZ ごと） | 10.0.0.192/28 〜 | コントロールプレーンの X-ENI |
| Routable（AZ ごと） | 10.0.0.0/26 〜 | internal ELB、プライベート NAT Gateway（オンプレミス向け・任意） |
| Node（AZ ごと） | 100.64.0.0/18 〜 | システムノード・Karpenter ノード・Pod・インターフェイスエンドポイントの ENI |
| HyperPod（1 AZ、任意） | 100.64.192.0/19 | HyperPod ノードの ENI |

## 通常の構成との違い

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

## 構築の手順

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

## DNS Firewall を BLOCK にする

既定は `dns_firewall_default_action = "ALERT"` で、許可リストに無いドメインは通したうえで DNS クエリログに記録します。
しばらく動かしてログを確認し、必要なドメインを `dns_firewall_allowed_domains` に足してから `"BLOCK"` にします。

```sh
B=$(tofu output -raw log_bucket)
aws s3 cp "s3://$B/AWSLogs/" /tmp/dnslogs --recursive --exclude "*" --include "*vpcdnsquerylogs*"
# ALERT になった問い合わせのドメインを数える
find /tmp/dnslogs -name '*.gz' -exec gzcat {} + | grep '"firewall_rule_action":"ALERT"' \
  | grep -o '"query_name":"[^"]*"' | sort | uniq -c | sort -rn | head
```

## 自分のアプリのイメージ

- ECR Public にあるイメージは、`<アカウント>.dkr.ecr.ap-northeast-1.amazonaws.com/ecr-public/<元のパス>` に書き換えれば取れます
  （例: `public.ecr.aws/nginx/nginx:stable` → `.../ecr-public/nginx/nginx:stable`）。最初の pull でリポジトリが自動で作られます。
- quay.io と registry.k8s.io のイメージも同じように取れます（`.../quay/<元のパス>`、`.../k8s/<元のパス>`）。
  接頭辞の一覧は `tofu output pull_through_cache_repository_prefixes` で確認できます。
- Docker Hub のイメージは、次の「Docker Hub のイメージを使う」の設定をすると同じように取れます。
  それ以外（ghcr.io など認証が要るもの）は、ルールを足すかイメージを ECR に push してください。
- Helm チャートは tofu を実行する手元の PC が取得するので、取得元はインターネットでかまいません（クラスターに届くのはマニフェストだけです）。

## Docker Hub のイメージを使う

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
- 自動で作られたリポジトリ（`docker-hub/...`）は OpenTofu の管理外です。削除の手順は「[削除](../README.md#削除)」を参照してください。
- 実際の AWS では未検証です（モックの plan のみ確認）。

## Argo CD で GitOps をする（GitHub を直接見ない）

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

[`examples/argocd-oci/`](../examples/argocd-oci/) をマニフェストのリポジトリにコピーします。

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

## GitHub につなぐほかの方法

今回は ECR に push する方法を実装しましたが、ほかにも次の方法があります。

| 方法 | 閉域のまま | 費用 | 内容 | 向いている場面 |
|---|---|---|---|---|
| **ECR に OCI で push**（実装済み） | ○ | ほぼ $0 | 上の方法 | 閉域を崩したくない場合。おすすめ |
| **CodeCommit にミラー** | ○ | ほぼ $0 | GitHub Actions で CodeCommit に `git push --mirror` し、Argo CD は VPC エンドポイント（`git-codecommit`）経由で Git として取る。Argo CD の設定は普通の Git と同じ | Git のまま使いたい場合。CodeCommit は 2024 年に新規受付を止め、2025 年に再開した経緯があるので、使えるか確認する |
| **プロキシ（Squid などの OSS）** | × | 約 $10/月〜 | パブリックサブネットの EC2 に置き、`github.com` などのドメインだけ許可する。Argo CD の repo-server に `HTTPS_PROXY` を設定する。DNS Firewall の許可リストにも足す | 費用を抑えて GitHub を直接見たい場合 |
| **NAT + AWS Network Firewall** | × | 約 $300/月/AZ〜 | TLS の SNI で `github.com` などだけを許可する | 組織の標準が Network Firewall の場合 |

GitHub の IP アドレスは変わり、ほかのサービスと共用の範囲もあるので、セキュリティグループの IP 制限では絞りにくいです。
プロキシと Network Firewall は「インターネットへの経路が無い」という前提が崩れるので、閉域構成の意味はかなり薄れます。

## HyperPod（`enable_hyperpod = true`）

`envs/eks-hyperpod` と同じく、Helm チャートの取得と Service Quotas の緩和が必要です（[SageMaker HyperPod](hyperpod.md#sagemaker-hyperpodenvseks-hyperpod) を参照）。
HyperPod 専用のサブネットとセキュリティグループは `hyperpod.tf` で作ります（[アーキテクチャ](architecture.md#閉域構成--sagemaker-hyperpodenvseks-privateenable_hyperpod--true)を参照）。

## 注意（未検証の点）

この環境は実際の AWS では apply していません（モックの plan のみ確認）。特に次の点は未検証です。

- **HyperPod の依存コンポーネント（Helm）のイメージ**：リージョンの values で AWS の ECR を指すものは取れますが、
  Docker Hub や nvcr.io を指すもの（Training Operator・MPI Operator・NVIDIA device plugin など）は閉域では取れない可能性があります。
  その場合はイメージを ECR にコピーし、チャートの values で書き換えてください。
- HyperPod ノードに必要なエンドポイント（AWS のドキュメントに一覧が無いため、参考実装に合わせて logs / monitoring を追加）
- LB Controller が TLS 証明書（ACM）を使う場合は `acm` のエンドポイントも必要です
- DNS Firewall の許可リスト：既定の一覧で足りるかは、ALERT のログで確認してください

[← README に戻る](../README.md)
