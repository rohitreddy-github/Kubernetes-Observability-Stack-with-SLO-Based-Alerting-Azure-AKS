#!/usr/bin/env bash
# Download a pinned Helm chart into a folder, unless it is already there.
# Retries, because the connection may be unreliable.
# Usage: fetch-chart.sh <repo-url> <chart> <version> <folder>
set -euo pipefail

repo=$1 chart=$2 version=$3 folder=$4
mkdir -p "$folder"

if [ -s "$folder/$chart-$version.tgz" ]; then
  exit 0
fi

for attempt in 1 2 3 4 5; do
  if helm pull "$chart" --repo "$repo" --version "$version" -d "$folder"; then
    exit 0
  fi
  echo "download of $chart $version failed (attempt $attempt of 5)" >&2
  sleep 3
done
exit 1
