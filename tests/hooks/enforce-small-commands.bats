#!/usr/bin/env bats
# tests for stow/agents/hooks/.config/agents/hooks/enforce-small-commands.sh
# the policy reads a neutral shell request and exits 2 to deny a command too
# long to review, or one that writes a file through a long heredoc.

setup() {
    HOOK="${HOOK:-$BATS_TEST_DIRNAME/../../stow/agents/hooks/.config/agents/hooks/enforce-small-commands.sh}"
}

# pipe a neutral shell request with the given command.
fire() {
    local cmd="$1"
    printf '{"version":1,"operation":"shell","command":%s}' "$(printf '%s' "$cmd" | jq -Rs .)" \
        | bash "$HOOK"
}

# <n> numbered lines.
lines() { seq "$1" | sed 's/^/echo /'; }

@test "allows short commands" {
    run fire 'git status --short'
    [ "$status" -eq 0 ]
    run fire "$(lines 40)"
    [ "$status" -eq 0 ]
}

@test "denies a command with too many lines or characters" {
    run fire "$(lines 41)"
    [ "$status" -eq 2 ]
    [[ "$output" == REWRITE:* ]]
    run fire "echo $(printf 'x%.0s' $(seq 2600))"
    [ "$status" -eq 2 ]
}

@test "denies writing a file through a long heredoc, however it is spelled" {
    local body c
    body=$(lines 9)
    for c in \
        "cat > makefile <<'E'"$'\n'"$body"$'\nE' \
        "cat <<E > makefile"$'\n'"$body"$'\nE' \
        "cat >> makefile <<-\"END\""$'\n'"$body"$'\n\tEND' \
        "mkdir -p d && cat > d/f << E"$'\n'"$body"$'\nE' \
        "tee f <<E"$'\n'"$body"$'\nE'; do
        run fire "$c"
        [ "$status" -eq 2 ] || { echo "allowed: $c"; return 1; }
        [[ "$output" == *file-write* ]]
    done
}

@test "allows a short heredoc, and one fed to a program" {
    local c
    for c in \
        $'cat > f <<E\none\ntwo\nE' \
        "python3 - <<'E'"$'\n'"$(lines 20)"$'\nE' \
        "grep x <<< 'cat > f'" \
        $'cat f > g\n'"$(lines 20)"; do
        run fire "$c"
        [ "$status" -eq 0 ] || { echo "denied: $c"; return 1; }
    done
}

@test "counts only the heredoc body, not what follows it" {
    run fire $'cat > f <<E\none\nE\n'"$(lines 20)"
    [ "$status" -eq 0 ]
}
