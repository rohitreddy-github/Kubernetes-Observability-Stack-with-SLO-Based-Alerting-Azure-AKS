SHELL := /bin/bash
.DEFAULT_GOAL := help

# Targets are added phase by phase; see PROGRESS.md.

.PHONY: help
help: ## List targets
	@grep -hE '^[a-zA-Z0-9_-]+:.*## ' $(firstword $(MAKEFILE_LIST)) | awk 'BEGIN {FS = ":.*## "} {printf "  %-22s %s\n", $$1, $$2}'

.PHONY: check-tools
check-tools: ## Check that all prerequisite tools are installed
	@bash scripts/check-tools.sh
