# クラスターへのアクセス（オンプレミスと接続しない場合）

オンプレミスとの接続（Transit Gateway・VPN・Direct Connect）が認められない場合に、
kubectl や Argo CD などの UI へアクセスする方法です。

## kubectl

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

## Argo CD などの UI（LB Service）

| 方法 | 仕組み | 向いている場面 |
|---|---|---|
| **① `kubectl port-forward`** | `kubectl -n argocd port-forward svc/argocd-server 8080:443` で `https://localhost:8080` を開く | kubectl が使えればすぐ使える。LB は不要。**検証ならこれで十分** |
| **② SSM ポートフォワードで internal LB へ** | kubectl の②と同じ方法で、宛先を internal NLB の DNS 名にする | kubectl を使わない人にも UI を見せたい場合 |
| **③ internet-facing ALB + 認証** | ALB に ACM の証明書を付けて HTTPS にし、`loadBalancerSourceRanges` で送信元 IP を絞る。ログインは Argo CD の SSO（Dex / OIDC） | チームで常用する場合。IP 制限と SSO の二重で守る |
| **④ VPN** | VPN の中から internal LB に直接つなぐ | kubectl の④と同じ環境をそのまま使える |

Cloudflare Tunnel のような外向きトンネルのサービスもありますが、外部の SaaS を経由するので、組織のポリシーで認められているか確認してください。

## おすすめ

- **検証中**: kubectl は①（IP 制限）、UI は `kubectl port-forward`。追加の費用はかからない
- **API を完全にプライベートにするなら**: kubectl の②（SSM ポートフォワード）。受け付けるポートを開けず、AWS の基盤の機能だけで済む（`envs/eks-private` はこの形）
- **チームで常用するなら**: WireGuard などの VPN（OSS）か、ALB + SSO

「オンプレミスとの接続」は禁止でも、「手元の PC からインターネット経由で、IP を絞った公開エンドポイントにアクセスする」のは認められていることが多いです。
どこまで許されるかは組織の情報セキュリティの方針次第なので、確認しておくと安心です。

[← README に戻る](../README.md)
