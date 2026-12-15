## shellscript style

### portability

- **match the repo first** if existing scripts use `#!/bin/bash`, match them. defaults below are for greenfield / mixed repos.
- **dash-compatible by default** `#!/bin/sh -e`, no bash-isms. when bash is genuinely needed, use `#!/usr/bin/env bash` plus a `set -e` line (never `#!/usr/bin/env bash -e` -- linux `env` can't split it).
- **bash-only features stay in bash** arrays, `function`, `[[`, `(( ))`, C-style `for`, `PIPESTATUS`, `set -o pipefail`. prefer `[` unless pattern matching or null-safety justifies `[[`.
- **skip `-e`** only when a `_fail` helper handles errors and exits directly. libraries use a source-guard shebang instead.

### structure and naming

- **3-layer layout for reusable utilities** top-level `ALL_CAPS` config (`_ALL_CAPS` when private), `_`-prefixed private helpers at module scope (never nested), `main`, then `main "$@"` at the bottom:

    ```bash
    #!/usr/bin/env bash

    LABEL="error"
    FAIL=1

    function _fail() { printf '%s: %s\n' "$LABEL" "$1" >&2; shift; ...; exit "$FAIL"; }

    function main() { local msg="$1"; ...; exit 0; }

    main "$@"
    ```

- **flat is fine** for tests and one-shot tasks.
- **4-space indent** throughout.

### expressions and output

- **`local` for every function var** write `local x; x=$(cmd)` when `cmd`'s exit status matters under `-e` (`local x=$(cmd)` masks it).
- **quote every expansion** `"${name}"`, `"$@"`, `"${_TO_INSTALL[@]}"` (intentional splitting gets `# shellcheck disable=SC2086`).
- **builtins over external tools** `${cmd%%;}`, `${name:-default}`, bash `for ((i=0; i<n; i++))` instead of `awk` / `sed` / `cut` / `seq`.
- **`printf` over `echo`** `printf '%s\n' "${var}"`.
- **never `set -o pipefail`** check `${PIPESTATUS[0]}` in bash, or capture intermediate output in dash.
- **`grep -q` for test asserts** `cmd | grep -q "expected"`, `-F` for literals, `-i` unless it weakens the test.
- **arrays for reused lists, `\` for one-shot** `slices=(a b c); cmd "${slices[@]}"` when reused.
- **diagnostics to stderr** `printf 'error: ...\n' >&2`. stdout is for return values / output.
- **alternatives in `(...)`** `case "$1" in (add|remove|list) ...`, `_TO_INSTALL=(...)`.
- **`-n` / `--dry-run`** required on scripts with outward or hard-to-undo side effects (push, PR, delete, deploy, remote writes). print what would happen without touching anything, parse in `main`'s `case` alongside `-h` / `--help`, exit non-zero on unknown args (optional `DRY_RUN=1` backing env).
