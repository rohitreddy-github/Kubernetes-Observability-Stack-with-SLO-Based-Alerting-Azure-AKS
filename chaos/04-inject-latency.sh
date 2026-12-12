#!/usr/bin/env bash
# Experiment 4: every API request takes 500 ms longer.
# Question: how fast do the latency alerts fire?
source "$(dirname "$0")/lib.sh"

MS=${MS:-500}
apply_fault() { make -s chaos-latency ENV="$ENV" MS="$MS"; }

run_experiment 04-inject-latency 0 1500 "UrlshortHighLatencyP95 UrlshortLatencyBudgetBurnFast"
