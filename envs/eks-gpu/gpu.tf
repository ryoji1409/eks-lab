################################################################################
# GPU ノード（Karpenter）
#
# - GPU を要求する Pod（resources.limits."nvidia.com/gpu"）が来たときだけ起動し、空になれば削除（0 台から）
# - AMI は al2023 エイリアスで、GPU インスタンスには NVIDIA ドライバ入りの AL2023 が自動で選ばれる
# - taint で GPU 以外の Pod が載らないようにする（GPU Pod には toleration が必要）
################################################################################
resource "kubectl_manifest" "gpu_node_class" {
  yaml_body = <<-YAML
    apiVersion: karpenter.k8s.aws/v1
    kind: EC2NodeClass
    metadata:
      name: gpu
    spec:
      role: ${module.platform.karpenter_node_iam_role_name}
      amiSelectorTerms:
        - alias: al2023@latest
      subnetSelectorTerms:
        - tags:
            karpenter.sh/discovery: ${module.platform.cluster_name}
      securityGroupSelectorTerms:
        - tags:
            karpenter.sh/discovery: ${module.platform.cluster_name}
      metadataOptions:
        httpEndpoint: enabled
        httpTokens: required
        httpPutResponseHopLimit: 1
      blockDeviceMappings:
        - deviceName: /dev/xvda
          ebs:
            volumeSize: ${var.gpu_root_volume_size}Gi
            volumeType: gp3
            encrypted: true
            deleteOnTermination: true
      tags:
        karpenter.sh/discovery: ${module.platform.cluster_name}
  YAML

  depends_on = [module.platform]
}

resource "kubectl_manifest" "gpu_node_pool" {
  yaml_body = <<-YAML
    apiVersion: karpenter.sh/v1
    kind: NodePool
    metadata:
      name: gpu
    spec:
      template:
        metadata:
          labels:
            nvidia.com/gpu.present: "true" # NVIDIA device plugin の配置条件
        spec:
          nodeClassRef:
            group: karpenter.k8s.aws
            kind: EC2NodeClass
            name: gpu
          taints:
            - key: nvidia.com/gpu
              value: "true"
              effect: NoSchedule
          expireAfter: 720h
          requirements:
            - key: karpenter.k8s.aws/instance-gpu-manufacturer
              operator: In
              values: ["nvidia"]
            - key: karpenter.k8s.aws/instance-family
              operator: In
              values: ${jsonencode(var.gpu_instance_families)}
            - key: karpenter.sh/capacity-type
              operator: In
              values: ${jsonencode(var.gpu_capacity_types)}
            - key: kubernetes.io/arch
              operator: In
              values: ["amd64"]
      limits:
        nvidia.com/gpu: ${var.gpu_limit}
      disruption:
        # 学習ジョブの途中で詰め替え（統合）されないよう、空になったノードだけを削除する
        consolidationPolicy: WhenEmpty
        consolidateAfter: 5m
  YAML

  depends_on = [kubectl_manifest.gpu_node_class]
}

################################################################################
# NVIDIA k8s-device-plugin（OSS）
# GPU を Kubernetes のリソース nvidia.com/gpu として公開する DaemonSet。
# ドライバとコンテナツールキットは AL2023 NVIDIA AMI に含まれるため GPU Operator は不要。
################################################################################
resource "helm_release" "nvidia_device_plugin" {
  namespace        = "nvidia-device-plugin"
  create_namespace = true
  name             = "nvidia-device-plugin"
  repository       = "https://nvidia.github.io/k8s-device-plugin"
  chart            = "nvidia-device-plugin"
  version          = var.nvidia_device_plugin_version

  # GPU ノードは 0 台から始まるため、DaemonSet の Pod が揃うのを待たない
  wait = false

  depends_on = [module.platform]
}
