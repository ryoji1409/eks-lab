# カスタムネットワーキング（`envs/eks-custom-networking`）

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

## OpenTofu として見どころ

| ポイント | 場所 |
|---|---|
| **機能フラグ**: `enable_custom_networking` が false なら `for_each = {}` で何も作らない | `modules/eks-platform/custom_networking.tf` |
| **作成順序**: ENIConfig → システムノード → CoreDNS の順に `depends_on` で並べる。ENIConfig より先にノードが起動すると、そのノードの Pod は通常のサブネットから IP を取ってしまう | `system_nodes.tf` |
| **暗黙の依存**: Pod サブネットの CIDR を `module.vpc.vpc_secondary_cidr_blocks` から計算し、セカンダリ CIDR の関連付けを待たせる | `custom_networking.tf` |
| **アドオン設定**: `configuration_values` に JSON で VPC CNI の環境変数を渡す | `eks.tf` |
| **Karpenter**: `reservedENIs: "1"` で、Pod に使えないプライマリ ENI を max-pods の計算から外す | `karpenter.tf` |

## 確認

```sh
kubectl get eniconfigs                         # AZ 名の ENIConfig が 3 つ
kubectl get pods -A -o wide                    # hostNetwork 以外の Pod の IP が 100.64.x.x
kubectl get nodes -o wide                      # ノードの IP は 10.0.x.x
```

## 注意

- プライマリ ENI を Pod に使わない分、**1 ノードあたりの最大 Pod 数が減ります**（例: t3.medium は 17 → 12）。
  多くの Pod を詰めたい場合は VPC CNI のプレフィックス委任（`ENABLE_PREFIX_DELEGATION`）と組み合わせます
- Pod から VPC 外への通信は、ノードのプライマリ IP（10.0.x.x）に SNAT されてから NAT へ出ます

[← README に戻る](../README.md)
