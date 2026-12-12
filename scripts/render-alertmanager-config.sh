#!/usr/bin/env bash
# Render deploy/monitoring/alertmanager-config.yaml from the example, using .env.
set -euo pipefail
cd "$(dirname "$0")/.."

template=deploy/monitoring/alertmanager-config.example.yaml
output=deploy/monitoring/alertmanager-config.yaml

url=""
if [ -f .env ]; then
  # Strip quotes, spaces and Windows line endings.
  url=$(sed -n 's/^SLACK_WEBHOOK_URL=//p' .env | tail -n1 | tr -d "\"' \r")
fi

if [ -z "$url" ]; then
  sed '/# BEGIN SLACK/,/# END SLACK/d' "$template" >"$output"
  echo "alertmanager config: no SLACK_WEBHOOK_URL in .env, alerts are not sent anywhere"
elif [[ $url =~ ^https://hooks\.slack\.com/[A-Za-z0-9/_-]+$ ]]; then
  # sed reads its script from stdin, so the secret does not show up in the process list.
  sed -f - "$template" >"$output" <<<"s|__SLACK_WEBHOOK_URL__|$url|"
  echo "alertmanager config: alerts go to Slack"
else
  echo "SLACK_WEBHOOK_URL in .env does not look like a Slack webhook URL" >&2
  exit 1
fi
