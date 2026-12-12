#!/usr/bin/env bash
# Experiment 3: half of all API requests return 500.
# Question: how much sooner does the simple threshold alert fire than the SLO burn-rate alert?
source "$(dirname "$0")/lib.sh"

RATE=${RATE:-0.5}
apply_fault() { make -s chaos-errors ENV="$ENV" RATE="$RATE"; }

run_experiment 03-inject-errors 0 1500 "UrlshortHighErrorRate UrlshortAvailabilityBudgetBurnFast"
