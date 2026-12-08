#!/usr/bin/env bats
# tests for stow/common/agent-hooks/.config/agent-hooks/enforce-rm-guard.sh
# the policy reads a neutral shell request and exits 2 to deny an rm whose
# argument holds a variable that is not guarded with ${VAR:?}.

setup() {
    HOOK="$BATS_TEST_DIRNAME/../../stow/common/agent-hooks/.config/agent-hooks/enforce-rm-guard.sh"
}

# pipe a neutral shell request with the given command.
fire() {
    local cmd="$1"
    printf '{"version":1,"operation":"shell","command":%s}' "$(printf '%s' "$cmd" | jq -Rs .)" \
        | "$HOOK"
}

denies() {
    local c
    for c in "$@"; do
        run fire "$c"
        [ "$status" -eq 2 ] || { echo "allowed: $c"; return 1; }
    done
}

allows() {
    local c
    for c in "$@"; do
        run fire "$c"
        [ "$status" -eq 0 ] || { echo "denied: $c"; return 1; }
    done
}

@test "denies rm on an unguarded variable, however it is spelled" {
    denies \
        'rm -f "$M/$bats"' \
        'rm $f' \
        'rm -rf "${dir}/build"' \
        'rm -rf "${dir:-}/build"' \
        'rm "${f%/}"' \
        'rm -- "$1"' \
        'rm -rf /tmp/ai/x "$also"' \
        'rm -f "${M:?}/$bats"'
}

@test "denies rm wherever it sits in command position" {
    denies \
        'M=/tmp/ai/m; rm -f "$M/x"' \
        'cd /tmp/ai && rm -rf "$d"' \
        'for f in a b; do rm "$f"; done' \
        'if true; then rm "$f"; fi' \
        $'d=/tmp/ai/d\nrm -rf "$d"' \
        $'rm -rf \\\n    "$d"' \
        '(cd /tmp/ai; rm "$f")' \
        'sudo rm -rf "$d"' \
        'command rm "$f"' \
        '/bin/rm "$f"' \
        'FOO=1 rm "$f"' \
        'ls | xargs -I {} rm "$d/{}"'
}

@test "the denial names the guarded form and the variables" {
    run fire 'rm -f "$M/${bats}"'
    [ "$status" -eq 2 ]
    [[ "$output" == REWRITE:* ]] || false
    [[ "$output" == *'${M:?}'* ]] || false
    [[ "$output" == *'${bats:?}'* ]]
}

@test "allows guarded variables and literal paths" {
    allows \
        'rm -f "${M:?}/${bats:?}"' \
        'rm -rf "${dir?}/build"' \
        'rm -rf "${dir:?dir is empty}/build"' \
        'rm -rf /tmp/ai/scratch' \
        'rm -f ./a.txt b.txt' \
        'rm -f /tmp/ai/*.log' \
        'M=/tmp/ai/m; rm -f "${M:?}/x"'
}

@test "allows expansions that are not a variable path" {
    allows \
        'rm "$@"' \
        'rm -f "$(mktemp -p /tmp/ai)"' \
        "rm 'cost-\$5.txt'"
}

@test "allows variables outside rm arguments" {
    allows \
        'echo "$HOME"; rm -f /tmp/ai/x' \
        'rm -f /tmp/ai/x; echo "$HOME"' \
        'rm -f /tmp/ai/x && ls "$d"' \
        'git rm "$f"' \
        'docker rm "$cid"' \
        'echo rm "$f"' \
        'ls "$dir"' \
        'firmware "$x"'
}
