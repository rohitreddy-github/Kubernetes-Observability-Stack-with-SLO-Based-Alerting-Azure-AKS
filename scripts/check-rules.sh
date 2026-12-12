#!/usr/bin/env bash
# Render the Prometheus rules from the Helm chart, then validate and unit-test them with
# promtool, which runs from the Prometheus image so nothing extra has to be installed.
set -euo pipefail
cd "$(dirname "$0")/.."

IMAGE=$1
CHART=deploy/helm/urlshort
out=.run/rules
mkdir -p "$out"

# A PrometheusRule keeps the plain Prometheus rule groups under `spec:`.
echo "groups:" >"$out/rules.yaml"
for file in "$CHART"/templates/prometheusrule-*.yaml; do
  helm template urlshort "$CHART" --set api.image.tag=lint --set monitoring.enabled=true \
    -s "templates/$(basename "$file")" |
    sed -n '/^  groups:/,$p' | sed -e 1d -e 's/^  //' >>"$out/rules.yaml"
done
cp deploy/monitoring/alert-rules-test.yaml "$out/test.yaml"

# The files go in through stdin: bind mounts from /mnt/c are awkward with spaces in the path.
tar -C "$out" -cf - rules.yaml test.yaml |
  docker run --rm -i --entrypoint sh -w /tmp "$IMAGE" -c \
    'tar -xf - && promtool check rules rules.yaml && promtool test rules test.yaml'
