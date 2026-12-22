#!/usr/bin/env bats
# tests for stow/agents/hooks/.config/agents/hooks/discourage-bare-tail.sh
# the policy reads a neutral shell request and exits 0 with a hint for a bare `| tail`
# / `| head` (or process substitution) that isn't tee'd to /tmp/ai/log/.

setup() {
    HOOK="$BATS_TEST_DIRNAME/../../stow/agents/hooks/.config/agents/hooks/discourage-bare-tail.sh"
}

# pipe a neutral shell request with the given command.
fire() {
    local cmd="$1"
    printf '{"version":1,"operation":"shell","command":%s}' "$(printf '%s' "$cmd" | jq -Rs .)" \
        | "$HOOK"
}

# -- hints: bare pipe to tail / head ----------------------------------

@test "hints for bare | tail and | head, with or without a space" {
    local c
    for c in "make test | tail" "cargo build 2>&1 | tail -50" "FOO=1 ./run.sh | head -20" "cmd |tail"; do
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

# -- cheap producers: rerunning costs nothing ---------------------------

@test "no hint when a cheap command feeds the pipe" {
    local c
    for c in "cat big.log | tail" "grep -E 'a|b' x | head -20" "FOO=1 git log | head" "/bin/ls -la |tail" \
        "x=\$(git log | head -1)" "for f in *; do wc -l \$f | tail -1; done" "tail <(sort x)" \
        "(cd /tmp; ls | head)" 'rg "tee|head|tail" file'; do
        run fire "$c"
        [ "$status" -eq 0 ] || { echo "status: $c"; return 1; }
        [ -z "$output" ] || { echo "hinted: $c"; return 1; }
    done
}

@test "a cheap command does not hide a slow one after it" {
    local c
    for c in "ls | head; make test | tail" "cd /tmp && make test | tail" "ls
make test | tail"; do
        run fire "$c"
        [[ "$output" == HINT:* ]] || { echo "no hint: $c"; return 1; }
    done
}

@test "the hint is one line" {
    run fire "make test | tail"
    [ "${#lines[@]}" -eq 1 ]
}
