#!/usr/bin/env bash
# Experiment 1: delete both API pods at the same moment.
# Question: how fast does Kubernetes recover, and were requests lost?
source "$(dirname "$0")/lib.sh"

apply_fault() {
  local t0
  t0=$(now)
  k delete pod -l app=urlshort-api --wait=false
  sleep 2   # let the Deployment notice before asking for its status
  k rollout status deploy/urlshort-api --timeout=3m
  EXTRA="recovery_s=$(seconds_between "$t0" "$(now)")"
  sleep 20   # let the last failed requests reach the log
  # k6 logs one "Request Failed" warning for every request that got no HTTP response.
  EXTRA+=" generator_failed_requests=$(k logs deploy/traffic-generator --since-time="$t0" | grep -c 'Request Failed' || true)"
  say "$EXTRA"
}

run_experiment 01-kill-api-pods 180 180 ""
