SHELL := /bin/bash
.DEFAULT_GOAL := help

# Targets are added phase by phase; see PROGRESS.md.

.PHONY: help
help: ## List targets
	@grep -hE '^[a-zA-Z0-9_<>-]+:.*## ' $(firstword $(MAKEFILE_LIST)) | awk 'BEGIN {FS = ":.*## "} {printf "  %-22s %s\n", $$1, $$2}'
	@printf "  %-22s %s\n" "chaos-1 ... chaos-6" "Run a failure experiment and log the results (ENV=...)"

.PHONY: check-tools
check-tools: ## Check that all prerequisite tools are installed
	@bash scripts/check-tools.sh

# The virtualenv lives in the Linux home folder: pip cannot chmod files on /mnt/c.
VENV ?= $(HOME)/.venvs/k8s-observability-slo
PY := $(VENV)/bin/python
IMAGE := urlshort-api
# The image tag is the last commit that changed app/, so commits that only touch docs or
# the chart do not force a new image.
# safe.directory: in WSL, git distrusts folders on the Windows drive. This trusts only
# this folder, for this one command, without touching the user's git config.
TAG ?= $(or $(shell git -c safe.directory="$(CURDIR)" log -1 --format=%h -- app 2>/dev/null),dev)

# Every cluster command names its context, so ENV=kind can never touch AKS or vice versa.
ENV ?= kind
KIND_CLUSTER := obs
AKS_CLUSTER := obs-aks
ifeq ($(ENV),kind)
  CONTEXT := kind-$(KIND_CLUSTER)
else ifeq ($(ENV),aks)
  CONTEXT := $(AKS_CLUSTER)
else
  $(error ENV must be kind or aks)
endif
KUBECTL := kubectl --context $(CONTEXT)
HELM := helm --kube-context $(CONTEXT)
CHART := deploy/helm/urlshort

$(VENV)/.installed: app/requirements.txt app/requirements-dev.txt
	python3 -m venv $(VENV)
	$(PY) -m pip install -q -r app/requirements-dev.txt
	touch $@

.PHONY: dev-up
dev-up: ## Run the app and Postgres with docker compose (localhost:8000)
	docker compose up -d --build --wait

.PHONY: dev-down
dev-down: ## Stop docker compose (keeps the database volume)
	docker compose down

.PHONY: test
test: $(VENV)/.installed ## Run pytest against a real Postgres
	docker compose up -d --wait postgres
	cd app && $(PY) -m pytest -q -p no:cacheprovider

.PHONY: build
build: ## Build the API image, tagged with the git short SHA
	docker build -t $(IMAGE):$(TAG) app

# Same version as the Prometheus that kube-prometheus-stack installs.
PROMTOOL_IMAGE := quay.io/prometheus/prometheus:v3.17.0
RUFF := $(VENV)/bin/ruff
RUFF_FLAGS := --no-cache --line-length 100

.PHONY: lint
lint: $(VENV)/.installed tf-init ## Run static checks
	$(TF) fmt -check
	$(TF) validate
	$(RUFF) check $(RUFF_FLAGS) --select E,F,I,B,UP app
	$(RUFF) format $(RUFF_FLAGS) --check app
	helm lint $(CHART) --set api.image.tag=lint
	helm template urlshort $(CHART) -f $(CHART)/values-kind.yaml --set api.image.tag=lint >/dev/null
	helm template urlshort $(CHART) -f $(CHART)/values-aks.yaml --set api.image.tag=lint >/dev/null
	bash scripts/check-rules.sh $(PROMTOOL_IMAGE)

# State, plan and providers live in the Linux home folder (chmod fails on /mnt/c).
TERRAFORM ?= terraform
TF_DIR := infra/terraform
TF_STATE_DIR := $(HOME)/.local/share/k8s-observability-slo
export TF_DATA_DIR := $(HOME)/.cache/k8s-observability-slo/tfdata
TF := $(TERRAFORM) -chdir=$(TF_DIR)

.PHONY: tf-init
tf-init: ## Download the Terraform provider and set up local state
	@mkdir -p -m 700 $(TF_STATE_DIR)
	$(TF) init -input=false -lockfile=readonly -backend-config="path=$(TF_STATE_DIR)/terraform.tfstate"

.PHONY: tf-plan
tf-plan: tf-init ## Show what Terraform would create and save the plan (changes nothing)
	$(TF) plan -input=false -out=$(TF_STATE_DIR)/tfplan

.PHONY: tf-apply
tf-apply: ## Apply the saved plan. CREATES BILLABLE RESOURCES; asks for "yes"
	@echo "WARNING: this creates billable Azure resources. They cost money until destroyed (docs: PROGRESS.md)."
	@read -r -p "Type yes to apply the saved plan: " a; test "$$a" = yes || { echo "aborted"; exit 1; }
	$(TF) apply $(TF_STATE_DIR)/tfplan

.PHONY: tf-destroy
tf-destroy: ## Delete all Azure resources of this project; asks for "yes"
	@echo "WARNING: this deletes the cluster, registry and budget. Data in the cluster is lost."
	@echo "Uninstall the Helm releases and delete the PVCs first, or their disks may be left behind."
	@read -r -p "Type yes to destroy: " a; test "$$a" = yes || { echo "aborted"; exit 1; }
	$(TF) destroy -auto-approve

.PHONY: aks-bootstrap
aks-bootstrap: ## Fetch the AKS kubeconfig (context obs-aks) and check nodes and storage class
	@rg=$$($(TF) output -raw resource_group) && name=$$($(TF) output -raw cluster_name) \
		&& bash scripts/aks-bootstrap.sh "$$rg" "$$name" $(AKS_CLUSTER)

.PHONY: acr-push
acr-push: ## Build the image for linux/amd64 and push it to ACR (skips an existing tag)
	@server=$$($(TF) output -raw acr_login_server) && bash scripts/acr-push.sh "$$server" $(IMAGE) $(TAG)

.PHONY: azure-leftovers
azure-leftovers: ## Check that teardown left nothing of this project in Azure (read-only)
	@bash scripts/azure-leftovers.sh

.PHONY: clean
clean: port-forward-stop kind-down dev-down ## Remove the local kind cluster and stop docker compose

.PHONY: kind-up
kind-up: ## Create the local kind cluster (skips if it exists)
	@kind get clusters 2>/dev/null | grep -qx $(KIND_CLUSTER) && echo "kind cluster $(KIND_CLUSTER) already exists" \
		|| kind create cluster --config deploy/kind/kind-config.yaml --wait 3m

.PHONY: kind-down
kind-down: ## Delete the local kind cluster
	kind delete cluster --name $(KIND_CLUSTER)

.PHONY: kind-load
kind-load: build ## Build the image and load it into kind
	kind load docker-image $(IMAGE):$(TAG) --name $(KIND_CLUSTER)

.PHONY: secrets
secrets: ## Create Kubernetes secrets if missing (ENV=kind|aks)
	@bash scripts/create-secrets.sh $(CONTEXT)

KPS_VERSION := 96.2.1
PG_EXPORTER_VERSION := 8.4.0
PROM_REPO := https://prometheus-community.github.io/helm-charts
# In the Linux home folder: helm cannot chmod files on /mnt/c.
CHARTS := $(HOME)/.cache/k8s-observability-slo/charts
KPS_VALUES := -f deploy/monitoring/kube-prometheus-stack-values.yaml -f deploy/monitoring/alertmanager-config.yaml
ifeq ($(ENV),aks)
  KPS_VALUES += -f deploy/monitoring/kube-prometheus-stack-values-aks.yaml
endif

.PHONY: alertmanager-config
alertmanager-config: ## Render the Alertmanager config from .env (SLACK_WEBHOOK_URL)
	@bash scripts/render-alertmanager-config.sh

.PHONY: deploy-monitoring
deploy-monitoring: secrets alertmanager-config ## Install the monitoring stack and Postgres exporter (ENV=kind|aks)
	@bash scripts/fetch-chart.sh $(PROM_REPO) kube-prometheus-stack $(KPS_VERSION) $(CHARTS)
	@bash scripts/fetch-chart.sh $(PROM_REPO) prometheus-postgres-exporter $(PG_EXPORTER_VERSION) $(CHARTS)
	$(HELM) upgrade --install kps $(CHARTS)/kube-prometheus-stack-$(KPS_VERSION).tgz \
		--namespace monitoring $(KPS_VALUES) --wait --timeout 15m
	$(HELM) upgrade --install postgres-exporter $(CHARTS)/prometheus-postgres-exporter-$(PG_EXPORTER_VERSION).tgz \
		--namespace urlshort -f deploy/monitoring/postgres-exporter-values.yaml --wait --timeout 5m

.PHONY: grafana-password
grafana-password: ## Print the Grafana admin password (ENV=kind|aks)
	@$(KUBECTL) -n monitoring get secret grafana-admin -o jsonpath='{.data.admin-password}' | base64 -d; echo

.PHONY: deploy-app
deploy-app: secrets ## Install or upgrade the app chart (ENV=kind|aks)
ifeq ($(ENV),aks)
	server=$$($(TF) output -raw acr_login_server) \
		&& $(HELM) upgrade --install urlshort $(CHART) --namespace urlshort -f $(CHART)/values-aks.yaml \
			--set api.image.repository="$$server/$(IMAGE)" --set api.image.tag=$(TAG) --wait --timeout 10m
else
	$(HELM) upgrade --install urlshort $(CHART) --namespace urlshort \
		-f $(CHART)/values-kind.yaml --set api.image.tag=$(TAG) --wait --timeout 5m
endif

.PHONY: port-forward
port-forward: ## Start port-forwards in the background (ENV=kind|aks)
	@bash scripts/port-forward.sh start $(CONTEXT)

.PHONY: port-forward-stop
port-forward-stop: ## Stop the background port-forwards
	@bash scripts/port-forward.sh stop

# --reuse-values keeps the image and settings that are running now.
.PHONY: chaos-reset
chaos-reset: ## Undo all fault injection: chaos env vars, replicas and limits back to the chart
	$(HELM) upgrade urlshort $(CHART) --namespace urlshort --reuse-values --wait --timeout 5m

.PHONY: chaos-errors
chaos-errors: ## Make a share of API requests fail, e.g. RATE=0.5
	@test -n "$(RATE)" || { echo "usage: make chaos-errors RATE=0.5"; exit 2; }
	$(KUBECTL) -n urlshort set env deploy/urlshort-api CHAOS_ERROR_RATE=$(RATE)
	$(KUBECTL) -n urlshort rollout status deploy/urlshort-api --timeout=3m

.PHONY: chaos-latency
chaos-latency: ## Add latency to every API request, e.g. MS=500
	@test -n "$(MS)" || { echo "usage: make chaos-latency MS=500"; exit 2; }
	$(KUBECTL) -n urlshort set env deploy/urlshort-api CHAOS_LATENCY_MS=$(MS)
	$(KUBECTL) -n urlshort rollout status deploy/urlshort-api --timeout=3m

.PHONY: chaos-1 chaos-2 chaos-3 chaos-4 chaos-5 chaos-6
chaos-1 chaos-2 chaos-3 chaos-4 chaos-5 chaos-6: chaos-%:
	ENV=$(ENV) bash chaos/0$*-*.sh

.PHONY: loadtest
loadtest: ## Run a k6 load test in the cluster: SCRIPT=baseline|stress|spike
	@test -n "$(SCRIPT)" || { echo "usage: make loadtest SCRIPT=baseline|stress|spike"; exit 2; }
	bash scripts/loadtest.sh $(CONTEXT) $(ENV) $(SCRIPT)
