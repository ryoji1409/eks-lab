# 小さい VPC（`envs/eks-small-vpc`）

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

## カスタムネットワーキング（`envs/eks-custom-networking`）との違い

| | カスタムネットワーキング | 小さい VPC |
|---|---|---|
| ノードの IP | プライマリ CIDR | 100.64（非ルーティング） |
| Pod の IP | 100.64（ENIConfig で別サブネット） | ノードと同じサブネット |
| 設定の手間 | ENIConfig・VPC CNI の環境変数・ノードの起動順 | なし（通常の VPC CNI のまま） |
| ノード 1 台あたりの Pod 数 | プライマリ ENI を使えないので減る | 減らない |
| /24 から使う IP | ノード 1 台につき 1 個 | なし |
| HyperPod | 未検証 | そのまま使える（AWS の参考構成と同じ考え方） |

/24 からノードの IP も消費しないので、ノード数が増えても /24 は足りなくなりません。

## オンプレミスにつなぐ場合

Transit Gateway が既にある場合は、`terraform.tfvars` で次を指定します。

```hcl
enable_private_nat_gateway = true                              # 約 $45/月
onprem_cidrs               = ["10.0.0.0/8", "172.16.0.0/12"]
transit_gateway_id         = "tgw-0123456789abcdef0"
```

ノードのルートテーブルに「オンプレミス宛て → プライベート NAT Gateway」、
ルーティング可能なサブネットのルートテーブルに「オンプレミス宛て → Transit Gateway」の経路が作られます。
Transit Gateway 側（オンプレミスからの戻りの経路）は、この VPC の /24 だけを広報すれば足ります。

## 確認

```sh
kubectl get nodes -o wide          # INTERNAL-IP が 100.64.x.x
kubectl get pods -A -o wide        # Pod の IP も 100.64.x.x
tofu output routable_subnets       # オンプレミス向け ELB を置くサブネット
```

## 注意

- `nonroutable_cidr` と `enable_custom_networking` は同時に使えません（どちらもセカンダリ CIDR を使うため、plan でエラーにしています）
- オンプレミス向けの internal ELB は、サブネットのタグ（`kubernetes.io/role/internal-elb`）でルーティング可能なサブネットに作られます。
  ALB はサブネットが /27 以上必要なので、Routable subnet は /26 にしています
- プライベート NAT Gateway は検証用に 1 台（AZ a）です。本番では AZ ごとに置いてください
- 100.64.0.0/10 をオンプレミスで既に使っている場合は、198.19.0.0/16 など別の非ルーティング用の範囲を選びます

[← README に戻る](../README.md)
