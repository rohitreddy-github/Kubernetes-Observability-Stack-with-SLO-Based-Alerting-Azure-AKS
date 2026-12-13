#!/usr/bin/env bash
# Fetch the AKS kubeconfig and check that the cluster is usable.
# Usage: aks-bootstrap.sh <resource-group> <cluster> <context>
set -euo pipefail
CONTEXT=$3

k() { kubectl --context "$CONTEXT" "$@"; }

az aks get-credentials --resource-group "$1" --name "$2" --context "$CONTEXT" --overwrite-existing
k wait --for=condition=Ready nodes --all --timeout=5m
k get nodes -o wide
k get storageclass managed-csi
