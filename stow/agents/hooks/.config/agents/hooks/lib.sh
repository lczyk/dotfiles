# shellcheck shell=bash
# helpers shared by the agent policies in this dir and the git hooks. sourced,
# never executed, and every caller sources it fail-closed: a fence that can't
# find its helpers denies rather than turning into a no-op.

# fold line wraps and whitespace runs before matching. the callers match with
# line-based greps that have literal spaces in them, so a wrapped
# `git \<newline>push` or a stray `git  push` would otherwise walk past.
# folding only joins what the shell would join anyway -- it can widen a
# pattern's reach, never narrow it.
_fold() {
    local s=$1
    s=${s//$'\\\n'/$'\n'}
    [[ "$s" == *\\ ]] && s=${s%\\}
    # PERF: bash 3.2 squeezes space runs in quadratic time, seconds on a long
    # heredoc. the C locale keeps tr bytewise, so no command is malformed to it.
    printf '%s' "$s" | LC_ALL=C tr -s '\n\t' '  '
}

# _grep_q <text> <ere> [i]: `echo "$text" | grep -qE[i] -- "$ere"` without the
# fork. grep matches line by line, so a multi-line text is walked the same way.
_grep_q() {
    local text=$1 re=$2 line rc=1
    [ "${3:-}" = i ] && shopt -s nocasematch
    if [[ "$text" != *$'\n'* ]]; then
        [[ "$text" =~ $re ]] && rc=0
    else
        while IFS= read -r line; do
            [[ "$line" =~ $re ]] && { rc=0; break; }
        done <<<"$text"
    fi
    [ "${3:-}" = i ] && shopt -u nocasematch
    return $rc
}

# true when the evaluator has already parsed the request in $INPUT into
# _REQ_* (see _parse_request in evaluate.sh).
_req_cached() {
    [ -n "$INPUT" ] && [ "${_REQ_INPUT-}" = "$INPUT" ]
}

# a folded command split at `;`, `|` and `&`, one segment per line.
_segments() {
    # shellcheck disable=SC2020  # a char-set mapping is the intent
    printf '%s\n' "$1" | tr ';|&' '\n\n\n'
}

# capability opt-outs, comma-separated, read from this process's OWN
# environment (`AGENT_UNFENCE=branch claude`). an agent cannot grant
# itself one: a command's env-prefix reaches a policy as text on stdin, never
# as an actual variable.
_unfenced() {
    case ",${AGENT_UNFENCE}," in
        (*",$1,"*) return 0 ;;
    esac
    return 1
}

# the AGENT_UNFENCE tokens a capability check can match, one per line: split
# on commas and kept only when a bare word -- `branch, meta` grants branch.
_unfence_tokens() {
    local tok toks
    IFS=, read -ra toks <<< "$AGENT_UNFENCE"
    for tok in "${toks[@]}"; do
        [[ "$tok" =~ ^[A-Za-z0-9_-]+$ ]] && printf '%s\n' "$tok"
    done
    return 0
}

# agent sessions take the strict path in the git hooks. AGENT_SESSION is set
# by our own harness configs; CLAUDECODE, COPILOT_CLI and OPENCODE_PID are
# native fallbacks.
is_agent() {
    [ -n "$AGENT_SESSION" ] || [ "$CLAUDECODE" = "1" ] || [ "$COPILOT_CLI" = "1" ] || [ -n "$OPENCODE_PID" ]
}
