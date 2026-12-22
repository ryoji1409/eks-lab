# GPU（`envs/eks-gpu`）

## 事前準備: GPU インスタンスの上限緩和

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

## 仕組み

- **GPU NodePool**（`gpu.tf`）: g6（L4）/ g5（A10G）/ g4dn（T4）から、Spot 優先で安いものを Karpenter が選びます
- **AMI**: `al2023@latest` を指定すると、GPU インスタンスには NVIDIA ドライバ入りの AL2023 が自動で選ばれます
- **NVIDIA device plugin**（OSS）: GPU を `nvidia.com/gpu` リソースとして Kubernetes に公開します。
  ドライバは AMI に入っているので GPU Operator は不要です

## 動作確認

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

[← README に戻る](../README.md)
