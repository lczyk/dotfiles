#!/usr/bin/env bats
# tests for stow/common/agent-hooks/.config/agent-hooks/enforce-tmp-ai.sh
# the policy reads harness-neutral shell/write requests and exits 2 to deny
# writes to /tmp outside /tmp/ai/.

setup() {
    HOOK="$BATS_TEST_DIRNAME/../../stow/common/agent-hooks/.config/agent-hooks/enforce-tmp-ai.sh"
}

# fire a neutral shell request.
fire() {
    local cmd="$1"
    printf '{"version":1,"operation":"shell","command":%s}' "$(printf '%s' "$cmd" | jq -Rs .)" \
        | "$HOOK"
}

# fire a neutral write request with one destination path.
fire_write() {
    local path="$1"
    printf '{"version":1,"operation":"write","write_paths":[%s]}' "$(printf '%s' "$path" | jq -Rs .)" \
        | "$HOOK"
}

# Normalize patch destinations as a harness adapter would, then fire the policy.
fire_patch() {
    local patch="$1"
    local paths

    paths=$(
        printf '%s\n' "$patch" |
            sed -nE \
                -e 's/^\*\*\* (Add|Update) File: (.*)$/\2/p' \
                -e 's/^\*\*\* Move to: (.*)$/\1/p' |
            jq -Rsc 'split("\n") | map(select(length > 0))'
    )
    printf '{"version":1,"operation":"write","write_paths":%s}' "$paths" | "$HOOK"
}

# -- Bash: blocked redirects outside /tmp/ai ------------------------

@test "blocks redirects and tee into /tmp: plain, glued, fd, quoted, heredoc" {
    local c
    for c in "cmd > /tmp/foo.sh" "cmd >> /tmp/foo" "cmd >/tmp/foo.txt" "cmd 2>/tmp/err.log" \
        "cmd | tee /tmp/out.txt" "cat > /tmp/script.sh <<'EOF'" \
        "cmd > \"/tmp/out.txt\"" "cmd > '/tmp/out.txt'" "cmd | tee \"/tmp/out.txt\"" \
        "cmd > \"/tmp/ai/../out.txt\"" "cmd > /tmp/ai/../out.txt"; do
        run fire "$c"
        [ "$status" -eq 2 ] || { echo "allowed: $c"; return 1; }
    done
}

@test "blocks a line-continued redirect" {
    run fire "cmd > \\
/tmp/out.txt"
    [ "$status" -eq 2 ]
}

# -- Bash: allowed under /tmp/ai ------------------------------------

@test "allows redirects, tee, quoted targets and touch or mkdir under /tmp/ai" {
    local c
    for c in "cmd > /tmp/ai/foo.sh" "cmd 2>&1 | tee /tmp/ai/log/x.log | tail -5" \
        "cmd > \"/tmp/ai/out.txt\"" "touch /tmp/ai/out.txt" "mkdir -p /tmp/ai/log"; do
        run fire "$c"
        [ "$status" -eq 0 ] || { echo "blocked: $c"; return 1; }
    done
}

# -- Bash: reads and non-/tmp writes are fine ---------------------------

@test "allows reads of /tmp, writes outside /tmp, and project copies or curl" {
    local c
    for c in "cat /tmp/some-other-tool-output" "cmd > /var/tmp/foo" "ls -la /tmp" \
        "cp /tmp/some-existing.txt ./notes.md" "cp a.md b.md" "curl -o page.html https://example.com"; do
        run fire "$c"
        [ "$status" -eq 0 ] || { echo "blocked: $c"; return 1; }
    done
}

# -- Bash: other commands that create files -----------------------------

@test "blocks touch, mkdir, cp, mv, curl -o, dd of=, tar -C into /tmp" {
    local c
    for c in "touch /tmp/out.txt" "mkdir -p /tmp/scratch" "cp notes.md /tmp/out.md" \
        "mv notes.md /tmp/out.md" "curl -o /tmp/page.html https://example.com" \
        "dd if=/dev/zero of=/tmp/blob bs=1k count=1" "tar -xf pkg.tar -C /tmp" \
        "mkdir \"/tmp/x\""; do
        run fire "$c"
        [ "$status" -eq 2 ] || { echo "allowed: $c"; return 1; }
    done
}

@test "allows relative paths with a tmp dir in them" {
    run fire "mkdir -p build/tmp/cache"
    [ "$status" -eq 0 ]
    run fire "touch ./vendor/tmp/stamp"
    [ "$status" -eq 0 ]
}

@test "allows a root path that only starts with tmp" {
    local cmd
    for cmd in "echo x > /tmpfile.txt" "dd if=x of=/tmpdata.img" "tar -xf a.tar -C /tmpx" "curl -o /tmpout https://example.com"; do
        run fire "$cmd"
        [ "$status" -eq 0 ] || { echo "blocked: $cmd"; return 1; }
    done
}

@test "blocks a .. traversal back out of /tmp/ai in a write path" {
    run fire_write "/tmp/ai/log/../../out.txt"
    [ "$status" -eq 2 ]
}

# -- Bash: mktemp must target /tmp/ai -------------------------------

@test "blocks mktemp without -p /tmp/ai" {
    local c
    for c in "f=\$(mktemp)" "mktemp -p /tmp"; do
        run fire "$c"
        [ "$status" -eq 2 ] || { echo "allowed: $c"; return 1; }
    done
}

@test "allows mktemp -p /tmp/ai and --tmpdir=/tmp/ai" {
    local c
    for c in "f=\$(mktemp -p /tmp/ai)" "mktemp --tmpdir=/tmp/ai scratch.XXXX"; do
        run fire "$c"
        [ "$status" -eq 0 ] || { echo "blocked: $c"; return 1; }
    done
}

# -- Write / Edit / NotebookEdit: file_path -----------------------------

@test "blocks Write to /tmp, including the /tmp/aiette prefix lookalike" {
    local p
    for p in "/tmp/note.md" "/tmp/aiette/foo"; do
        run fire_write "$p"
        [ "$status" -eq 2 ] || { echo "allowed: $p"; return 1; }
    done
}

@test "allows Write under /tmp/ai, to /tmp/ai exactly, and to the project tree" {
    local p
    for p in "/tmp/ai/note.md" "/tmp/ai" "/Users/marcin/dotfiles/foo.txt"; do
        run fire_write "$p"
        [ "$status" -eq 0 ] || { echo "blocked: $p"; return 1; }
    done
}

# -- Patch: paths come from patch headers -----------------------------------

@test "blocks patch Add, Update and Move-to headers that land in /tmp" {
    local p
    local patches=(
        $'*** Begin Patch\n*** Add File: /tmp/note.md\n+text\n*** End Patch'
        $'*** Begin Patch\n*** Update File: /private/tmp/note.md\n@@\n-old\n+new\n*** End Patch'
        $'*** Begin Patch\n*** Update File: note.md\n*** Move to: /tmp/note.md\n*** End Patch'
    )
    for p in "${patches[@]}"; do
        run fire_patch "$p"
        [ "$status" -eq 2 ] || { echo "allowed: $p"; return 1; }
    done
}

@test "allows patch Delete under /tmp, and patch headers under /tmp/ai or the project" {
    # deletes aren't scratch creation -- same stance as reads
    local p
    local patches=(
        $'*** Begin Patch\n*** Delete File: /tmp/stray.md\n*** End Patch'
        $'*** Begin Patch\n*** Add File: /tmp/ai/note.md\n+text\n*** End Patch'
        $'*** Begin Patch\n*** Update File: src/main.rs\n@@\n-old\n+new\n*** End Patch'
    )
    for p in "${patches[@]}"; do
        run fire_patch "$p"
        [ "$status" -eq 0 ] || { echo "blocked: $p"; return 1; }
    done
}

@test "patch mode ignores shell-looking text in file contents" {
    run fire_patch $'*** Begin Patch\n*** Update File: README.md\n@@\n-old\n+cmd > /tmp/not-a-write-by-the-hook.md\n*** End Patch'
    [ "$status" -eq 0 ]
}

# -- regex engine cascade: same verdict under rg / grep / awk -----------

@test "every regex engine blocks /tmp redirect and allows /tmp/ai" {
    local e
    for e in rg grep awk; do
        RE_ENGINE=$e run fire "cmd > /tmp/foo"
        [ "$status" -eq 2 ] || { echo "allowed /tmp: $e"; return 1; }
        RE_ENGINE=$e run fire "cmd > /tmp/ai/foo"
        [ "$status" -eq 0 ] || { echo "blocked /tmp/ai: $e"; return 1; }
    done
}

# -- known gaps (xfail) -------------------------------------------------
# documented TODOs in the hook -- need real shell parsing. each asserts the
# IDEAL verdict and is skipped; drop the skip once the hook handles it.

@test "xfail: cp dest under /tmp should be blocked" {
    skip "hook only sees redirects/tee/mktemp, not cp/mv/touch dest args"
    run fire "cp foo /tmp/bar"
    [ "$status" -eq 2 ]
}

@test "xfail: cd /tmp then relative touch should be blocked" {
    skip "relative path after cd needs shell-state tracking"
    run fire "cd /tmp; touch scratch"
    [ "$status" -eq 2 ]
}

@test "xfail: literal '> /tmp/x' inside a quoted string should be allowed" {
    skip "hook can't tell a quoted literal from a real redirect -- over-blocks"
    run fire "git commit -m 'writes > /tmp/x'"
    [ "$status" -eq 0 ]
}
