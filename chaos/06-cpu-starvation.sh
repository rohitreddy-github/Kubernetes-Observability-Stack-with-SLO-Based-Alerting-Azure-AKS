#!/usr/bin/env bash
# Experiment 6: the API gets a lower CPU limit and the stress test runs against it.
# Question: does throttling explain the latency?
source "$(dirname "$0")/lib.sh"

CPU_LIMIT=${CPU_LIMIT:-200m}
apply_fault() {
  k set resources deploy/urlshort-api -c api --limits="cpu=$CPU_LIMIT,memory=256Mi"
  k rollout status deploy/urlshort-api --timeout=3m
  EXTRA="cpu_limit=$CPU_LIMIT"
  bash scripts/loadtest.sh "$CONTEXT" "$ENV" stress "-cpu-$CPU_LIMIT" >/dev/null 2>&1 &
  loadtest=$!
}
revert() {
  kill "$loadtest" 2>/dev/null || true
  k delete job k6-stress --ignore-not-found >/dev/null
  make -s chaos-reset ENV="$ENV" >/dev/null
}

run_experiment 06-cpu-starvation 0 1200 "UrlshortCpuThrottling UrlshortHighLatencyP95"
