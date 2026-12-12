#!/bin/bash
# HyperPod のノード作成時に実行されるライフサイクルスクリプト（OnCreate）。
# 検証用の最小構成: ログを残すだけ。
#
# 本格的に使う場合は、AWS のサンプル（containerd / kubelet のデータを /opt/sagemaker の
# 追加ボリュームへ移す設定など）を参考にする:
#   https://github.com/awslabs/awsome-distributed-ai （1.architectures/7.sagemaker-hyperpod-eks/LifecycleScripts/base-config）
set -euxo pipefail

LOG_FILE="/var/log/provision/provisioning.log"
mkdir -p "$(dirname "$LOG_FILE")"

{
  echo "[start] on_create.sh $(date -Is)"
  echo "hostname: $(hostname)"
  df -h
  echo "[stop] on_create.sh $(date -Is)"
} | tee -a "$LOG_FILE"
