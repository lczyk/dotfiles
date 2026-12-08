#!/usr/bin/env bats
# tests for stow/common/agent-hooks/.config/agent-hooks/discourage-bare-tail.sh
# the policy reads a neutral shell request and exits 0 with a hint for a bare `| tail`
# / `| head` (or process substitution) that isn't tee'd to /tmp/ai/log/.

setup() {
    HOOK="$BATS_TEST_DIRNAME/../../stow/common/agent-hooks/.config/agent-hooks/discourage-bare-tail.sh"
}

# pipe a neutral shell request with the given command. RE_ENGINE is retained
# for parity checks across available regex implementations.
fire() {
    local cmd="$1"
    printf '{"version":1,"operation":"shell","command":%s}' "$(printf '%s' "$cmd" | jq -Rs .)" \
        | "$HOOK"
}

# -- hints: bare pipe to tail / head ----------------------------------

@test "hints for bare | tail and | head, with or without a space" {
    local c
    for c in "cat big.log | tail" "cat big.log | tail -50" "grep foo big.log | head -20" "cmd |tail"; do
        run fire "$c"
        [ "$status" -eq 0 ] || { echo "status: $c"; return 1; }
        [[ "$output" == HINT:* ]] || { echo "no hint: $c"; return 1; }
    done
}

# -- hints: process-substitution forms --------------------------------

@test "hints for tail and head <(...)" {
    local c
    for c in "tail <(cmd)" "head -5 <(cmd)"; do
        run fire "$c"
        [ "$status" -eq 0 ] || { echo "status: $c"; return 1; }
        [[ "$output" == HINT:* ]] || { echo "no hint: $c"; return 1; }
    done
}

# -- allowed: tee'd into the log dir ------------------------------------

@test "allows tee to log dir then tail or head, any tee form" {
    local c
    for c in "cmd 2>&1 | tee /tmp/ai/log/x.log | tail -50" "cmd 2>&1 | tee -a /tmp/ai/log/x.log | tail" \
        "cmd | tee \"/tmp/ai/log/x.log\" | tail -20" "cmd | tee out.txt /tmp/ai/log/x.log | head"; do
        run fire "$c"
        [ "$status" -eq 0 ] || { echo "status: $c"; return 1; }
        [ -z "$output" ] || { echo "hinted: $c"; return 1; }
    done
}

# -- allowed: no tail / head at all -------------------------------------

@test "allows commands with no tail or head, including substrings of them" {
    local c
    for c in "ls -la" "cat detail.txt" "echo heading | cat"; do
        run fire "$c"
        [ "$status" -eq 0 ] || { echo "status: $c"; return 1; }
        [ -z "$output" ] || { echo "hinted: $c"; return 1; }
    done
}

# -- the tee must be in the SAME pipeline as the tail --------------------

@test "hints for a second, un-tee'd pipeline after && ; or ||" {
    local c
    for c in "cmd | tee /tmp/ai/log/x.log | tail -5 && other | tail -5" \
        "cmd | tee /tmp/ai/log/x.log | tail -5; other | head -5" \
        "cmd | tee /tmp/ai/log/x.log | tail -5 || other | tail -5"; do
        run fire "$c"
        [ "$status" -eq 0 ] || { echo "status: $c"; return 1; }
        [[ "$output" == HINT:* ]] || { echo "no hint: $c"; return 1; }
    done
}

@test "allows chained pipelines when each tees, or chained with a plain command" {
    local c
    for c in "cmd | tee /tmp/ai/log/a.log | tail -5 && other | tee /tmp/ai/log/b.log | tail -5" \
        "cmd | tee /tmp/ai/log/x.log | tail -5 && echo done"; do
        run fire "$c"
        [ "$status" -eq 0 ] || { echo "status: $c"; return 1; }
        [ -z "$output" ] || { echo "hinted: $c"; return 1; }
    done
}

# -- wrapped lines must not open a hole ---------------------------------

@test "hints for a pipe to tail split across lines, plain or line-continued" {
    run fire "cmd |
tail -5"
    [ "$status" -eq 0 ]
    [[ "$output" == HINT:* ]] || false
    run fire "cmd | \\
tail -5"
    [ "$status" -eq 0 ]
    [[ "$output" == HINT:* ]]
}

# -- regex engine cascade: same verdict under rg / grep / awk -----------

@test "every regex engine hints for bare tail and procsub, allows tee'd tail" {
    local e
    for e in rg grep awk; do
        RE_ENGINE=$e run fire "cmd | tail"
        [ "$status" -eq 0 ] || { echo "status: $e"; return 1; }
        [[ "$output" == HINT:* ]] || { echo "no hint: $e bare tail"; return 1; }
        RE_ENGINE=$e run fire "cmd | tee /tmp/ai/log/x.log | tail"
        [ "$status" -eq 0 ] || { echo "status: $e tee"; return 1; }
        [ -z "$output" ] || { echo "hinted: $e tee"; return 1; }
        RE_ENGINE=$e run fire "tail <(cmd)"
        [ "$status" -eq 0 ] || { echo "status: $e procsub"; return 1; }
        [[ "$output" == HINT:* ]] || { echo "no hint: $e procsub"; return 1; }
    done
}

@test "quoted pipeline text stays advisory" {
    run fire 'rg "tee|head|tail" file'
    [ "$status" -eq 0 ]
    [[ "$output" == HINT:* ]]
}
