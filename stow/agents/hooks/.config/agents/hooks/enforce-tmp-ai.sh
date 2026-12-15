#!/usr/bin/env bash
# Shell/write policy. ai scratch files in /tmp must live under /tmp/ai/.
# exit 2 means policy denial; evaluate.sh translates that into a
# harness-neutral verdict. reads of existing /tmp files are fine.
#
# request channels:
#   - shell: redirects (> / >>) and `tee` targeting /tmp/<not-ai>, plus bare
#            `mktemp` (lands in /tmp/tmp.XXXX) -- require -p /tmp/ai.
#   - write: normalized destination paths supplied in write_paths. harness
#            adapters own extraction from direct edits and patch formats.
#
# TODO(lczyk): edge cases need real shell parsing (documented xfail in the bats):
#   - install / sed -i dest args, `git init /tmp/x`, writes from inside an
#     interpreter (python3 -c "open('/tmp/x','w')")
#   - cd /tmp; touch foo            (relative path after cd)
#   - $VAR-expanded paths, literal '>' inside a quoted string
#   - tee with flags / multiple files (only the first path after tee is seen)

# shellcheck source-path=SCRIPTDIR source=lib.sh
declare -F _fold >/dev/null || . "$(dirname "$(readlink -f "$0")")/lib.sh" 2>/dev/null ||
    { echo "BLOCKED: agents/hooks lib.sh is missing next to $0" >&2; exit 2; }

IFS= read -r -d "" INPUT || true
if _req_cached; then
    OPERATION=$_REQ_OPERATION
    COMMAND=$(_fold "$_REQ_COMMAND_OR_EMPTY")
    WRITE_PATHS=$_REQ_WRITE_PATHS
else
    FIELDS=$(printf '%s' "$INPUT" | jq -r '.operation, (.command // empty)')
    OPERATION=${FIELDS%%$'\n'*}
    COMMAND=
    if [[ "$FIELDS" == *$'\n'* ]]; then
        COMMAND=$(_fold "${FIELDS#*$'\n'}")
    fi
    WRITE_PATHS=
    [[ "$OPERATION" == write ]] && WRITE_PATHS=$(printf '%s' "$INPUT" | jq -r '.write_paths[]')
fi

# a path is allowed iff it isn't under /tmp at all, or it's /tmp/ai[/...].
# /tmp is a symlink to /private/tmp on macos; the harness hands out an
# already-resolved /private/tmp scratchpad, so gate both prefixes.
function _under_ai() {
    # a `..` climbs back out of /tmp/ai -- refuse rather than resolve it.
    if [[ "$1" == /tmp/* || "$1" == /private/tmp/* ]] &&
        [[ "$1" == */../* || "$1" == */.. ]]; then
        return 1
    fi
    case "$1" in
        /tmp/ai | /tmp/ai/*) return 0 ;;
        /private/tmp/ai | /private/tmp/ai/*) return 0 ;;
        /tmp/* | /private/tmp/*) return 1 ;;
        # the dir itself is a destination too, e.g. `tar -C /tmp`
        /tmp | /private/tmp) return 1 ;;
        *) return 0 ;;
    esac
}

# a quote character, kept out of the patterns below so they stay readable.
Q='["'"'"']'
# the path runs to the next shell delimiter, so `/tmpfile` is its own path
# rather than `/tmp` with a tail.
PAT_TMPPATH="$Q?(/private)?/tmp"'[^][:space:];|&<>()`"'"'"']*'

bad=()

# strip a leading quote left over from `> "/tmp/x"`, then judge the path.
function _check_path() {
    local path="$1"
    path=${path#[\"\']}
    path=${path%[\"\']}
    [[ -z "$path" ]] && return
    _under_ai "$path" || bad+=("$path")
}

# -- normalized write destinations --------------------------------------
if [[ "$OPERATION" == write ]]; then
    while IFS= read -r path; do
        [[ -z "$path" ]] && continue
        _under_ai "$path" || bad+=("$path")
    done < <([ -z "$WRITE_PATHS" ] || printf '%s\n' "$WRITE_PATHS")
fi

# -- shell command -------------------------------------------------------
# PERF: every finding below is a path under /tmp taken from the command, or
# mktemp, so a command naming neither has nothing to flag.
if [[ "$OPERATION" == shell && ( "$COMMAND" == */tmp* || "$COMMAND" == *mktemp* ) ]]; then
    # redirect / tee write targets in /tmp. while-read (not mapfile) for
    # bash 3.2 / macos.
    while IFS= read -r tok; do
        [[ -z "$tok" ]] && continue
        path="${tok##* }"             # last field (handles `> /tmp/x`)
        path="${path##*>}"            # strip a glued `>`/`>>` (handles `>/tmp/x`)
        _check_path "$path"
    done < <(printf '%s' "$COMMAND" | grep -oE -- "(>>?|tee)[[:space:]]*$PAT_TMPPATH")

    # touch / mkdir take destinations only, so every /tmp arg is a write.
    # the arg has to start at /tmp -- `build/tmp/x` is a relative path.
    while IFS= read -r seg; do
        while IFS= read -r tok; do
            _check_path "${tok# }"
        done < <(printf '%s' "$seg" | grep -oE -- "(^| )$PAT_TMPPATH")
    done < <(printf '%s' "$COMMAND" | grep -oE -- "(^|[ ;|&])(touch|mkdir)[[:space:]][^;|&]*")

    # cp / mv: only the final argument is the destination -- copying a file
    # OUT of /tmp is a read and stays fine.
    while IFS= read -r seg; do
        seg="${seg% }"
        _check_path "${seg##* }"
    done < <(printf '%s' "$COMMAND" | grep -oE -- "(^|[ ;|&])(cp|mv)[[:space:]][^;|&]*")

    # download / copy tools that name their destination with a flag.
    while IFS= read -r tok; do
        _check_path "${tok##* }"
    done < <(printf '%s' "$COMMAND" | grep -oE -- "(-o|--output)[[:space:]]+$PAT_TMPPATH")

    while IFS= read -r tok; do
        _check_path "${tok#of=}"
    done < <(printf '%s' "$COMMAND" | grep -oE -- "of=$PAT_TMPPATH")

    # tar -C <dir> extracts into that dir. `-C` alone is too common to match
    # (git -C <repo> is a read), so anchor it to a tar invocation.
    while IFS= read -r tok; do
        _check_path "${tok##* }"
    done < <(printf '%s' "$COMMAND" | grep -oE -- "(^|[ ;|&])tar[^;|&]*-C[[:space:]]+$PAT_TMPPATH")

    # mktemp defaults to /tmp/tmp.XXXX -- require it to target /tmp/ai.
    if _grep_q "$COMMAND" '(^|[^[:alnum:]_])mktemp([^[:alnum:]_]|$)'; then
        _grep_q "$COMMAND" '/tmp/ai' || bad+=("mktemp (must use -p /tmp/ai)")
    fi
fi

if ((${#bad[@]})); then
    {
        printf 'REWRITE: ai scratch files in /tmp must live under /tmp/ai/:\n\n'
        for t in "${bad[@]}"; do printf '    %s\n' "$t"; done
        printf '\nput it under /tmp/ai/ instead, e.g. /tmp/ai/<name>.\n'
        printf 'for mktemp: mktemp -p /tmp/ai. (reads of existing /tmp files are fine.)\n'
    } >&2
    exit 2
fi

exit 0
