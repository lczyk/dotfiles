#!/usr/bin/env bats
# contract tests for Copilot safety and context adapters.

setup() {
    # a capability from the launching session would mask protect-hooks
    unset AGENT_UNFENCE CAVEMAN_DEFAULT_MODE
    REPO="$BATS_TEST_DIRNAME/../.."
    CONFIG_HOME="$BATS_TEST_TMPDIR/config"
    STATE_DIR="$BATS_TEST_TMPDIR/state"
    EVALUATOR="$REPO/stow/common/agent-hooks/.config/agent-hooks/evaluate.sh"
    SAFETY="$REPO/stow/common/copilot/.copilot/hooks/pre-tool-use.js"
    CONTEXT="$REPO/stow/common/copilot/.copilot/hooks/context.js"

    mkdir -p "$CONFIG_HOME" "$STATE_DIR"
    ln -s "$REPO/stow/common/agent-hooks/.config/agent-hooks" "$CONFIG_HOME/agent-hooks"
    ln -s "$REPO/stow/common/agent-skills/.config/agent-skills" "$CONFIG_HOME/agent-skills"
    ln -s "$REPO/stow/common/agent-styles/.config/agent-styles" "$CONFIG_HOME/agent-styles"
}

fire_tool() {
    local tool="$1"
    local args="$2"
    jq -cn --arg tool "$tool" --argjson args "$args" \
        '{toolName: $tool, toolArgs: $args}' |
        env XDG_CONFIG_HOME="$CONFIG_HOME" \
            AGENT_HOOK_EVALUATOR="$EVALUATOR" \
            node "$SAFETY"
}

fire_raw_tool() {
    local tool="$1"
    local args="$2"
    jq -cn --arg tool "$tool" --arg args "$args" \
        '{toolName: $tool, toolArgs: $args}' |
        env XDG_CONFIG_HOME="$CONFIG_HOME" \
            AGENT_HOOK_EVALUATOR="$EVALUATOR" \
            node "$SAFETY"
}

@test "Copilot adapter allows safe shell requests" {
    run fire_tool bash '{"command":"git status"}'
    [ "$status" -eq 0 ]
    [ -z "$output" ]
}

@test "Copilot adapter emits a native JSON denial" {
    run fire_tool bash '{"command":"git push origin main"}'
    [ "$status" -eq 0 ]
    [ "$(printf '%s' "$output" | jq -r '.permissionDecision')" = "deny" ]
    [[ "$(printf '%s' "$output" | jq -r '.permissionDecisionReason')" == BLOCKED:* ]]
}

@test "Copilot adapter parses JSON-string shell arguments" {
    run fire_raw_tool bash '{"command":"brew install jq"}'
    [ "$status" -eq 0 ]
    [ "$(printf '%s' "$output" | jq -r '.permissionDecision')" = "deny" ]
}

@test "Copilot adapter normalizes direct and patch write paths" {
    run fire_tool create '{"path":"/tmp/note.md","content":"x"}'
    [ "$status" -eq 0 ]
    [ "$(printf '%s' "$output" | jq -r '.permissionDecision')" = "deny" ]

    run fire_raw_tool apply_patch $'*** Begin Patch\n*** Add File: /tmp/ai/note.md\n+x\n*** End Patch'
    [ "$status" -eq 0 ]
    [ -z "$output" ]

    run fire_raw_tool apply_patch $'*** Begin Patch\n*** Add File: /tmp/note.md\n+x\n*** End Patch'
    [ "$status" -eq 0 ]
    [ "$(printf '%s' "$output" | jq -r '.permissionDecision')" = "deny" ]
}

@test "Copilot adapter judges deleted paths like any other write" {
    run fire_raw_tool apply_patch $'*** Begin Patch\n*** Delete File: /tmp/ai/stray.md\n*** End Patch'
    [ "$status" -eq 0 ]
    [ -z "$output" ]

    run fire_raw_tool apply_patch "*** Begin Patch"$'\n'"*** Delete File: $HOME/.claude/hooks/safety-adapter.sh"$'\n'"*** End Patch"
    [ "$status" -eq 0 ]
    [ "$(printf '%s' "$output" | jq -r '.permissionDecision')" = "deny" ]

    run fire_raw_tool apply_patch "*** Begin Patch"$'\n'"*** Update File: /tmp/ai/note.md"$'\n'"+x"$'\n'"*** Delete File: $HOME/.config/agent-hooks/evaluate.sh"$'\n'"*** End Patch"
    [ "$status" -eq 0 ]
    [ "$(printf '%s' "$output" | jq -r '.permissionDecision')" = "deny" ]

    run fire_raw_tool apply_patch $'--- a/.claude/settings.json\n+++ /dev/null\n@@ -1 +0,0 @@\n-{}'
    [ "$status" -eq 0 ]
    [ "$(printf '%s' "$output" | jq -r '.permissionDecision')" = "deny" ]
}

@test "Copilot adapter catches a CRLF delete and a protected rename" {
    run fire_raw_tool apply_patch "*** Begin Patch"$'\r\n'"*** Delete File: $HOME/.codex/hooks.json"$'\r\n'"*** End Patch"
    [ "$status" -eq 0 ]
    [ "$(printf '%s' "$output" | jq -r '.permissionDecision')" = "deny" ]

    run fire_raw_tool apply_patch $'diff --git a/keep.md b/keep.md\n--- a/keep.md\n+++ b/keep.md\n@@ -1 +1 @@\n-a\n+b\ndiff --git a/.claude/settings.json b/x/settings.json\nsimilarity index 100%\nrename from .claude/settings.json\nrename to x/settings.json'
    [ "$status" -eq 0 ]
    [ "$(printf '%s' "$output" | jq -r '.permissionDecision')" = "deny" ]
}

@test "Copilot adapter fails closed on malformed writes and evaluator errors" {
    run fire_tool create '{"content":"x"}'
    [ "$status" -eq 0 ]
    [[ "$(printf '%s' "$output" | jq -r '.permissionDecisionReason')" == *"cannot inspect"* ]] || false

    run bash -c 'printf %s "$1" | env AGENT_HOOK_EVALUATOR=/usr/bin/false node "$2"' \
        _ '{"toolName":"bash","toolArgs":{"command":"git status"}}' "$SAFETY"
    [ "$status" -eq 1 ]
    [[ "$output" == *"Copilot safety adapter failed"* ]]
}

@test "session start injects lofi, leaves caveman off by default, and honours configured mode" {
    run env XDG_CONFIG_HOME="$CONFIG_HOME" AGENT_STATE_DIR="$STATE_DIR" \
        node "$CONTEXT" session-start <<<'{"source":"startup"}'
    [ "$status" -eq 0 ]
    [ "$(printf '%s' "$output" | jq -r '.additionalContext' | grep -c 'lofi -- personal writing style')" -eq 1 ]
    [ "$(printf '%s' "$output" | jq -r '.additionalContext' | grep -c 'caveman mode active')" -eq 0 ]
    [ ! -e "$STATE_DIR/caveman-active" ]

    run env XDG_CONFIG_HOME="$CONFIG_HOME" AGENT_STATE_DIR="$STATE_DIR" CAVEMAN_DEFAULT_MODE=full \
        node "$CONTEXT" session-start <<<'{"source":"startup"}'
    [ "$status" -eq 0 ]
    [ "$(printf '%s' "$output" | jq -r '.additionalContext' | grep -c 'lofi -- personal writing style')" -eq 1 ]
    [ "$(printf '%s' "$output" | jq -r '.additionalContext' | grep -c 'caveman mode active -- level: full')" -eq 1 ]
    [ "$(cat "$STATE_DIR/caveman-active")" = "full" ]
}

@test "session start injects the session's capabilities" {
    run env XDG_CONFIG_HOME="$CONFIG_HOME" AGENT_STATE_DIR="$STATE_DIR" AGENT_UNFENCE=meta \
        node "$CONTEXT" session-start <<<'{"source":"startup"}'
    [ "$status" -eq 0 ]
    [ "$(printf '%s' "$output" | jq -r '.additionalContext' | grep -c 'AGENT_UNFENCE: meta')" -eq 1 ]
}

@test "session start honors the shared lofi marker" {
    touch "$STATE_DIR/lofi-off"
    run env XDG_CONFIG_HOME="$CONFIG_HOME" AGENT_STATE_DIR="$STATE_DIR" \
        node "$CONTEXT" session-start <<<'{"source":"startup"}'
    [ "$status" -eq 0 ]
    [ "$(printf '%s' "$output" | jq -r '.additionalContext' | grep -c 'lofi -- personal writing style')" -eq 0 ]
}

@test "prompt tracking updates shared mode state without hook output" {
    run env XDG_CONFIG_HOME="$CONFIG_HOME" AGENT_STATE_DIR="$STATE_DIR" \
        node "$CONTEXT" prompt <<<'{"prompt":"/caveman"}'
    [ "$status" -eq 0 ]
    [ -z "$output" ]
    [ "$(cat "$STATE_DIR/caveman-active")" = "full" ]

    run env XDG_CONFIG_HOME="$CONFIG_HOME" AGENT_STATE_DIR="$STATE_DIR" \
        node "$CONTEXT" prompt <<<'{"prompt":"/caveman ultra"}'
    [ "$status" -eq 0 ]
    [ -z "$output" ]
    [ "$(cat "$STATE_DIR/caveman-active")" = "ultra" ]

    run env XDG_CONFIG_HOME="$CONFIG_HOME" AGENT_STATE_DIR="$STATE_DIR" \
        node "$CONTEXT" prompt <<<'{"prompt":"normal mode"}'
    [ "$status" -eq 0 ]
    [ ! -e "$STATE_DIR/caveman-active" ]
}

@test "caveman independent commands are tracked" {
    run env XDG_CONFIG_HOME="$CONFIG_HOME" AGENT_STATE_DIR="$STATE_DIR" \
        node "$CONTEXT" prompt <<<'{"prompt":"/caveman-commit"}'
    [ "$status" -eq 0 ]
    [ "$(cat "$STATE_DIR/caveman-active")" = "commit" ]
}

@test "Copilot truncation hint does not deny permission" {
    run fire_tool bash '{"command":"cmd | tail"}'
    [ "$status" -eq 0 ]
    [[ "$output" == HINT:* ]] || false
    [[ "$output" != *permissionDecision* ]]
}

@test "Copilot adapter catches quoted and copy protected patches" {
    for patch in $'diff --git a/keep.md b/keep.md\n--- a/keep.md\n+++ b/keep.md\n@@ -1 +1 @@\n-a\n+b\ndiff --git "a/.claude/settings.json" "b/x"\nsimilarity index 100%\nrename from ".claude/settings.json"\nrename to x' $'diff --git a/keep.md b/keep.md\n--- a/keep.md\n+++ b/keep.md\n@@ -1 +1 @@\n-a\n+b\ndiff --git a/x b/stow/common/claude/.claude/hooks/evil.sh\nsimilarity index 100%\ncopy from x\ncopy to stow/common/claude/.claude/hooks/evil.sh'; do
        run fire_raw_tool apply_patch "$patch"
        [ "$status" -eq 0 ]
        [ "$(printf '%s' "$output" | jq -r '.permissionDecision')" = "deny" ] || { echo "not denied"; false; }
    done
}
