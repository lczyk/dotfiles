#!/usr/bin/env bats
# tests for stow/common/git/.config/git/hooks/pre-commit
# shims `git` on PATH so tests can feed an arbitrary `git diff --cached` output
# w/out building a real repo.

setup() {
    HOOK="$BATS_TEST_DIRNAME/../../stow/common/git/.config/git/hooks/pre-commit"
    SHIMDIR="$BATS_TEST_TMPDIR/bin"
    mkdir -p "$SHIMDIR"
    export PATH="$SHIMDIR:$PATH"
    # the suite runs from inside an agent session, so clear the other markers
    # explicitly -- the human-path tests below only unset CLAUDECODE.
    unset AGENT_SESSION OPENCODE_PID COPILOT_CLI
    export CLAUDECODE=1
}

# write a fake `git` shim that prints $1 verbatim for `git diff --cached`
fake_diff() {
    local out="$BATS_TEST_TMPDIR/diff.out"
    printf '%s' "$1" > "$out"
    cat > "$SHIMDIR/git" <<EOF
#!/usr/bin/env bash
if [ "\$1" = "diff" ] && [ "\$2" = "--cached" ]; then
    cat "$out"
    exit 0
fi
exit 0
EOF
    chmod +x "$SHIMDIR/git"
}

@test "passes when diff is empty" {
    fake_diff ""
    run "$HOOK"
    [ "$status" -eq 0 ]
}

@test "passes on pure ASCII added line" {
    fake_diff $'+hello world\n'
    run "$HOOK"
    [ "$status" -eq 0 ]
}

@test "rejects non-ASCII in added line under CLAUDECODE" {
    for d in $'+hello \xe2\x80\x94 world\n' $'+say \xe2\x80\x9chi\xe2\x80\x9d\n' $'+rocket \xf0\x9f\x9a\x80\n'; do
        fake_diff "$d"
        run "$HOOK"
        [ "$status" -ne 0 ] || { echo "case: $(printf '%q' "$d")"; return 1; }
    done
}

@test "agent markers alone take the strict path" {
    unset CLAUDECODE
    fake_diff $'+hello \xe2\x80\x94 world\n'
    for m in AGENT_SESSION=1 COPILOT_CLI=1 OPENCODE_PID=4242; do
        run env "$m" "$HOOK"
        [ "$status" -ne 0 ] || { echo "marker: $m"; return 1; }
    done
}

@test "non-ASCII on context and removed lines is ignored" {
    for d in $' old \xe2\x80\x94 line\n+new clean line\n' $'-removed \xe2\x80\x94 line\n+new clean line\n'; do
        fake_diff "$d"
        run "$HOOK"
        [ "$status" -eq 0 ] || { echo "case: $(printf '%q' "$d")"; return 1; }
    done
}

@test "non-claude run warns but exits 0" {
    unset CLAUDECODE
    fake_diff $'+hello \xe2\x80\x94 world\n'
    run "$HOOK"
    [ "$status" -eq 0 ]
}

# -- nocommit checks (always block, regardless of CLAUDECODE) --

@test "nocommit in added line is rejected in any casing" {
    for d in $'+print("debug") // nocommit\n' $'+NOCOMMIT: temporary debug dump\n' $'+// NoCommit remove this\n'; do
        fake_diff "$d"
        run "$HOOK"
        [ "$status" -ne 0 ] || { echo "case: $d"; return 1; }
    done
}

@test "nocommit on context and removed lines is ignored" {
    for d in $' old line // nocommit\n+new clean line\n' $'-removed line // nocommit\n+new clean line\n'; do
        fake_diff "$d"
        run "$HOOK"
        [ "$status" -eq 0 ] || { echo "case: $d"; return 1; }
    done
}

@test "rejects nocommit even in non-claude mode" {
    unset CLAUDECODE
    fake_diff $'+debug print // nocommit\n'
    run "$HOOK"
    [ "$status" -ne 0 ]
}

# -- trailing whitespace --

@test "trailing space or tab on added line is rejected" {
    for d in $'+hello   \n' $'+hello\t\n'; do
        fake_diff "$d"
        run "$HOOK"
        [ "$status" -ne 0 ] || { echo "case: $(printf '%q' "$d")"; return 1; }
    done
}

@test "ignores trailing whitespace on context lines" {
    fake_diff $' old line   \n+clean\n'
    run "$HOOK"
    [ "$status" -eq 0 ]
}

# -- secret scan --

# REGRESSION: sk-proj, Slack, and unquoted env-file secrets passed the scan
@test "rejects known secret shapes in added lines" {
    for d in \
        $'+aws_key = "AKIAIOSFODNN7EXAMPLE"\n' \
        $'+token = ghp_abcdefghijklmnopqrstuvwxyz0123456789\n' \
        $'+OPENAI=sk-abcdefghijklmnopqrstuvwxyz0123\n' \
        $'+OPENAI=sk-proj-AbCdEfGhIjKlMnOpQrStUvWxYz123456\n' \
        $'+ANTHROPIC=sk-ant-abcdefghijklmnopqrstuvwxyz0123\n' \
        $'+SLACK=xoxb-123456789012-abcdefghijkl\n' \
        $'+-----BEGIN RSA PRIVATE KEY-----\n' \
        $'+password = "hunter2hunter2"\n' \
        $'+api_key: "abcd1234efgh5678"\n' \
        $'+PASSWORD=hunter2hunter2\n' \
        $'+export API_KEY=abcdefgh12345678\n'; do
        fake_diff "$d"
        run "$HOOK"
        [ "$status" -ne 0 ] || { echo "case: $d"; return 1; }
    done
}

@test "ignores empty password and call-expression lookalikes" {
    for d in $'+password = ""\n' $'+result = fetch(token=some_value)\n' $'+token = getToken()\n'; do
        fake_diff "$d"
        run "$HOOK"
        [ "$status" -eq 0 ] || { echo "case: $d"; return 1; }
    done
}

@test "secrets blocked even in non-claude mode" {
    unset CLAUDECODE
    fake_diff $'+token = ghp_abcdefghijklmnopqrstuvwxyz0123456789\n'
    run "$HOOK"
    [ "$status" -ne 0 ]
}

# -- added lines whose content starts with '+' (regression: ^\+[^+] bypass) --

@test "every check still applies to an added line starting with ++" {
    for d in \
        $'+++counter; // password="supersecret123"\n' \
        $'+++counter; // caf\xc3\xa9\n' \
        $'+++counter;   \n' \
        $'+++counter; // nocommit\n'; do
        fake_diff "$d"
        run "$HOOK"
        [ "$status" -ne 0 ] || { echo "case: $(printf '%q' "$d")"; return 1; }
    done
}

# REGRESSION: a nocommit in a file header path blocked the commit
@test "+++ file header lines are not content" {
    for d in $'+++ b/file\xe2\x80\x94name\n+ascii content\n' $'+++ b/file \n+clean content\n' $'+++ b/nocommit-notes.md\n+clean content\n'; do
        fake_diff "$d"
        run "$HOOK"
        [ "$status" -eq 0 ] || { echo "case: $(printf '%q' "$d")"; return 1; }
    done
}

# -- fallback path (no ripgrep): regression for the fail-open `grep -P` bug --

@test "fallback rejects each check" {
    export PRECOMMIT_NO_RG=1
    for d in \
        $'+hello \xe2\x80\x94 world\n' \
        $'+token = ghp_abcdefghijklmnopqrstuvwxyz0123456789\n' \
        $'+PASSWORD=hunter2hunter2\n' \
        $'+hello   \n' \
        $'+hello\t\n' \
        $'+debug print // nocommit\n'; do
        fake_diff "$d"
        run "$HOOK"
        [ "$status" -ne 0 ] || { echo "case: $(printf '%q' "$d")"; return 1; }
    done
}

@test "fallback passes on clean added line" {
    export PRECOMMIT_NO_RG=1
    fake_diff $'+hello world\n'
    run "$HOOK"
    [ "$status" -eq 0 ]
}

# -- diff invocation hardening --

# REGRESSION: a diff.external or textconv in the user's git config blinded every pattern
@test "requests a plain diff (no ext-diff, color, or textconv)" {
    cat > "$SHIMDIR/git" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" > "$FLAGS_OUT"
EOF
    chmod +x "$SHIMDIR/git"
    export FLAGS_OUT="$BATS_TEST_TMPDIR/flags"
    run "$HOOK"
    run cat "$FLAGS_OUT"
    [[ "$output" == *"--no-ext-diff"* ]] || false
    [[ "$output" == *"--no-color"* ]] || false
    [[ "$output" == *"--no-textconv"* ]]
}
