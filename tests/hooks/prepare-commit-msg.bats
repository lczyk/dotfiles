#!/usr/bin/env bats
# tests for stow/common/git/.config/git/hooks/prepare-commit-msg

setup() {
    HOOK="$BATS_TEST_DIRNAME/../../stow/common/git/.config/git/hooks/prepare-commit-msg"
    MSG="$BATS_TEST_TMPDIR/msg"
    # the suite runs from inside an agent session -- clear every marker so the
    # human-path tests below aren't testing the agent path by accident.
    unset CLAUDECODE AGENT_SESSION OPENCODE_PID COPILOT_CLI
    # fixture repos must not pick up the user's hooksPath / gpgsign.
    export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
    export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t
    export GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
}

write_msg() { printf '%s\n' "$@" > "$MSG"; }

# a clone of a bare remote, one commit, main tracking origin/main. cwd moves
# into it.
tracking_repo() {
    local remote="$BATS_TEST_TMPDIR/remote.git" repo="$BATS_TEST_TMPDIR/repo"
    git init -q --bare -b main "$remote"
    git init -q -b main "$repo"
    cd "$repo" || return 1
    git commit -q --allow-empty -m "first"
    git remote add origin "$remote"
    git push -q -u origin main
}

# -- revert rewriting ------------------------------------------------------

@test "rewrites default revert subject to conventional format" {
    for s in 'feat: prior subject' 'add login page'; do
        write_msg "Revert \"$s\""
        run "$HOOK" "$MSG"
        [ "$status" -eq 0 ] || { echo "case: $s"; return 1; }
        [ "$(head -n1 "$MSG")" = "revert: \"$s\"" ] || { echo "case: $s"; return 1; }
    done
}

@test "preserves body after rewrite" {
    printf 'Revert "feat: thing"\n\nThis reverts commit abc123.\n' > "$MSG"
    run "$HOOK" "$MSG"
    [ "$status" -eq 0 ]
    [ "$(head -n1 "$MSG")" = 'revert: "feat: thing"' ]
    [ "$(sed -n '3p' "$MSG")" = "This reverts commit abc123." ]
}

# -- no-op cases -----------------------------------------------------------

@test "leaves subjects that are not a default revert alone" {
    for s in 'feat: add thing' 'revert: "feat: prior subject"' 'fix: Revert "broken thing"'; do
        write_msg "$s"
        run "$HOOK" "$MSG"
        [ "$status" -eq 0 ] || { echo "case: $s"; return 1; }
        [ "$(head -n1 "$MSG")" = "$s" ] || { echo "case: $s"; return 1; }
    done
}

# -- amend of a pushed commit ----------------------------------------------
# git passes `commit HEAD` as $2 $3 for --amend (and -c / -C HEAD).

@test "agent: rejects amend of a pushed HEAD under each agent marker" {
    tracking_repo
    write_msg "first"
    for m in CLAUDECODE=1 AGENT_SESSION=1 COPILOT_CLI=1; do
        run env "$m" "$HOOK" "$MSG" commit HEAD
        [ "$status" -ne 0 ] || { echo "marker: $m"; return 1; }
        [[ "$output" == *"rejected"* && "$output" == *"pushed"* ]] || { echo "marker: $m"; return 1; }
    done
}

@test "agent: rejects amend when upstream is ahead of HEAD" {
    tracking_repo
    git commit -q --allow-empty -m "second"
    git push -q origin main
    git reset -q --hard HEAD~1
    write_msg "first"
    CLAUDECODE=1 run "$HOOK" "$MSG" commit HEAD
    [ "$status" -ne 0 ]
}

@test "agent: allows amend of an unpushed commit" {
    tracking_repo
    git commit -q --allow-empty -m "local only"
    write_msg "local only"
    CLAUDECODE=1 run "$HOOK" "$MSG" commit HEAD
    [ "$status" -eq 0 ]
}

@test "agent: allows amend with no upstream" {
    git init -q -b main "$BATS_TEST_TMPDIR/repo"
    cd "$BATS_TEST_TMPDIR/repo"
    git commit -q --allow-empty -m "first"
    write_msg "first"
    CLAUDECODE=1 run "$HOOK" "$MSG" commit HEAD
    [ "$status" -eq 0 ]
}

@test "agent: allows amend on detached HEAD" {
    tracking_repo
    git checkout -q --detach
    write_msg "first"
    CLAUDECODE=1 run "$HOOK" "$MSG" commit HEAD
    [ "$status" -eq 0 ]
}

@test "agent: allows a normal commit on top of a pushed HEAD" {
    tracking_repo
    write_msg "feat: new thing"
    CLAUDECODE=1 run "$HOOK" "$MSG" message
    [ "$status" -eq 0 ]
}

@test "agent: allows -C of a non-HEAD commit on a pushed branch" {
    tracking_repo
    git commit -q --allow-empty -m "second"
    git push -q origin main
    write_msg "first"
    CLAUDECODE=1 run "$HOOK" "$MSG" commit HEAD~1
    [ "$status" -eq 0 ]
}

@test "human: allows amend when HEAD is pushed" {
    tracking_repo
    write_msg "first"
    run "$HOOK" "$MSG" commit HEAD
    [ "$status" -eq 0 ]
}

@test "outside a repo: amend args do not error" {
    cd "$BATS_TEST_TMPDIR"
    write_msg "first"
    CLAUDECODE=1 run "$HOOK" "$MSG" commit HEAD
    [ "$status" -eq 0 ]
}
