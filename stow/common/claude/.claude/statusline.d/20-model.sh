#!/usr/bin/env bash
# model-name badge. prints [<model-display-name>] from the json payload claude
# code pipes on stdin. silent when stdin is empty or the field is missing.
#
# add aliases below to render shorter labels for known display names. anything
# not in the map falls back to the raw display name, capped at 20 chars.

# shellcheck source-path=SCRIPTDIR source=../statusline-colour.sh
. "$(dirname "${BASH_SOURCE[0]}")/../statusline-colour.sh"

# NOTE: case-statement instead of `declare -A` -- macos ships bash 3.2 which
# doesn't have associative arrays, and the script needs to work under it.
alias_for() {
    case "$1" in
        "Opus 5.5")                echo "O55" ;;
        "Opus 5.5 (1M context)")   echo "O55-1M" ;;
        "Opus 5")                  echo "O5" ;;
        "Opus 5 (1M context)")     echo "O5-1M" ;;
        "Opus 4.8")                echo "O48" ;;
        "Opus 4.8 (1M context)")   echo "O48-1M" ;;
        "Opus 4.7")                echo "O47" ;;
        "Opus 4.7 (1M context)")   echo "O47-1M" ;;
        "Opus 4.6")                echo "O46" ;;
        "Opus 4.6 (1M context)")   echo "O46-1M" ;;
        "Sonnet 4.6")              echo "S46" ;;
        "Sonnet 4.6 (1M context)") echo "S46-1M" ;;
        "Sonnet 5")                echo "S5" ;;
        "Sonnet 5.5")              echo "S55" ;;
        "Sonnet 5.5 (1M context)") echo "S55-1M" ;;
        "Fable 5")                 echo "F5" ;;
        "Fable 5.1")               echo "F51" ;;
        "Fable 5.1 (1M context)")  echo "F51-1M" ;;
        "Fable 5.2")               echo "F52" ;;
        "Fable 5.2 (1M context)")  echo "F52-1M" ;;
        "Haiku 5.5")               echo "H55" ;;
        "Haiku 4.5")               echo "H45" ;;
        "deepseek-flash[1m]")      echo "DSF-1M" ;;
        "deepseek-flash")          echo "DSF" ;;
        "deepseek-v4-pro[1m]")     echo "DS4-1M" ;;
        "deepseek-v4-flash")       echo "DS4-F" ;;
        *)                         echo "$1" ;;
    esac
}

INPUT=$(cat)
[ -z "$INPUT" ] && exit 0

if command -v jq >/dev/null 2>&1; then
    name=$(printf '%s' "$INPUT" | jq -r '.model.display_name // .model.id // empty' 2>/dev/null)
else
    name=$(printf '%s' "$INPUT" \
        | tr '\n' ' ' \
        | sed -n 's/.*"model"[^{]*{[^}]*"display_name"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p')
fi

[ -z "$name" ] && exit 0

label=$(alias_for "$name")

# whitelist + length cap. blocks ansi-escape injection if a future claude build
# ever surfaces user-controlled strings in the model field.
label=$(printf '%s' "$label" | tr -cd 'A-Za-z0-9 ._-' | head -c 20)
[ -z "$label" ] && exit 0

# fable 5 gets a loud badge -- bold white on red -- so there's no missing
# which model is driving. matched on the raw name so `claude-fable-5` (id
# fallback, no alias) lights up too. later fables (5.1 and up) are ordinary.
case "$name" in
    "Fable 5"|"Fable 5 ("*|*fable-5) printf '\033[1;%s;4%sm[%s]\033[0m' "$SL_BWHITE" "${SL_RED#3}" "$label" ;;
    *)                               sl_paint "$SL_BLUE" "[$label]" ;;
esac
