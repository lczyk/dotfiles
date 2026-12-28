#!/usr/bin/env bash
# Harness-neutral safety policy evaluator.
#
# Request:
#   {"version":1,"operation":"shell","command":"..."}
#   {"version":1,"operation":"write","write_paths":["..."]}
#
# Verdict:
#   {"decision":"allow"}
#   {"decision":"deny","policy":"...","reason":"..."}
#
# Policy denials are data and therefore exit 0. Non-zero means the evaluator
# itself failed; harness adapters must translate that into a fail-closed result.

SCRIPT_DIR=$(cd -- "$(dirname -- "$0")" && pwd -P)
IFS= read -r -d '' INPUT || true
HINTS='[]'

function _fail() {
    printf 'agent hook evaluator: %s\n' "$1" >&2
    exit 1
}

# shellcheck source-path=SCRIPTDIR source=lib.sh
. "$SCRIPT_DIR/lib.sh" 2>/dev/null || _fail "lib.sh is missing next to $0"

# PERF: one jq pass validates the request and extracts its fields into
# _REQ_*, rendered the way each policy's own `jq -r` would. a policy takes
# them only when _REQ_INPUT is the very request it read from stdin, and
# parses for itself otherwise, e.g. when it runs on its own.
function _parse_request() {
    local fields
    fields=$(printf '%s' "$INPUT" | jq -er '
        def raw: if type == "string" then . else tojson end;
        select(
            .version == 1 and
            (
                (
                    .operation == "shell" and
                    (.command | type == "string" and length > 0)
                ) or
                (
                    .operation == "write" and
                    (.write_paths | type == "array") and
                    (.write_paths | length > 0) and
                    (.write_paths | all(.[]; type == "string" and length > 0))
                )
            )
        )
        | @sh "_REQ_OPERATION=\(.operation) _REQ_COMMAND=\(.command | raw) _REQ_COMMAND_OR_EMPTY=\([.command // empty | raw] | join("")) _REQ_WRITE_PATHS=\([.write_paths[]? | raw] | join("\n"))"
    ') || return 1
    eval "$fields"
    # a command substitution drops trailing newlines, so the fields do too.
    while [[ "$_REQ_COMMAND" == *$'\n' ]]; do _REQ_COMMAND=${_REQ_COMMAND%$'\n'}; done
    while [[ "$_REQ_COMMAND_OR_EMPTY" == *$'\n' ]]; do _REQ_COMMAND_OR_EMPTY=${_REQ_COMMAND_OR_EMPTY%$'\n'}; done
    # PERF: four policies match on the folded command, so fold it once here.
    _REQ_FOLDED=
    [ -z "$_REQ_COMMAND_OR_EMPTY" ] || _REQ_FOLDED=$(_fold "$_REQ_COMMAND_OR_EMPTY")
    _REQ_INPUT=$INPUT
}

function _run_policy() {
    local policy="$1"
    local reason
    local status

    # PERF: a sourced policy in a subshell costs a fork, a fresh bash an exec
    # and a startup. the subshell drops the evaluator's own names first, so a
    # policy sees the same clean slate as when it runs on its own.
    reason=$(
        _policy_path="$SCRIPT_DIR/$policy"
        printf '%s' "$INPUT" | {
            unset -v policy reason status policies operation HINTS SCRIPT_DIR
            # shellcheck source=/dev/null
            . "$_policy_path"
        } 2>&1 >/dev/null
    )
    status=$?

    case "$status" in
        (0)
            if [ -n "$reason" ]; then
                HINTS=$(printf '%s' "$HINTS" | jq -c --arg reason "$reason" '. + [$reason]')
            fi
            return
            ;;
        (2)
            jq -cn \
                --arg policy "${policy%.sh}" \
                --arg reason "$reason" \
                '{decision: "deny", policy: $policy, reason: $reason}'
            exit 0
            ;;
        (*)
            _fail "$policy failed with status $status${reason:+: $reason}"
            ;;
    esac
}

function main() {
    local operation
    local policies
    local policy

    _parse_request || _fail "invalid request"
    operation=$_REQ_OPERATION

    case "$operation" in
        (shell)
            policies=(
                protect-hooks.sh
                block-dangerous.sh
                discourage-bare-tail.sh
                enforce-log-suffix.sh
                enforce-tmp-ai.sh
                enforce-rm-guard.sh
                enforce-small-commands.sh
            )
            ;;
        (write)
            policies=(
                protect-hooks.sh
                enforce-tmp-ai.sh
            )
            ;;
        (*)
            _fail "unsupported operation: $operation"
            ;;
    esac

    for policy in "${policies[@]}"; do
        _run_policy "$policy"
    done

    if [ "$HINTS" = '[]' ]; then
        printf '{"decision":"allow"}\n'
    else
        jq -cn --argjson hints "$HINTS" '{decision: "allow", hints: $hints}'
    fi
}

main "$@"
