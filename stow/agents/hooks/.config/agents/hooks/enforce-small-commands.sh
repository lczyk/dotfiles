#!/usr/bin/env bash
# Shell-command policy. a command too long to read is one the user can only
# refuse, and a file written through a heredoc is parsed as shell by the
# harness, which then stops to ask about whatever the text mentions (an `rm`
# in a makefile, say). deny both here first and name the form to use, so the
# agent retries on its own. exit 2 means policy denial; evaluate.sh
# translates that into a harness-neutral verdict.
#
# denied:   more than MAX_LINES lines or MAX_CHARS characters
# denied:   cat / tee writing a heredoc of more than MAX_HEREDOC lines
# allowed:  short heredocs, and heredocs fed to a program (python3 - <<E)
#           within the size limit
#
# NOTE: this reads text, not shell syntax, so a quoted `cat > f <<E` counts.

MAX_LINES=40
MAX_CHARS=2500
MAX_HEREDOC=8

IFS= read -r -d "" INPUT || true
if declare -F _req_cached >/dev/null && _req_cached; then
    COMMAND=$_REQ_COMMAND
else
    COMMAND=$(printf '%s' "$INPUT" | jq -r '.command')
fi

function _lines() {
    local newlines=${1//[!$'\n']/}
    echo $((${#newlines} + 1))
}

LINES_TOTAL=$(_lines "$COMMAND")

# `cat > f <<E`, `cat <<E > f`, `tee f <<E`; not `<<<`.
PAT_WRITE='(^|[^[:alnum:]_-])(cat[^|;&]*(>[^|;&]*<<|<<[^<|;&]*>)|tee[[:space:]][^|;&]*<<)[^<]'

if [[ "$COMMAND" == *'<<'* ]]; then
    n=0
    while IFS= read -r line; do
        n=$((n + 1))
        [[ "$line" =~ $PAT_WRITE ]] || continue
        # the word after `<<` ends the body
        word=${line#*<<}
        word=${word#-}
        word=${word#"${word%%[![:space:]]*}"}
        word=${word%%[[:space:]>|;&]*}
        word=${word//[\'\"\\]/}
        [[ -n "$word" ]] || continue
        body=$(printf '%s\n' "$COMMAND" | tail -n "+$((n + 1))" |
            awk -v end="$word" '{ t = $0; sub(/^\t+/, "", t) } t == end { exit } { c++ } END { print c + 0 }')
        if ((body > MAX_HEREDOC)); then
            printf 'REWRITE: this writes a %s-line file through a heredoc. use the file-write tool for it, one call per file, then run what is left of the command.\n' "$body" >&2
            exit 2
        fi
    done <<<"$COMMAND"
fi

if ((LINES_TOTAL > MAX_LINES || ${#COMMAND} > MAX_CHARS)); then
    printf 'REWRITE: %s lines / %s characters is too long for the user to review (limit %s / %s). split it into one command per step, and put scripts in a file under /tmp/ai/ with the file-write tool.\n' \
        "$LINES_TOTAL" "${#COMMAND}" "$MAX_LINES" "$MAX_CHARS" >&2
    exit 2
fi

exit 0
