#!/usr/bin/env bash
# Xoá cluster kind (mất luôn dữ liệu Postgres trong cluster)
set -euo pipefail
kind delete cluster --name "${CLUSTER_NAME:-devops-sample-app}"
