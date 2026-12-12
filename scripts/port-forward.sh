#!/usr/bin/env bash
# Run port-forwards in the background. Usage: port-forward.sh start <kube-context> | stop
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .run

stop() {
  local f
  for f in .run/pf-*.pid; do
    [ -e "$f" ] || continue
    kill -- "-$(cat "$f")" 2>/dev/null || true   # the whole group: loop and kubectl
    rm -f "$f"
  done
}

start() { # start <context> <name> <namespace> <service> <local:remote>
  # Skip services that are not installed yet.
  kubectl --context "$1" -n "$3" get service "$4" >/dev/null 2>&1 || return 0
  # Restart the forward if it drops, which happens whenever its pod is replaced.
  # setsid puts the loop and kubectl in their own process group, so stop() can end both.
  setsid bash -c 'while true; do kubectl --context "$1" -n "$2" port-forward "svc/$3" "$4"; sleep 1; done' \
    _ "$1" "$3" "$4" "$5" >".run/pf-$2.log" 2>&1 </dev/null &
  echo $! >".run/pf-$2.pid"
  echo "$2: http://localhost:${5%%:*}"
}

case ${1:-} in
  start)
    stop
    start "$2" api urlshort urlshort-api 8080:80
    start "$2" grafana monitoring kps-grafana 3000:80
    start "$2" prometheus monitoring kps-kube-prometheus-stack-prometheus 9090:9090
    start "$2" alertmanager monitoring kps-kube-prometheus-stack-alertmanager 9093:9093
    ;;
  stop) stop ;;
  *) echo "usage: $0 start <kube-context> | stop" >&2; exit 2 ;;
esac
