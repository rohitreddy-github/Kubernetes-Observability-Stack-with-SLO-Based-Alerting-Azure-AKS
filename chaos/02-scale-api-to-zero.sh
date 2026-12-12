#!/usr/bin/env bash
# Experiment 2: the API is completely gone for 5 minutes.
# Question: how fast is a total outage detected?
#
# INHIBITION=1 injects errors until UrlshortHighErrorRate fires, and only then removes the
# API. Without that there is nothing to inhibit: an API that is gone records no errors.
source "$(dirname "$0")/lib.sh"

name=02-scale-api-to-zero
[ -z "${INHIBITION:-}" ] || name=02b-inhibition

apply_fault() {
  if [ -n "${INHIBITION:-}" ]; then
    make -s chaos-errors ENV="$ENV" RATE=0.5
    until firing | grep -qx UrlshortHighErrorRate; do sleep "$POLL_SECONDS"; done
    EXTRA="errors_injected_first=yes scaled_to_zero=$(now)"
    say "$EXTRA"
  fi
  k scale deploy/urlshort-api --replicas=0
}

run_experiment "$name" 300 600 "UrlshortApiDown"
