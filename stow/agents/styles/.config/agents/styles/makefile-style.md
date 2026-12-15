## makefile style

iff a repo has no automation and the user explicitly asks to add some, prefer lowercase `makefile` (leave older `Makefile` repos alone).

- **`.SUFFIXES:` at the top** disables built-in suffix rules.
- **`help` first** sits above the first `##@` section so it prints ungrouped. use this recipe verbatim, adjusting only `%-14s`:

    ```make
    help:  ## Show this help
    	@awk 'BEGIN {FS = ":.*?## "} /^##@/ {printf "\n\033[1m%s\033[0m\n", substr($$0, 5)} /^[a-zA-Z0-9_.\/-]+:.*?## / {printf "  \033[36m%-14s\033[0m %s\n", $$1, $$2}' $(MAKEFILE_LIST)
    ```

- **`##@ <section>` headers** group help output (`##@ checks`, `##@ build`). skip them when there are ~5 targets.
- **trailing `## <description>`** on public targets only (two spaces before `##`). sentence case starting with a verb (`## Build the wheel into dist/`) -- an exception to lowercase prose -- mentioning narrowing knobs (`(narrow via VER=.. ARCH=..)`). internal targets stay undocumented.
- **inline `.PHONY:`** place `.PHONY: foo` directly above `foo:`, not batched at the top.
- **project env runners** `uv run pytest`, `npx ...`, never bare global binaries -- must work from a fresh clone without activating anything.
- **real deps on file targets** list every input that should trigger a rebuild: source globs (`SRCS := $(shell find ...)`), the `makefile`, and package / lockfiles (`go.mod`, `go.sum`, `package-lock.json`, `uv.lock`).
- **`mkdir -p` before writes** create output dirs inside the rule.
- **optional tools are soft** guard with `command -v <tool> >/dev/null 2>&1` and fall back or skip with a message.
- **overridable knobs** `VAR ?= <default>`, or `$(or $(VAR),<default>)` / `$(if $(strip $(VAR)),...)` when empty values should also fall back (`make images VER=`).
- **`verify` aggregate target** chains `lint typecheck test ...` as the single local + ci health check.
- **kebab-case names** `cover-open`, `generate-version` (not snake or camel).
- **stamp files for non-file work** `.stamp/<name>: FORCE | .stamp` for container images / uploads, with input hashing inside the script and a `clean-<thing>` target.
