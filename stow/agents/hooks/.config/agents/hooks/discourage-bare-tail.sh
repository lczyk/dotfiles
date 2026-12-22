#!/usr/bin/env bash
# Shell-command advisory. stdout is empty; stderr carries an optional hint.
# Exit 0 permits the command, including when the regex over-matches quotes.
#
# preferred pattern:
#   cmd 2>&1 | tee /tmp/ai/log/<name>.log | tail -N
#
# the log persists -- if you need more lines later, read the file
# directly instead of rerunning the command.
#
# allowed: any command that tees into /tmp/ai/log/ (log is preserved).
#          covers tee -a / --append, quoted paths, multi-file tee.
#          also commands that are quick to rerun (CHEAP_CMDS).
# hint: bare `| tail` / `| head` / process-sub variants w/out tee to log.
#
# TODO: edge cases not handled -- require real shell parsing:
#   - variable-expanded log path:  LOG=/tmp/ai/log/x.log; cmd | tee $LOG | tail
#   - literal `| tail` inside quoted string: git commit -m "fix | tail crash"

# shellcheck source-path=SCRIPTDIR source=lib.sh
declare -F _fold >/dev/null || . "$(dirname "$(readlink -f "$0")")/lib.sh" 2>/dev/null ||
    { echo "BLOCKED: agents/hooks lib.sh is missing next to $0" >&2; exit 2; }

IFS= read -r -d "" INPUT || true
if _req_cached; then
    COMMAND=$_REQ_COMMAND_OR_EMPTY
else
    COMMAND=$(printf '%s' "$INPUT" | jq -r '.command')
fi
_grep_q "$COMMAND" "tail|head" || exit 0
# a line ending in a pipe or a backslash carries on; any other newline ends
# the pipeline.
COMMAND=$(printf '%s\n' "$COMMAND" |
    awk '{ if (sub(/\\$/, "") || /[|][ \t]*$/) printf "%s ", $0; else print }')

# bad pattern 1: piped to tail/head. word boundary via [^[:alnum:]_] / EOL.
# `[|]` (char class) for a literal pipe.
PAT_PIPED='[|][[:space:]]*(tail|head)([^[:alnum:]_]|$)'

# bad pattern 2: tail/head reading process substitution `<(cmd)`.
PAT_PROCSUB='(^|[^[:alnum:]_])(tail|head)[[:space:]][^|]*<[(]'

# allow pattern: tee'd through /tmp/ai/log/ in same pipeline. the
# [^|]* between tee and log path covers -a / --append, quoted paths,
# and multi-file tee where log dir is not the first arg.
PAT_TEE_OK='tee[[:space:]]+[^|]*/tmp/ai/log/'

# the tee has to be in the SAME pipeline as the tail, so check per segment:
# `cmd | tee log | tail && other | tail` leaves the second tail bare.
# `;`, `&&` and `||` end a pipeline; a lone `|` continues it.
CHEAP_CMDS="ls|cat|grep|egrep|fgrep|rg|git|find|fd|wc|sort|uniq|sed|awk|jq|head|tail|cut|tr|nl|od|xxd|column|comm|diff|echo|printf|stat|file|du|df|ps|pgrep|tree|which|type|command|env|printenv|readlink|strings"

# the command feeding a segment's first pipe (or its process substitution)
# only reads local state. a `|` inside quotes cuts too early, which still
# leaves the leading command intact.
function _cheap() {
    local first tok toks
    first=${1%%|*}
    first=${first##*[\$<]\(}
    read -ra toks <<< "$first"
    for tok in "${toks[@]}"; do
        while [[ "$tok" == "("* ]]; do tok=${tok#"("}; done
        case "$tok" in
            ("" | *=* | "{" | "!" | do | then | else | if | while) ;;
            (*) [[ "${tok##*/}" =~ ^($CHEAP_CMDS)$ ]]; return ;;
        esac
    done
    return 1
}

SEGMENTS=${COMMAND//&&/$'\n'}
SEGMENTS=${SEGMENTS//||/$'\n'}
SEGMENTS=${SEGMENTS//;/$'\n'}

bare=0
while IFS= read -r seg; do
    [[ -z "$seg" ]] && continue
    _grep_q "$seg" "$PAT_PIPED" ||
        _grep_q "$seg" "$PAT_PROCSUB" ||
        continue
    _grep_q "$seg" "$PAT_TEE_OK" && continue
    _cheap "$seg" && continue
    bare=1
    break
done <<< "$SEGMENTS"

if ((bare)); then
    # shellcheck disable=SC2016  # the backticks are text
    echo 'HINT: slow command? `| tail` / `| head` drops the rest, so keep a log: cmd 2>&1 | tee /tmp/ai/log/<name>.log | tail -50' >&2
fi

exit 0
