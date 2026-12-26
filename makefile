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

# bats --jobs needs gnu parallel, so run serially on a host without it.
NPROC := $(shell nproc 2>/dev/null || sysctl -n hw.ncpu 2>/dev/null || echo 1)
BATS  := bats $(if $(shell command -v parallel 2>/dev/null),--jobs $(NPROC))

STOW_TARGET    ?= $(HOME)
STOW_COMMON    := stow/common
STOW_AGENTS    := stow/agents
STOW_PROFILE   := stow/$(PROFILE)
# copilot writes its lock beside the real settings.json, i.e. inside the package.
STOW_IGNORE    := --ignore='settings\.json\.lock'

COMMON_DIRS  := $(shell find $(STOW_COMMON) -mindepth 1 -maxdepth 1 -type d | sed 's|^$(STOW_COMMON)/||' | sort)
AGENTS_DIRS  := $(shell find $(STOW_AGENTS) -mindepth 1 -maxdepth 1 -type d | sed 's|^$(STOW_AGENTS)/||' | sort)
PROFILE_DIRS := $(shell [ -d $(STOW_PROFILE) ] && find $(STOW_PROFILE) -mindepth 1 -maxdepth 1 -type d | sed 's|^$(STOW_PROFILE)/||' | sort)

STOW_PACKAGES   := $(COMMON_DIRS:%=$(STOW_COMMON)/%) $(AGENTS_DIRS:%=$(STOW_AGENTS)/%) $(PROFILE_DIRS:%=$(STOW_PROFILE)/%)
UNSTOW_PACKAGES := $(PROFILE_DIRS:%=$(STOW_PROFILE)/%) $(AGENTS_DIRS:%=$(STOW_AGENTS)/%) $(COMMON_DIRS:%=$(STOW_COMMON)/%)

# $(call each_package,<stow-action>,<verb>,<packages>): one failure doesn't
# stop the rest, but the target still fails and names every package that did.
define each_package
@failed=; for p in $(3); do \
	if stow $(1) --no-folding $(STOW_IGNORE) --dir="$${p%/*}" --target=$(STOW_TARGET) "$${p##*/}"; \
	then echo "$(2) $${p#stow/}"; else failed="$$failed $${p#stow/}"; fi; \
done; \
if [ -n "$$failed" ]; then echo "failed to $(2):$$failed" >&2; exit 1; fi
endef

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
	$(call each_package,--restow,stow,$(STOW_PACKAGES))

.PHONY: unstow
unstow:  ## Unstow common + agents + $(PROFILE) packages from $$HOME
	$(call each_package,--delete,unstow,$(UNSTOW_PACKAGES))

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
test: test-cargo test-hooks test-agents test-statusline test-fish test-local test-debx test-git test-py test-auto-commit test-gh-retry test-lxc-throwaway  ## Run all tests (rust + bats + pytest + self-tests)

.PHONY: test-cargo
test-cargo: $(addprefix test-cargo-,$(CARGO_BINS))  ## cargo test all rust binaries

.PHONY: test-cargo-%
test-cargo-%:
	cargo test --manifest-path ./tools/$*/Cargo.toml

.PHONY: test-hooks
test-hooks:  ## Run bats tests for shell hooks
	$(BATS) tests/hooks/

.PHONY: test-agents
test-agents:  ## Run bats tests for shared agent assets
	$(BATS) tests/agents/

.PHONY: test-statusline
test-statusline:  ## Run bats tests for claude statusline
	$(BATS) tests/statusline/

.PHONY: test-fish
test-fish:  ## Run bats tests for fish helpers
	$(BATS) tests/fish/

.PHONY: test-local
test-local:  ## Run bats tests for ~/.local/bin scripts
	$(BATS) tests/local/

.PHONY: test-gh-retry
test-gh-retry:  ## Run gh-retry built-in self-test
	ruby stow/common/local/.local/bin/gh-retry.rb --test

.PHONY: test-lxc-throwaway
test-lxc-throwaway:  ## Run lxc-throwaway built-in self-test
	ruby stow/common/local/.local/bin/lxc-throwaway.rb --test

.PHONY: test-debx
test-debx:  ## Run bats tests for debx
	$(BATS) tests/debx/

.PHONY: test-git
test-git:  ## Run bats tests for git filters
	$(BATS) tests/git/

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
