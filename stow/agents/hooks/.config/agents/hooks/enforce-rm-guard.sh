#!/usr/bin/env bash
# Shell-command policy. an rm whose path is built from a variable deletes the
# wrong thing when that variable is empty ("$dir/$name" becomes "/"), and the
# harness stops to ask the user about every such command. deny it here first
# and name the guarded form, so the agent retries on its own. exit 2 means
# policy denial; evaluate.sh translates that into a harness-neutral verdict.
#
# denied:   rm with an argument holding a plain expansion
#           e.g. $VAR, ${VAR}, ${VAR:-x}, ${VAR%/}, $1
# allowed:  ${VAR:?} / ${VAR?} -- an empty or unset value aborts the command
# allowed:  literal paths, globs, "$@", $(...) and single-quoted text
#
# NOTE: this reads text, not shell syntax. a `;` inside a double-quoted
# string starts a new segment, and a heredoc body is read as commands, so
# either can deny an rm that would never run. the guarded form passes there
# too.

IFS= read -r -d "" INPUT || true
if declare -F _req_cached >/dev/null && _req_cached; then
    COMMAND=$_REQ_COMMAND
else
    COMMAND=$(printf '%s' "$INPUT" | jq -r '.command')
fi
# PERF: a finding is an expansion among rm's arguments, and the rewrite below
# only removes text, so a command without a `$` has nothing to flag.
[[ "$COMMAND" == *'$'* ]] || exit 0

# words that can sit in front of a command without changing what it is.
PAT_LEAD='(do|then|else|elif|if|while|until|time|sudo|command|exec|nohup|env|[!{]|[A-Za-z_][A-Za-z0-9_]*=[^[:space:]]*|xargs([[:space:]]+[^[:space:]]+)*)'
PAT_RM="^[[:space:](]*(${PAT_LEAD}[[:space:]]+)*(/[^[:space:]]*/)?rm([[:space:]]+|\$)"
# shellcheck disable=SC2016  # regex, the $ is literal
PAT_EXPANSION='\$(\{[^}]*\}?|[A-Za-z_][A-Za-z0-9_]*|[0-9])'

# join line continuations so a wrapped rm keeps its arguments, then drop what
# can't be an unguarded variable: single-quoted text, guarded expansions and
# command substitutions.
CONTINUATION=$'\\\n'
COMMAND=${COMMAND//"$CONTINUATION"/ }
# shellcheck disable=SC2016  # sed script, the $ are literal
COMMAND=$(printf '%s\n' "$COMMAND" |
    sed -E "s/'[^']*'//g"'; s/\$\{[A-Za-z_0-9]+:?\?[^}]*\}//g; s/\$\([^)]*\)//g')

# while-read (not mapfile) for bash 3.2 / macos.
bad=()
# shellcheck disable=SC2020  # tr below maps a char set, which is the intent
while IFS= read -r seg; do
    [[ "$seg" =~ $PAT_RM ]] || continue
    args=${seg#"${BASH_REMATCH[0]}"}
    while IFS= read -r tok; do
        name=${tok#\$}
        name=${name#\{}
        name=${name#[#!]}
        name=${name%%[!A-Za-z0-9_]*}
        [[ -z "$name" ]] && continue
        [[ " ${bad[*]} " == *" $name "* ]] || bad+=("$name")
    done < <(printf '%s\n' "$args" | grep -oE -- "$PAT_EXPANSION")
done < <(printf '%s\n' "$COMMAND" | tr ';|&' '\n\n\n')

if ((${#bad[@]})); then
    {
        printf 'REWRITE: rm on a variable that may be empty. guard it so an empty value aborts the command:\n\n'
        # shellcheck disable=SC2016  # printf format, the $ is literal
        for name in "${bad[@]}"; do printf '    ${%s:?}\n' "$name"; done
        printf '\nor use a literal path, then run the command again.\n'
    } >&2
    exit 2
fi

exit 0
