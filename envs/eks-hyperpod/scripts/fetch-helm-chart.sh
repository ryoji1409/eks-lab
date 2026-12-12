#!/bin/bash
# HyperPod の依存コンポーネント用 Helm チャートを取得する。
# チャートは Helm リポジトリではなく GitHub（aws/sagemaker-hyperpod-cli）で配布されているため、
# 固定リビジョンを clone して OpenTofu の helm_release からローカルパスで参照する。
#
# リビジョンは AWS 公式の CloudFormation テンプレートが使っている値に合わせる:
#   https://github.com/aws/sagemaker-hyperpod-cluster-setup/blob/main/eks/cloudformation/helm-chart-template.yaml
set -euo pipefail

REVISION="${1:-1183324bd804d9d1d47005057480ec6d1d08eed8}"
REPO_ROOT="$(cd "$(dirname "$0")/../../.." && pwd)"
DEST="$REPO_ROOT/.cache/sagemaker-hyperpod-cli"

if [ ! -d "$DEST/.git" ]; then
  git clone https://github.com/aws/sagemaker-hyperpod-cli.git "$DEST"
fi
git -C "$DEST" fetch --quiet origin
git -C "$DEST" checkout --quiet "$REVISION"
echo "HyperPod Helm chart: $DEST/helm_chart/HyperPodHelmChart @ $REVISION"
