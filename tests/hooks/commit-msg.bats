#!/usr/bin/env bats
# tests for stow/common/git/.config/git/hooks/commit-msg

setup() {
    HOOK="$BATS_TEST_DIRNAME/../../stow/common/git/.config/git/hooks/commit-msg"
    MSG="$BATS_TEST_TMPDIR/msg"
    # the suite runs from inside an agent session, so clear the other markers
    # explicitly -- the human-path tests below only unset CLAUDECODE.
    unset AGENT_SESSION OPENCODE_PID COPILOT_CLI
    export CLAUDECODE=1
}

write_msg() { printf '%s\n' "$1" > "$MSG"; }

# -- conventional commits prefix: valid forms ---------------------------

@test "accepts each valid conventional commits prefix" {
    for s in \
        "feat: add thing" \
        "fix: a bug" \
        "docs(claude): tweak style" \
        "test: cover a branch" \
        "refactor: split a helper" \
        "bench: time the parser" \
        "ci: cache deps" \
        "perf: skip a rescan" \
        "feat(api)!: breaking change" \
        "chore(hooks)?: unverified tweak" \
        "feat(my-scope.v2_x): ok" \
        'revert: "feat: prior subject"' \
        "release: v1.2.3"; do
        write_msg "$s"
        run "$HOOK" "$MSG"
        [ "$status" -eq 0 ] || { echo "case: $s"; return 1; }
    done
}

# -- conventional commits prefix: rejected forms ------------------------

@test "rejects malformed or unknown conventional commits prefix" {
    for s in \
        "update: nope" \
        "TODO: things" \
        "FIXME(api): null deref" \
        "feat add thing" \
        "feat:nospace" \
        "feat(API): nope" \
        "feat(my scope): nope" \
        "feat(): nope" \
        "just some words"; do
        write_msg "$s"
        run "$HOOK" "$MSG"
        [ "$status" -ne 0 ] || { echo "case: $s"; return 1; }
    done
}

# -- co-author ban ------------------------------------------------------

@test "rejects Co-Authored-By trailer in any casing" {
    for m in $'feat: x\n\nCo-Authored-By: Bot <bot@example.com>' $'feat: x\n\nco-authored-by: bot'; do
        write_msg "$m"
        run "$HOOK" "$MSG"
        [ "$status" -ne 0 ] || { echo "case: $m"; return 1; }
    done
}

# -- ?! ban -------------------------------------------------------------

@test "rejects ?! in body" {
    printf 'feat: x\n\nwhat?!\n' > "$MSG"
    run "$HOOK" "$MSG"
    [ "$status" -ne 0 ]
}

@test "accepts !? (surprised question)" {
    printf 'feat: x\n\nreally!?\n' > "$MSG"
    run "$HOOK" "$MSG"
    [ "$status" -eq 0 ]
}

# -- backtick ban -------------------------------------------------------

@test "rejects backticks in subject or body" {
    for m in 'feat: tweak `foo` handling' $'feat: x\n\nuse `bar` instead'; do
        write_msg "$m"
        run "$HOOK" "$MSG"
        [ "$status" -ne 0 ] || { echo "case: $m"; return 1; }
    done
}

# -- ascii only ---------------------------------------------------------

@test "rejects non-ASCII (em-dash, smart quotes, emoji)" {
    for m in $'feat: x \xe2\x80\x94 nope' $'feat: x \xe2\x80\x9cwat\xe2\x80\x9d' $'feat: x \xf0\x9f\x9a\x80'; do
        write_msg "$m"
        run "$HOOK" "$MSG"
        [ "$status" -ne 0 ] || { echo "case: $(printf '%q' "$m")"; return 1; }
    done
}

# -- agent gating -------------------------------------------------------

@test "AGENT_SESSION, COPILOT_CLI and OPENCODE_PID alone take the strict path" {
    unset CLAUDECODE
    write_msg "update: nope"
    for m in AGENT_SESSION=1 COPILOT_CLI=1 OPENCODE_PID=4242; do
        run env "$m" "$HOOK" "$MSG"
        [ "$status" -ne 0 ] || { echo "marker: $m"; return 1; }
    done
}

@test "non-claude run warns but exits 0 on every rule" {
    unset CLAUDECODE
    for m in 'update: nope' $'feat: x\n\nCo-Authored-By: bot' 'feat: tweak `foo`'; do
        write_msg "$m"
        run "$HOOK" "$MSG"
        [ "$status" -eq 0 ] || { echo "case: $m"; return 1; }
    done
}
