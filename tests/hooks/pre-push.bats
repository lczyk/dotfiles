#!/usr/bin/env bats
# tests for stow/common/git/.config/git/hooks/pre-push

setup() {
    HOOK="$BATS_TEST_DIRNAME/../../stow/common/git/.config/git/hooks/pre-push"
    SHIMDIR="$BATS_TEST_TMPDIR/bin"
    mkdir -p "$SHIMDIR"
    export PATH="$SHIMDIR:$PATH"
    # the suite runs from inside an agent session -- clear every marker and
    # capability so the human-path tests below aren't testing the agent path
    # by accident.
    unset CLAUDECODE AGENT_SESSION OPENCODE_PID COPILOT_CLI AGENT_UNFENCE
}

# fake git: control merge-base --is-ancestor via arg (0=is-ancestor=ff, 1=non-ff).
fake_git() {
    local ancestor="${1:-0}"
    cat > "$SHIMDIR/git" <<EOF
#!/usr/bin/env bash
if [ "\$1" = "merge-base" ] && [ "\$2" = "--is-ancestor" ]; then
    exit $ancestor
fi
exit 0
EOF
    chmod +x "$SHIMDIR/git"
}

Z=0000000000000000000000000000000000000000

# -- agent block --

@test "blocks push under each agent marker" {
    for m in CLAUDECODE=1 AGENT_SESSION=1 COPILOT_CLI=1 OPENCODE_PID=4242; do
        run env "$m" "$HOOK" </dev/null
        [ "$status" -ne 0 ] || { echo "marker: $m"; return 1; }
    done
}

@test "passes with no input when CLAUDECODE is unset, empty or another value" {
    run "$HOOK" </dev/null
    [ "$status" -eq 0 ] || { echo "case: unset"; return 1; }
    for v in "" 0; do
        run env CLAUDECODE="$v" "$HOOK" </dev/null
        [ "$status" -eq 0 ] || { echo "case: CLAUDECODE=$v"; return 1; }
    done
}

# -- protected-branch ff guard --

@test "ff push to main passes" {
    fake_git 0
    run bash -c "echo 'refs/heads/main abc refs/heads/main def' | '$HOOK' origin git@x"
    [ "$status" -eq 0 ]
}

@test "non-ff push to a protected branch rejected" {
    fake_git 1
    for b in main master trunk release/1.2; do
        run bash -c "echo 'refs/heads/$b abc refs/heads/$b def' | '$HOOK' origin git@x"
        [ "$status" -ne 0 ] || { echo "branch: $b"; return 1; }
    done
}

@test "non-ff push to feature branch allowed" {
    fake_git 1
    run bash -c "echo 'refs/heads/feature abc refs/heads/feature def' | '$HOOK' origin git@x"
    [ "$status" -eq 0 ]
}

@test "delete of main rejected" {
    fake_git 0
    run bash -c "echo 'refs/heads/main $Z refs/heads/main def' | '$HOOK' origin git@x"
    [ "$status" -ne 0 ]
}

@test "delete of feature allowed" {
    fake_git 0
    run bash -c "echo 'refs/heads/feature $Z refs/heads/feature def' | '$HOOK' origin git@x"
    [ "$status" -eq 0 ]
}

@test "new branch push to main (remote sha zero) ff allowed" {
    fake_git 0
    run bash -c "echo 'refs/heads/main abc refs/heads/main $Z' | '$HOOK' origin git@x"
    [ "$status" -eq 0 ]
}

@test "non-ff push to feature by a human stays allowed under AGENT_UNFENCE=push" {
    fake_git 1
    AGENT_UNFENCE=push run bash -c "echo 'refs/heads/feature abc refs/heads/feature def' | '$HOOK' origin git@x"
    [ "$status" -eq 0 ]
}

# -- the push capability --------------------------------------------------
# AGENT_UNFENCE=push lifts the outright agent reject. every ref then gets the
# protected-branch rules, whatever the branch, plus no tags.

@test "push: capability lifts the block under every agent marker" {
    fake_git 0
    for m in CLAUDECODE=1 AGENT_SESSION=1 COPILOT_CLI=1 OPENCODE_PID=4242; do
        run env AGENT_UNFENCE=push "$m" bash -c "echo 'refs/heads/feature abc refs/heads/feature def' | '$HOOK' origin git@x"
        [ "$status" -eq 0 ] || { echo "marker: $m"; return 1; }
    done
}

@test "push: agent ff push to a feature branch or main passes" {
    fake_git 0
    for b in feature main; do
        run env AGENT_UNFENCE=push CLAUDECODE=1 bash -c "echo 'refs/heads/$b abc refs/heads/$b def' | '$HOOK' origin git@x"
        [ "$status" -eq 0 ] || { echo "branch: $b"; return 1; }
    done
}

@test "push: agent push of a new branch passes" {
    fake_git 0
    AGENT_UNFENCE=push CLAUDECODE=1 run bash -c "echo 'refs/heads/feature abc refs/heads/feature $Z' | '$HOOK' origin git@x"
    [ "$status" -eq 0 ]
}

@test "push: agent push with no refs passes" {
    AGENT_UNFENCE=push CLAUDECODE=1 run "$HOOK" origin git@x </dev/null
    [ "$status" -eq 0 ]
}

@test "push: agent non-ff push to feature or main rejected" {
    fake_git 1
    for b in feature main; do
        run env AGENT_UNFENCE=push CLAUDECODE=1 bash -c "echo 'refs/heads/$b abc refs/heads/$b def' | '$HOOK' origin git@x"
        [ "$status" -ne 0 ] || { echo "branch: $b"; return 1; }
        [[ "$output" == *"non-fast-forward"* ]] || { echo "branch: $b"; return 1; }
    done
}

@test "push: agent delete of feature or main rejected" {
    fake_git 0
    for b in feature main; do
        run env AGENT_UNFENCE=push CLAUDECODE=1 bash -c "echo 'refs/heads/$b $Z refs/heads/$b def' | '$HOOK' origin git@x"
        [ "$status" -ne 0 ] || { echo "branch: $b"; return 1; }
        [[ "$output" == *"delete"* ]] || { echo "branch: $b"; return 1; }
    done
}

@test "push: agent tag push rejected, with the follow-tags hint" {
    fake_git 0
    AGENT_UNFENCE=push CLAUDECODE=1 run bash -c "echo 'refs/tags/v1.0 abc refs/tags/v1.0 $Z' | '$HOOK' origin git@x"
    [ "$status" -ne 0 ]
    [[ "$output" == *"--no-follow-tags"* ]]
}

@test "push: agent force invocation rejected even when the push is ff" {
    fake_git 0
    AGENT_UNFENCE=push CLAUDECODE=1 run bash -c "echo 'refs/heads/feature abc refs/heads/feature def' | '$HOOK' origin git@x --force"
    [ "$status" -ne 0 ]
    [[ "$output" == *"--force"* ]]
}

@test "push: one bad ref in a multi-ref push rejects the whole push" {
    fake_git 0
    for bad in "refs/heads/b $Z refs/heads/b def" "refs/tags/v1 abc refs/tags/v1 $Z"; do
        run env AGENT_UNFENCE=push CLAUDECODE=1 bash -c "printf '%s\n' 'refs/heads/a abc refs/heads/a def' '$bad' | '$HOOK' origin git@x"
        [ "$status" -ne 0 ] || { echo "bad ref: $bad"; return 1; }
    done
}

@test "push: composes with other capabilities" {
    fake_git 0
    AGENT_UNFENCE=branch,push,pr CLAUDECODE=1 run bash -c "echo 'refs/heads/feature abc refs/heads/feature def' | '$HOOK' origin git@x"
    [ "$status" -eq 0 ]
}

@test "pr, meta and lookalike values do not lift the agent push block" {
    for v in pr meta branch,history,remote '' pushy nopush; do
        run env "AGENT_UNFENCE=$v" CLAUDECODE=1 "$HOOK" origin git@x </dev/null
        [ "$status" -ne 0 ] || { echo "AGENT_UNFENCE=$v"; return 1; }
    done
}

@test "the agent push block names the capability" {
    CLAUDECODE=1 run "$HOOK" origin git@x </dev/null
    [ "$status" -ne 0 ]
    [[ "$output" == *"AGENT_UNFENCE=push"* ]]
}
