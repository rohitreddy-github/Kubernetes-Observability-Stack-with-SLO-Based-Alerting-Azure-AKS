#!/usr/bin/env bash
# Run a k6 load test as a Job in the cluster and save its output in docs/results/.
# Usage: loadtest.sh <kube-context> <env> baseline|stress|spike [file suffix]
# RATES=500,600,700 changes the steps of the stress test (requests per second).
set -euo pipefail
cd "$(dirname "$0")/.."

context=$1 env=$2 script=$3 suffix=${4:-}
k() { kubectl --context "$context" -n urlshort "$@"; }

[ -f "loadtest/$script.js" ] && [ "$script" != common ] ||
  { echo "SCRIPT must be baseline, stress or spike" >&2; exit 2; }

k create configmap k6-scripts --from-file=loadtest/common.js --from-file="loadtest/$script.js" \
  --dry-run=client -o yaml | k apply -f - >/dev/null
k delete job "k6-$script" --ignore-not-found >/dev/null
started=$(date -u +%Y%m%dT%H%M%SZ)
sed "s/__SCRIPT__/$script/g; s/__RATES__/${RATES:-}/" loadtest/k6-job.yaml | k apply -f -

echo "running $script since $started (UTC)"
# Poll instead of `kubectl wait`, so a failed job is noticed too.
while true; do
  status=$(k get job "k6-$script" -o jsonpath='{.status.conditions[?(@.status=="True")].type}' || true)
  case $status in *Complete* | *Failed*) break ;; esac
  sleep 5
done

out="docs/results/k6-$script-$env$suffix-$started"
k logs "job/k6-$script" | tee "$out.txt" | sed '/^=== SUMMARY JSON ===$/,$d'
sed -i '1i # k6 '"$script"', env='"$env"', started '"$started"' (UTC)' "$out.txt"
echo "job: $status"
echo "saved $out.txt"
case $status in *Failed*) exit 1 ;; esac
