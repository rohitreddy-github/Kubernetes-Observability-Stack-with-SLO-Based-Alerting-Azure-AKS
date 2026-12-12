#!/usr/bin/env bash
# Experiment 5: the database is gone for 5 minutes.
# Question: readiness checks the database, so all API pods become NotReady. Do users then get
# 500 errors, or no answer at all? And which alerts notice?
source "$(dirname "$0")/lib.sh"

apply_fault() {
  local t0 i
  t0=$(now)
  k scale sts/postgres --replicas=0
  for i in $(seq 60); do
    [ "$(k get deploy urlshort-api -o jsonpath='{.status.availableReplicas}')" = "" ] && break
    sleep 1
  done
  EXTRA="api_pods_available_after_s=$(seconds_between "$t0" "$(now)"):$(k get deploy urlshort-api -o jsonpath='{.status.availableReplicas}' | grep . || echo 0)"
  say "$EXTRA"
}

run_experiment 05-postgres-down 300 600 "PostgresDown UrlshortHighErrorRate"
