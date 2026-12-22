# ロードバランサー（AWS Load Balancer Controller）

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

## ELB が作られるサブネット

コントローラーはサブネットのタグで作る先を決めます（OpenTofu 側でタグを付けています）。

| scheme | タグ | 通常の構成 | 小さい VPC（`eks-small-vpc`） | 閉域構成（`eks-private`） |
|---|---|---|---|---|
| internet-facing | `kubernetes.io/role/elb` | Public subnet | Public subnet（100.64.192.0/24 など） | 作れない（パブリックサブネットなし） |
| internal | `kubernetes.io/role/internal-elb` | Private subnet（ノードと同じ） | Routable subnet（10.0.0.0/26 など）。**オンプレミスから届く** | Routable subnet（小さい VPC と同じ） |

## 試す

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

## 注意

- NLB は 1 つあたり約 $18/月 + 通信量に応じた料金がかかります。試したら消してください
- コントローラーが作った ELB・セキュリティグループは OpenTofu の管理外です。`tofu destroy` の前に Service・Ingress を消し、
  ELB が消えたことを確認してください（コントローラーを先に消すと ELB が残り、VPC を削除できません）
- バージョンを上げるときは、同じバージョンの[公式 IAM ポリシー](https://github.com/kubernetes-sigs/aws-load-balancer-controller/blob/main/docs/install/iam_policy.json)で
  `policies/aws-load-balancer-controller.json` も更新してください

[← README に戻る](../README.md)
