#!/usr/bin/env bash
# Installs the project's command-line tools on Ubuntu 24.04 (WSL2).
# Run it as your normal user. sudo is only used for the apt packages.
# Docker is NOT installed here: it comes from Docker Desktop's WSL integration.
set -euo pipefail

KIND_VERSION=v0.33.0
KUBECTL_VERSION=v1.36.8
HELM_VERSION=v3.22.2
TERRAFORM_VERSION=1.17.3-1
AZURE_CLI_VERSION=2.94.1-1~noble # for Ubuntu 24.04 (noble)

if [ "$(id -u)" -eq 0 ]; then
  echo "Run this as your normal user, not as root." >&2
  exit 1
fi

bin="$HOME/.local/bin" # no sudo needed, and comes before Docker Desktop's kubectl in PATH
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$bin"

fetch() { curl -fsSL --retry 5 --retry-all-errors "$1" -o "$2"; }

echo "== apt packages"
sudo apt-get update
sudo apt-get install -y make git jq curl gnupg python3 python3-venv python3-pip

echo "== terraform"
fetch https://apt.releases.hashicorp.com/gpg "$tmp/hashicorp.asc"
sudo gpg --batch --yes --dearmor -o /usr/share/keyrings/hashicorp.gpg "$tmp/hashicorp.asc"
echo "deb [arch=amd64 signed-by=/usr/share/keyrings/hashicorp.gpg] https://apt.releases.hashicorp.com $(. /etc/os-release && echo "$VERSION_CODENAME") main" |
  sudo tee /etc/apt/sources.list.d/hashicorp.list >/dev/null
sudo apt-get update
sudo apt-get install -y "terraform=$TERRAFORM_VERSION"

echo "== kind"
fetch "https://kind.sigs.k8s.io/dl/$KIND_VERSION/kind-linux-amd64" "$tmp/kind-linux-amd64"
fetch "https://kind.sigs.k8s.io/dl/$KIND_VERSION/kind-linux-amd64.sha256sum" "$tmp/kind.sha256"
(cd "$tmp" && sha256sum -c kind.sha256)
install -m 0755 "$tmp/kind-linux-amd64" "$bin/kind"

echo "== kubectl"
fetch "https://dl.k8s.io/release/$KUBECTL_VERSION/bin/linux/amd64/kubectl" "$tmp/kubectl"
fetch "https://dl.k8s.io/release/$KUBECTL_VERSION/bin/linux/amd64/kubectl.sha256" "$tmp/kubectl.sha256"
echo "$(cat "$tmp/kubectl.sha256")  $tmp/kubectl" | sha256sum -c -
install -m 0755 "$tmp/kubectl" "$bin/kubectl"

echo "== helm"
helm_tar="helm-$HELM_VERSION-linux-amd64.tar.gz"
fetch "https://get.helm.sh/$helm_tar" "$tmp/$helm_tar"
fetch "https://get.helm.sh/$helm_tar.sha256sum" "$tmp/helm.sha256"
(cd "$tmp" && sha256sum -c helm.sha256 && tar -xzf "$helm_tar")
install -m 0755 "$tmp/linux-amd64/helm" "$bin/helm"

echo "== azure cli"
fetch https://packages.microsoft.com/keys/microsoft.asc "$tmp/microsoft.asc"
sudo gpg --batch --yes --dearmor -o /usr/share/keyrings/microsoft.gpg "$tmp/microsoft.asc"
echo "deb [arch=amd64 signed-by=/usr/share/keyrings/microsoft.gpg] https://packages.microsoft.com/repos/azure-cli/ noble main" |
  sudo tee /etc/apt/sources.list.d/azure-cli.list >/dev/null
sudo apt-get update
sudo apt-get install -y "azure-cli=$AZURE_CLI_VERSION"
# Docker Desktop links ~/.azure to the Windows drive, where az cannot set file permissions.
if ! grep -q AZURE_CONFIG_DIR ~/.profile; then
  echo 'export AZURE_CONFIG_DIR="$HOME/.azure-cli"' >>~/.profile
fi

echo
echo "Done. Close and reopen the Ubuntu terminal, then run: make check-tools"
