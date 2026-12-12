#!/usr/bin/env bash
# Shared helpers for the failure experiments. Source this file; do not run it.
# ENV=kind|eks selects the cluster (default kind).
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

ENV=${ENV:-kind}
case $ENV in
  kind) CONTEXT=kind-obs ;;
  eks) CONTEXT=obs-eks ;;
  *) echo "ENV must be kind or eks" >&2; exit 2 ;;
esac

LOG=docs/results/chaos-log.csv
POLL_SECONDS=5
PROM=http://localhost:19090   # own ports, so `make port-forward` can run at the same time
AM=http://localhost:19093
OURS='alertname=~"Urlshort.*|PostgresDown"'

k() { kubectl --context "$CONTEXT" -n urlshort "$@"; }
now() { date -u +%Y-%m-%dT%H:%M:%SZ; }
say() { echo "$(now) $*"; }
seconds_between() { echo $(($(date -d "$2" +%s) - $(date -d "$1" +%s))); }

# --- port-forwards, stopped again when the script exits ---
forwards=()
forward() { # forward <service> <local:remote>
  setsid bash -c 'while true; do kubectl --context "$1" -n monitoring port-forward "svc/$2" "$3"; sleep 1; done' \
    _ "$CONTEXT" "$1" "$2" >/dev/null 2>&1 </dev/null &
  forwards+=($!)
}
start_forwards() {
  forward kps-kube-prometheus-stack-prometheus 19090:9090
  forward kps-kube-prometheus-stack-alertmanager 19093:9093
  local i
  for i in $(seq 30); do
    curl -sf "$PROM/-/ready" >/dev/null && curl -sf "$AM/-/ready" >/dev/null && return 0
    sleep 1
  done
  echo "cannot reach Prometheus and Alertmanager" >&2
  return 1
}

EXTRA=""      # an experiment can add space-separated key=value notes for the CSV here
reverted=yes
cleanup() {
  local pid
  for pid in "${forwards[@]}"; do kill -- "-$pid" 2>/dev/null || true; done
  if [ "$reverted" = no ]; then
    echo "stopped early: undoing the fault" >&2
    revert || echo "REVERT FAILED, run: make chaos-reset ENV=$ENV" >&2
  fi
}
trap cleanup EXIT
trap 'exit 130' INT TERM

# --- Prometheus and Alertmanager queries ---
prom() { curl -sf --max-time 10 -G "$PROM/api/v1/query" --data-urlencode "query=$1"; }
prom_value() { prom "$1" | jq -r '.data.result[0].value[1] // "none"'; }
firing() { prom "ALERTS{$OURS,alertstate=\"firing\"}" | jq -r '.data.result[].metric.alertname' | sort -u; }
inhibited() {
  curl -sf --max-time 10 "$AM/api/v2/alerts" |
    jq -r '.[] | select(.status.inhibitedBy | length > 0) | .labels.alertname' | sort -u
}

# Undo every kind of fault. An experiment can override this.
revert() { make -s chaos-reset ENV="$ENV" >/dev/null; }

# run_experiment <name> <min_seconds> <max_seconds> <expected alerts, space separated>
# The calling script must define apply_fault(). The fault stays active until every expected
# alert has fired and <min_seconds> have passed, or until <max_seconds>.
run_experiment() {
  local name=$1 min=$2 max=$3 expected=$4
  local -A fired=() resolved=() was_inhibited=()
  local start applied reverted_at burn_before list alert phase=fault last elapsed slept=""

  start_forwards
  list=$(firing)
  if [ -n "$list" ]; then
    echo "alerts are already firing, wait until they resolve: $(echo $list)" >&2
    exit 1
  fi
  # A burn rate left over from an earlier experiment makes the next alert fire sooner.
  burn_before="errors_1h=$(prom_value urlshort:sli_errors:ratio_rate1h) slow_1h=$(prom_value urlshort:sli_slow:ratio_rate1h)"

  start=$(now)
  say "START $name (env=$ENV, expecting: ${expected:-no alert}, $burn_before)"
  reverted=no
  apply_fault
  applied=$(now)
  say "fault applied"

  last=$(date +%s)
  while true; do
    sleep "$POLL_SECONDS"
    # A large jump between two polls means the machine slept, so the timings are useless.
    if [ $(($(date +%s) - last)) -gt 60 ]; then
      slept="INVALID_machine_slept "
      say "WARNING: no poll for $(($(date +%s) - last)) s. The machine probably slept; repeat this experiment."
    fi
    last=$(date +%s)
    list=$(firing) || { say "Prometheus did not answer, trying again"; continue; }

    for alert in $list; do
      if [ -z "${fired[$alert]:-}" ]; then
        fired[$alert]=$(now)
        say "FIRING   $alert (+$(seconds_between "$start" "${fired[$alert]}") s)"
      fi
      unset "resolved[$alert]"
    done
    for alert in "${!fired[@]}"; do
      if [ -z "${resolved[$alert]:-}" ] && ! grep -qx "$alert" <<<"$list"; then
        resolved[$alert]=$(now)
        say "RESOLVED $alert"
      fi
    done
    for alert in $(inhibited || true); do
      if [ -z "${was_inhibited[$alert]:-}" ]; then
        was_inhibited[$alert]=1
        say "INHIBITED $alert"
      fi
    done

    elapsed=$(seconds_between "$start" "$(now)")
    if [ "$phase" = fault ]; then
      local waiting=no
      for alert in $expected; do [ -n "${fired[$alert]:-}" ] || waiting=yes; done
      if { [ "$waiting" = no ] && [ "$elapsed" -ge "$min" ]; } || [ "$elapsed" -ge "$max" ]; then
        say "reverting the fault after $elapsed s"
        revert
        reverted=yes
        reverted_at=$(now)
        phase=recovery
        say "fault reverted"
      fi
    elif [ -z "$list" ]; then
      break
    elif [ "$(seconds_between "$reverted_at" "$(now)")" -gt 2400 ]; then
      say "giving up: some alerts are still firing 40 min after the revert"
      break
    fi
  done

  # --- one CSV line per alert ---
  [ -f "$LOG" ] || echo "experiment,start_utc,alert,fired_utc,resolved_utc,notes" >"$LOG"
  local common="${slept}env=$ENV applied=$applied reverted=$reverted_at $burn_before inhibited=$(echo "${!was_inhibited[@]}" | tr ' ' '+') $EXTRA"
  for alert in $expected; do
    [ -n "${fired[$alert]:-}" ] || echo "$name,$start,$alert,DID_NOT_FIRE,,$common" >>"$LOG"
  done
  [ ${#fired[@]} -gt 0 ] || [ -n "$expected" ] || echo "$name,$start,none,,,$common" >>"$LOG"
  for alert in "${!fired[@]}"; do
    echo "$name,$start,$alert,${fired[$alert]},${resolved[$alert]:-NOT_RESOLVED},time_to_fire_s=$(seconds_between "$start" "${fired[$alert]}") $common" >>"$LOG"
  done
  say "DONE $name, results added to $LOG"
}
