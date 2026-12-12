SHELL := /bin/bash
.DEFAULT_GOAL := help

# Targets are added phase by phase; see PROGRESS.md.

.PHONY: help
help: ## List targets
	@grep -hE '^[a-zA-Z0-9_-]+:.*## ' $(firstword $(MAKEFILE_LIST)) | awk 'BEGIN {FS = ":.*## "} {printf "  %-22s %s\n", $$1, $$2}'

.PHONY: check-tools
check-tools: ## Check that all prerequisite tools are installed
	@bash scripts/check-tools.sh

# The virtualenv lives in the Linux home folder: pip cannot chmod files on /mnt/c.
VENV ?= $(HOME)/.venvs/k8s-observability-slo
PY := $(VENV)/bin/python
IMAGE := urlshort-api
# safe.directory: in WSL, git distrusts folders on the Windows drive. This trusts only
# this folder, for this one command, without touching the user's git config.
TAG ?= $(shell git -c safe.directory="$(CURDIR)" rev-parse --short HEAD 2>/dev/null || echo dev)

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

RUFF := $(VENV)/bin/ruff
RUFF_FLAGS := --no-cache --line-length 100

.PHONY: lint
lint: $(VENV)/.installed ## Run static checks
	$(RUFF) check $(RUFF_FLAGS) --select E,F,I,B,UP app
	$(RUFF) format $(RUFF_FLAGS) --check app
