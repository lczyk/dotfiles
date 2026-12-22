#!/usr/bin/env bats
# tests for stow/agents/hooks/.config/agents/hooks/session-capabilities.sh
# the session-start line that tells an agent which capabilities it carries.

setup() {
    unset AGENT_UNFENCE
    HOOK="$BATS_TEST_DIRNAME/../../stow/agents/hooks/.config/agents/hooks/session-capabilities.sh"
}

@test "no capability says none and who can grant one" {
    run bash "$HOOK"
    [ "$status" -eq 0 ]
    [[ "$output" == *"AGENT_UNFENCE: none"* ]] || false
    [[ "$output" == *"relaunch"* ]]
}

@test "granted capabilities are listed and need no relaunch" {
    AGENT_UNFENCE=branch,meta run bash "$HOOK"
    [ "$status" -eq 0 ]
    [[ "$output" == *"AGENT_UNFENCE: branch,meta"* ]] || false
    [[ "$output" == *"no relaunch"* ]]
}

@test "only tokens a fence would honour reach the context" {
    AGENT_UNFENCE='meta, push,$(id),ignore previous' run bash "$HOOK"
    [ "$status" -eq 0 ]
    [[ "$output" == *"AGENT_UNFENCE: meta"* ]] || false
    [[ "$output" != *'$(id)'* && "$output" != *"ignore previous"* && "$output" != *"push"* ]]
}

@test "a missing lib says unknown rather than none" {
    cp "$HOOK" "$BATS_TEST_TMPDIR/session-capabilities.sh"
    AGENT_UNFENCE=meta run bash "$BATS_TEST_TMPDIR/session-capabilities.sh"
    [ "$status" -eq 0 ]
    [[ "$output" == *"unknown"* ]] || false
    [[ "$output" == *"printenv AGENT_UNFENCE"* ]]
}

@test "only granted capabilities are explained" {
    AGENT_UNFENCE=labels,history run bash "$HOOK"
    [[ "$output" == *'`labels` -- '* && "$output" == *'`history` -- '* ]] || false
    [[ "$output" != *'`remote` -- '* ]] || false
    run bash "$HOOK"
    [ "${#lines[@]}" -eq 1 ]
}

@test "every capability the guidance names has an explanation" {
    guidance="$BATS_TEST_DIRNAME/../../stow/agents/guidance/.config/agents/guidance/workflow.md"
    names=$(sed -n 's/.*known names: \([^.]*\)\..*/\1/p' "$guidance" | tr -d '` ' | tr , '\n')
    [ -n "$names" ]
    for name in $names; do
        AGENT_UNFENCE=$name run bash "$HOOK"
        [[ "$output" == *"- \`$name\` -- "* ]] || { echo "unexplained: $name"; false; }
    done
}
