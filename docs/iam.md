# IAM の考え方（AWS の権限と Kubernetes の権限）

IAM は AWS の「**誰が**」「**何を**」「**どのリソースに対して**」してよいかを決める仕組みです。
EKS ではこれに Kubernetes 自身の権限（RBAC）が重なるので、混乱しやすいところです。
このリポジトリでの具体的な設定は「[セキュリティ > IAM](security.md#iam)」を参照してください。

## 登場人物

| 用語 | 何か | たとえると |
|---|---|---|
| IAM ユーザー | 人（やプログラム）に対応する固定のアカウント。パスワードやアクセスキー（長期の鍵）を持つ | 社員証 |
| IAM ロール | 鍵を持たず、**引き受けた（AssumeRole）相手に一時的な鍵を渡す**「役割」 | 作業中だけ借りる入館証 |
| ポリシー | 何をしてよいかを書いた JSON | 入館証に書かれた「入ってよい部屋の一覧」 |
| プリンシパル | AWS を操作する主体（ユーザー、ロール、AWS のサービスなど）の総称 | 入館証を持つ人 |

「ロールを使え」と言われるのは、ロールの鍵が一時的（数分〜数時間で失効）だからです。
アクセスキーは漏れると無効にするまでずっと使えますが、一時的な鍵なら被害が限られます。

## ポリシー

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

## ロールには 2 種類のポリシーが付く

1. **信頼ポリシー**：**誰が**このロールを引き受けてよいか
2. **権限ポリシー**：引き受けた後に**何ができるか**

たとえば VPC CNI 用のロール（`iam.tf`）は、次の 2 つを組み合わせたものです。
- 信頼ポリシー：`pods.eks.amazonaws.com`（EKS Pod Identity の仕組み）だけが引き受けられる
- 権限ポリシー：`AmazonEKS_CNI_Policy`（ENI と IP を操作してよい）

## EKS は 2 階建て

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

## ノードのロールと IMDS

EC2 インスタンス（ノード）にも IAM ロールが付いています。
ノードはその一時的な鍵を **IMDS**（インスタンスの中からだけ見える `169.254.169.254`）から取り出し、クラスターへの参加や ECR からのイメージ取得に使います。

問題は、何もしないと **Pod からも IMDS に届く**ことです。そのままだと、ノードのロールの権限をそのノード上の全 Pod が使えてしまいます。
このリポジトリでは 2 段で防いでいます。

| 対策 | 効果 |
|---|---|
| IMDSv2 必須・hop limit 1 | Pod（コンテナ）からは IMDS に届かない |
| VPC CNI の権限をノードのロールに付けない | 万一 IMDS に届いても、ENI を操作する強い権限はノードのロールにない |

aws-node だけは CNI の権限が必要なので、Pod Identity で aws-node にだけ渡しています。

## IAM Identity Center を使う場合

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

[← README に戻る](../README.md)
