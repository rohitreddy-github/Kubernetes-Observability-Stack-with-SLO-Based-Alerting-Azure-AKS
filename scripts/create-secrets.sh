#!/usr/bin/env bash
# Create the Kubernetes secrets with random passwords, only if they do not exist yet.
# Usage: create-secrets.sh <kube-context>
set -euo pipefail

k() { kubectl --context "$CONTEXT" "$@"; }
CONTEXT=$1

# Uses `create`, not `apply`: if the existence check ever gives a wrong answer, create
# fails instead of replacing the password of a database that is already initialised.
ensure_secret() { # ensure_secret <namespace> <name>   (key=value lines on stdin)
  local ns=$1 name=$2 values
  values=$(cat)
  k create namespace "$ns" --dry-run=client -o yaml | k apply -f - >/dev/null
  if [ -n "$(k -n "$ns" get secret "$name" --ignore-not-found -o name)" ]; then
    echo "secret $ns/$name already exists, keeping it"
  else
    k -n "$ns" create secret generic "$name" --from-env-file=<(echo "$values")
  fi
}

ensure_secret urlshort urlshort-db <<EOF
username=urlshort
password=$(openssl rand -hex 24)
database=urlshort
EOF

ensure_secret monitoring grafana-admin <<EOF
admin-user=admin
admin-password=$(openssl rand -hex 12)
EOF
