.PHONY: help check test lint docs format build clean smoke coverage tools gitleaks-tool hooks pre-commit secret-scan

GOLANGCI_LINT_VERSION := 2.12.2
GITLEAKS_VERSION := 8.30.0
GOBIN := $(shell go env GOBIN)
ifeq ($(GOBIN),)
GOBIN := $(shell go env GOPATH | cut -d: -f1)/bin
endif
GOLANGCI_LINT := $(GOBIN)/golangci-lint
GITLEAKS := $(GOBIN)/gitleaks

gitleaks = "$(GITLEAKS)" git --config .gitleaks.toml --ignore-gitleaks-allow --redact=100
check-gitleaks = go version -m "$(GITLEAKS)" | awk '$$1 == "mod" && $$2 == "github.com/zricethezav/gitleaks/v8" && $$3 == "v$(GITLEAKS_VERSION)" { found = 1 } END { exit !found }' || { echo 'Run make gitleaks-tool to install pinned gitleaks' >&2; exit 1; }

help: ## List available targets
	@awk -F ':.*## ' '/^[a-z][a-z-]*:.*## / { printf "  %-12s %s\n", $$1, $$2 }' $(MAKEFILE_LIST)

check: lint docs test ## Run all quality gates

lint: ## Run pinned golangci-lint checks
	@"$(GOLANGCI_LINT)" version | grep -q 'version $(GOLANGCI_LINT_VERSION) ' || { echo 'Run make tools to install pinned golangci-lint' >&2; exit 1; }
	"$(GOLANGCI_LINT)" run ./...
	"$(GOLANGCI_LINT)" fmt --diff

docs: ## Lint Markdown
	npx --yes markdownlint-cli2@0.24.2 '**/*.md'

test: ## Run all tests with the race detector
	go test -race -count=1 ./...

smoke: ## Install the example and inspect isolated-home artifacts
	go test -race -count=1 -run '^TestInstalledSmoke$$' -v ./internal/smoke

coverage: ## Collect package and installed-process statement coverage
	mkdir -p .tmp
	@set -eu; work=$$(mktemp -d "$(CURDIR)/.tmp/coverage.XXXXXX"); trap 'rm -rf "$$work"' EXIT; \
	PUNT_SMOKE_COVERAGE_DIR="$$work" go test -race -count=1 -coverpkg=./... -coverprofile=.tmp/coverage-packages.out ./...; \
	go tool covdata textfmt -i="$$work" -o=.tmp/coverage-installed.out; \
	test "$$(wc -l < .tmp/coverage-packages.out)" -gt 1; \
	test "$$(wc -l < .tmp/coverage-installed.out)" -gt 1; \
	go tool cover -func=.tmp/coverage-packages.out; \
	go tool cover -func=.tmp/coverage-installed.out

format: ## Format Go source
	"$(GOLANGCI_LINT)" fmt

build: ## Build the example binary
	mkdir -p dist
	CGO_ENABLED=0 go build -trimpath -o dist/punt-observe-smoke ./cmd/punt-observe-smoke

clean: ## Remove build artifacts
	rm -rf dist .tmp

tools: ## Install the pinned, checksum-verified golangci-lint release
	@set -eu; \
	mkdir -p .tmp "$(GOBIN)"; \
	work=$$(mktemp -d "$(CURDIR)/.tmp/lint.XXXXXX"); trap 'rm -rf "$$work"' EXIT; \
	base=golangci-lint-$(GOLANGCI_LINT_VERSION); \
	archive=$$base-$$(go env GOOS)-$$(go env GOARCH).tar.gz; \
	url=https://github.com/golangci/golangci-lint/releases/download/v$(GOLANGCI_LINT_VERSION); \
	cd "$$work"; \
	curl -fsSLO "$$url/$$archive"; curl -fsSLO "$$url/$$base-checksums.txt"; \
	checksum=$$(awk -v archive="$$archive" '$$2 == archive { print; matched++ } END { exit matched != 1 }' "$$base-checksums.txt"); \
	printf '%s\n' "$$checksum" | shasum -a 256 -c -; \
	tar xzf "$$archive"; install -m 0755 "$${archive%.tar.gz}/golangci-lint" "$(GOLANGCI_LINT)"

gitleaks-tool: ## Install the version of Gitleaks shared by local hooks and CI
	GOBIN="$(GOBIN)" go install github.com/zricethezav/gitleaks/v8@v$(GITLEAKS_VERSION)

hooks: ## Install local pre-commit and pre-push hooks without replacing other hooks
	@set -eu; \
	git_dir=$$(git rev-parse --path-format=absolute --git-common-dir); \
	git_dir=$$(cd -P "$$git_dir" && pwd -P); \
	hooks_path=$$(git rev-parse --path-format=absolute --git-path hooks); \
	hooks=$$(cd -P "$$hooks_path" 2>/dev/null && pwd -P) || { echo "Hooks directory unavailable: $$hooks_path" >&2; exit 1; }; \
	case "$$hooks" in \
	  "$$git_dir"/*) ;; \
	  *) echo "Refusing to install hooks outside this repository's Git directory: $$hooks" >&2; exit 1 ;; \
	esac; \
	for name in pre-commit pre-push; do \
	  if test -e "$$hooks/$$name" || test -L "$$hooks/$$name"; then \
	    cmp -s ".github/$$name" "$$hooks/$$name" || { echo "Existing $$name hook: $$hooks/$$name" >&2; exit 1; }; \
	  fi; \
	done; \
	for name in pre-commit pre-push; do \
	  if ! test -e "$$hooks/$$name"; then install -m 0755 ".github/$$name" "$$hooks/$$name"; fi; \
	done

pre-commit: ## Scan staged changes with pinned Gitleaks
	@$(check-gitleaks)
	$(gitleaks) --pre-commit --staged

secret-scan: ## Scan commits in BASE_SHA..HEAD_SHA with pinned Gitleaks
	@$(check-gitleaks)
	@set -eu; git cat-file -e "$${HEAD_SHA:?HEAD_SHA is required}^{commit}"; \
	if test "$${BASE_SHA:?BASE_SHA is required}" = 0000000000000000000000000000000000000000; then \
	  range="$$HEAD_SHA"; \
	else \
	  git cat-file -e "$$BASE_SHA^{commit}"; \
	  range="$$BASE_SHA..$$HEAD_SHA"; \
	fi; \
	$(gitleaks) --log-opts="--diff-merges=separate $$range"
