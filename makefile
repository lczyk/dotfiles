.SUFFIXES:

CARGO_BINS := peek time_fuzzer funnel mosaic
CLAUDE_SETTINGS := stow/agents/claude/.claude/settings.json
CODEX_CONFIG    := stow/agents/codex/.codex/config.toml
COPILOT_SETTINGS := stow/agents/copilot/.copilot/settings.json
NORMALIZE_FILES := $(CLAUDE_SETTINGS) $(CODEX_CONFIG) $(COPILOT_SETTINGS)

# profile detection: mac (Darwin) / armstrong (headless) / x1 (Linux). override via `PROFILE=...`.
UNAME_S := $(shell uname -s)
ifeq ($(UNAME_S),Darwin)
PROFILE ?= mac
else ifeq ($(shell uname -n),armstrong)
PROFILE ?= armstrong
else
PROFILE ?= x1
endif

STOW_TARGET    ?= $(HOME)
STOW_COMMON    := stow/common
STOW_AGENTS    := stow/agents
STOW_PROFILE   := stow/$(PROFILE)
# copilot writes its lock beside the real settings.json, i.e. inside the package.
STOW_IGNORE    := --ignore='settings\.json\.lock'

COMMON_DIRS  := $(shell find $(STOW_COMMON) -mindepth 1 -maxdepth 1 -type d | sed 's|^$(STOW_COMMON)/||' | sort)
AGENTS_DIRS  := $(shell find $(STOW_AGENTS) -mindepth 1 -maxdepth 1 -type d | sed 's|^$(STOW_AGENTS)/||' | sort)
AGENT_STATE_OLD := $(STOW_TARGET)/.config/agent-state
AGENT_STATE     := $(STOW_TARGET)/.config/agents/state
PROFILE_DIRS := $(shell [ -d $(STOW_PROFILE) ] && find $(STOW_PROFILE) -mindepth 1 -maxdepth 1 -type d | sed 's|^$(STOW_PROFILE)/||' | sort)

help:  ## Show this help
	@echo "Profile: $(PROFILE) (override with PROFILE=mac|x1|armstrong)"
	@echo "Available targets:"
	@grep -E '^[a-zA-Z_-]+:.*?## .*$$' $(MAKEFILE_LIST) | sort | awk 'BEGIN {FS = ":.*?## "}; {printf "\033[36m%-20s\033[0m %s\n", $$1, $$2}'

.PHONY: build
build: $(addprefix build-,$(CARGO_BINS))  ## Build all rust binaries (release)

.PHONY: build-%
build-%:
	cargo build --release --manifest-path ./tools/$*/Cargo.toml

.PHONY: install
install: build  ## Symlink rust binaries into ~/.local/bin
	mkdir -p $(HOME)/.local/bin
	@for b in $(CARGO_BINS); do \
		ln -sfv "$(PWD)/tools/$$b/target/release/$$b" "$(HOME)/.local/bin/$$b"; \
	done

.PHONY: stow
stow:  ## Stow common + agents + $(PROFILE) packages into $$HOME
	@for d in $(COMMON_DIRS); do \
		stow --restow --no-folding $(STOW_IGNORE) --dir=$(STOW_COMMON) --target=$(STOW_TARGET) "$$d" && echo "Stowed common/$$d" || echo "Failed common/$$d"; \
	done
	@for d in $(AGENTS_DIRS); do \
		stow --restow --no-folding $(STOW_IGNORE) --dir=$(STOW_AGENTS) --target=$(STOW_TARGET) "$$d" && echo "Stowed agents/$$d" || echo "Failed agents/$$d"; \
	done
	@if [ -d "$(AGENT_STATE_OLD)" ] && [ ! -L "$(AGENT_STATE_OLD)" ]; then \
		if [ -e "$(AGENT_STATE)" ]; then \
			echo "Failed agents/state: both $(AGENT_STATE_OLD) and $(AGENT_STATE) exist, merge by hand"; \
		else \
			mkdir -p "$(dir $(AGENT_STATE))" && mv "$(AGENT_STATE_OLD)" "$(AGENT_STATE)" && echo "Migrated $(AGENT_STATE_OLD) -> $(AGENT_STATE)"; \
		fi; \
	fi
	@[ -e "$(AGENT_STATE_OLD)" ] || [ -L "$(AGENT_STATE_OLD)" ] || { mkdir -p "$(AGENT_STATE)" && ln -s agents/state "$(AGENT_STATE_OLD)" && echo "Linked $(AGENT_STATE_OLD) -> agents/state"; }
	@for d in $(PROFILE_DIRS); do \
		stow --restow --dir=$(STOW_PROFILE) --target=$(STOW_TARGET) "$$d" && echo "Stowed $(PROFILE)/$$d" || echo "Failed $(PROFILE)/$$d"; \
	done

.PHONY: unstow
unstow:  ## Unstow common + $(PROFILE) packages from $$HOME
	@for d in $(PROFILE_DIRS); do \
		stow --delete --dir=$(STOW_PROFILE) --target=$(STOW_TARGET) "$$d" && echo "Unstowed $(PROFILE)/$$d" || echo "Failed $(PROFILE)/$$d"; \
	done
	@for d in $(AGENTS_DIRS); do \
		stow --delete --no-folding $(STOW_IGNORE) --dir=$(STOW_AGENTS) --target=$(STOW_TARGET) "$$d" && echo "Unstowed agents/$$d" || echo "Failed agents/$$d"; \
	done
	@for d in $(COMMON_DIRS); do \
		stow --delete --no-folding $(STOW_IGNORE) --dir=$(STOW_COMMON) --target=$(STOW_TARGET) "$$d" && echo "Unstowed common/$$d" || echo "Failed common/$$d"; \
	done

.PHONY: list-stow
list-stow:  ## List dotfile packages discovered for stow
	@echo "common:"
	@for d in $(COMMON_DIRS); do echo "  $$d"; done
	@echo "agents:"
	@for d in $(AGENTS_DIRS); do echo "  $$d"; done
	@echo "$(PROFILE):"
	@for d in $(PROFILE_DIRS); do echo "  $$d"; done

.PHONY: normalize
normalize:  ## Restage filtered agent settings and config (whole files, working-tree edits too)
	git add --renormalize $(NORMALIZE_FILES)
	@git diff --cached --quiet -- $(NORMALIZE_FILES) \
		&& echo "agent settings already normalized" \
		|| echo "agent settings restaged, working-tree edits included -- check git diff --cached, then commit"

.PHONY: test
test: test-cargo test-hooks test-agents test-statusline test-fish test-local test-debx test-git test-py test-auto-commit test-gh-retry  ## Run all tests (rust + bats + pytest + self-tests)

.PHONY: test-cargo
test-cargo: $(addprefix test-cargo-,$(CARGO_BINS))  ## cargo test all rust binaries

.PHONY: test-cargo-%
test-cargo-%:
	cargo test --manifest-path ./tools/$*/Cargo.toml

.PHONY: test-hooks
test-hooks:  ## Run bats tests for shell hooks
	bats tests/hooks/

.PHONY: test-agents
test-agents:  ## Run bats tests for shared agent assets
	bats tests/agents/

.PHONY: test-statusline
test-statusline:  ## Run bats tests for claude statusline
	bats tests/statusline/

.PHONY: test-fish
test-fish:  ## Run bats tests for fish helpers
	bats tests/fish/

.PHONY: test-local
test-local:  ## Run bats tests for ~/.local/bin scripts
	bats tests/local/

.PHONY: test-gh-retry
test-gh-retry:  ## Run gh-retry built-in self-test
	ruby stow/common/local/.local/bin/gh-retry.rb --test

.PHONY: test-debx
test-debx:  ## Run bats tests for debx
	bats tests/debx/

.PHONY: test-git
test-git:  ## Run bats tests for git filters
	bats tests/git/

.PHONY: test-py
test-py:  ## Run pytest for python scripts
	uvx pytest tests/py/ -q

.PHONY: test-auto-commit
test-auto-commit:  ## Run auto-commit built-in self-test
	ruby stow/common/local/.local/bin/auto-commit.rb --test

.PHONY: lint
lint: $(addprefix lint-,$(CARGO_BINS)) lint-sh  ## cargo clippy + fmt --check + shellcheck

.PHONY: lint-%
lint-%:
	cargo clippy --manifest-path ./tools/$*/Cargo.toml -- -D warnings
	cargo fmt --manifest-path ./tools/$*/Cargo.toml -- --check

.PHONY: lint-sh
lint-sh:  ## shellcheck tracked shell scripts, git hooks + ~/.local/bin scripts
	{ git ls-files '*.sh' 'stow/common/git/.config/git/hooks/*' | grep -v '\.md$$'; \
	  git ls-files 'stow/*/local/.local/bin/*' | xargs grep -lE '^#!(/usr/bin/env |/bin/|/usr/bin/)(ba)?sh$$'; } | xargs shellcheck -x

.PHONY: format
format: $(addprefix format-,$(CARGO_BINS))  ## cargo fmt

.PHONY: format-%
format-%:
	cargo fmt --manifest-path ./tools/$*/Cargo.toml

.PHONY: clean
clean:  ## Remove rust build artifacts
	@for b in $(CARGO_BINS); do \
		cargo clean --manifest-path ./tools/$$b/Cargo.toml; \
	done
