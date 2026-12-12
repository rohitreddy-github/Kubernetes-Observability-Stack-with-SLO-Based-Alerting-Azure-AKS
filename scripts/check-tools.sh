#!/usr/bin/env bash
# Phase 0 prerequisite check. Exits 1 if a required tool is missing.
set -uo pipefail

missing=0

check() { # check <required|optional> <tool> <version command...>
  local need=$1 tool=$2 version
  shift 2
  if ! command -v "$tool" >/dev/null 2>&1; then
    printf '%-10s %-10s\n' "$tool" "MISSING ($need)"
    [ "$need" = required ] && missing=1
    return
  fi
  if version=$("$@" 2>&1); then
    printf '%-10s %s\n' "$tool" "$(head -n1 <<<"$version")"
  else
    printf '%-10s %s\n' "$tool" "FOUND BUT FAILING: $(head -n1 <<<"$version")"
    [ "$need" = required ] && missing=1
  fi
}

echo "OS: $(uname -sr)"
# Asking for the server version also proves the Docker daemon is running.
check required docker docker version --format 'client {{.Client.Version}}, server {{.Server.Version}}'
check required kind kind version
check required kubectl kubectl version --client
check required helm helm version --short
check required terraform terraform version
check required az az version --query '"azure-cli"' -o tsv
check required python3 python3 --version
check required make make --version
check required git git --version
check required jq jq --version
check required curl curl --version
check optional k6 k6 version

# The Azure login is only needed for AKS, not for kind, so it never fails this check.
if command -v az >/dev/null 2>&1; then
  if az account show >/dev/null 2>&1; then
    echo "Azure login: working"
  else
    echo "Azure login: NOT LOGGED IN, run: az login --use-device-code"
  fi
fi

if [ "$missing" -ne 0 ]; then
  echo "RESULT: some required tools are missing or failing."
  exit 1
fi
echo "RESULT: all required tools are available."
