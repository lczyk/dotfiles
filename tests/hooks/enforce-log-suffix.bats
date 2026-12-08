#!/usr/bin/env bats
# tests for stow/common/agent-hooks/.config/agent-hooks/enforce-log-suffix.sh
# the policy reads a neutral shell request and exits 2 to deny any write under
# /tmp/ai/log/ whose final path component is not *.log.

setup() {
    HOOK="$BATS_TEST_DIRNAME/../../stow/common/agent-hooks/.config/agent-hooks/enforce-log-suffix.sh"
}

# pipe a neutral shell request with the given command.
fire() {
    local cmd="$1"
    printf '{"version":1,"operation":"shell","command":%s}' "$(printf '%s' "$cmd" | jq -Rs .)" \
        | "$HOOK"
}

# -- blocked: non-.log file under the log dir ---------------------------

@test "blocks a non-.log file under the log dir, however it is written" {
    local c
    for c in "cmd 2>&1 | tee /tmp/ai/log/foo.txt" "cmd > /tmp/ai/log/foo 2>&1" \
        "cmd >/tmp/ai/log/out.json" "cmd 2>&1 | tee /tmp/ai/log/foo.log.txt | tail -5" \
        "cmd | tee \"/tmp/ai/log/foo.txt\"" "cmd >/tmp/ai/log/x.txt;" "(cmd > /tmp/ai/log/x.txt)" \
        "cmd | tee /tmp/ai/log/a.log /tmp/ai/log/b.txt"; do
        run fire "$c"
        [ "$status" -eq 2 ] || { echo "allowed: $c"; return 1; }
    done
}

# -- blocked: expansions that don't end in .log --------------------------

@test "blocks a name ending in a bare expansion or a .txt name with an expansion" {
    local c
    for c in "cmd > /tmp/ai/log/run\$i" "cmd | tee /tmp/ai/log/run\$i.txt"; do
        run fire "$c"
        [ "$status" -eq 2 ] || { echo "allowed: $c"; return 1; }
    done
}

# -- allowed: .log files ------------------------------------------------

@test "allows .log files via tee, redirect, quotes, trailing ; and several paths" {
    local c
    for c in "cmd 2>&1 | tee /tmp/ai/log/foo.log | tail -50" "cmd > /tmp/ai/log/foo.log 2>&1" \
        "cmd | tee '/tmp/ai/log/foo.log'" "cmd > /tmp/ai/log/foo.log;" \
        "cmd | tee /tmp/ai/log/a.log /tmp/ai/log/b.log" "tail /tmp/ai/log/foo.log"; do
        run fire "$c"
        [ "$status" -eq 0 ] || { echo "blocked: $c"; return 1; }
    done
}

# -- allowed: .log names built with shell expansions ---------------------

@test "allows .log names built with \$var, \${var} or command substitution" {
    local c
    for c in "for i in 1 2 3; do cmd 2>&1 | tee \"/tmp/ai/log/run\$i.log\"; done" \
        "cmd > /tmp/ai/log/run-\${i}.log" "cmd | tee /tmp/ai/log/run-\$(date +%s).log"; do
        run fire "$c"
        [ "$status" -eq 0 ] || { echo "blocked: $c"; return 1; }
    done
}

# -- allowed: glob patterns match existing files, they aren't targets -----

@test "allows globs and brace expansions under the log dir" {
    local c
    for c in "ls /tmp/ai/log/live-*" "rm /tmp/ai/log/old-*.txt" "cat /tmp/ai/log/run-?.log" \
        "cat /tmp/ai/log/{a,b}.log"; do
        run fire "$c"
        [ "$status" -eq 0 ] || { echo "blocked: $c"; return 1; }
    done
}

# -- allowed: the dir itself --------------------------------------------

@test "allows mkdir and ls of the log dir, with or without trailing slash" {
    local c
    for c in "mkdir -p /tmp/ai/log" "mkdir -p /tmp/ai/log/" "ls /tmp/ai/log/"; do
        run fire "$c"
        [ "$status" -eq 0 ] || { echo "blocked: $c"; return 1; }
    done
}

# -- allowed: nothing under the log dir ---------------------------------

@test "allows paths outside the log dir and plain commands" {
    local c
    for c in "cmd > /tmp/other/foo.txt" "cmd > /var/log/foo.txt" "ls -la"; do
        run fire "$c"
        [ "$status" -eq 0 ] || { echo "blocked: $c"; return 1; }
    done
}

# -- regex engine cascade: same verdict under rg / grep / awk -----------

@test "every regex engine blocks non-.log and allows .log" {
    local e
    for e in rg grep awk; do
        RE_ENGINE=$e run fire "cmd > /tmp/ai/log/foo.txt"
        [ "$status" -eq 2 ] || { echo "allowed .txt: $e"; return 1; }
        RE_ENGINE=$e run fire "cmd > /tmp/ai/log/foo.log"
        [ "$status" -eq 0 ] || { echo "blocked .log: $e"; return 1; }
        RE_ENGINE=$e run fire "cmd | tee /tmp/ai/log/a.log /tmp/ai/log/b.txt"
        [ "$status" -eq 2 ] || { echo "allowed second path: $e"; return 1; }
    done
}
