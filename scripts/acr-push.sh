#!/usr/bin/env bash
# Build the API image for the AKS nodes and push it. Skips a tag that already exists,
# because ACR Basic would let us overwrite it.
# Usage: acr-push.sh <acr-login-server> <image> <tag>
set -euo pipefail
cd "$(dirname "$0")/.."
server=$1 image=$2 tag=$3
registry=${server%%.*}

repos=$(az acr repository list --name "$registry" -o tsv)
if grep -qx "$image" <<<"$repos"; then
  tags=$(az acr repository show-tags --name "$registry" --repository "$image" -o tsv)
  if grep -qx "$tag" <<<"$tags"; then
    echo "$server/$image:$tag already exists, skipping"
    exit 0
  fi
fi

az acr login --name "$registry"
docker buildx build --platform linux/amd64 --load -t "$server/$image:$tag" app
for try in 1 2 3 4 5; do
  docker push "$server/$image:$tag" && exit 0
  echo "push failed (try $try of 5)" >&2
  sleep 5
done
exit 1
