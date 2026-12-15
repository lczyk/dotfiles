#!/usr/bin/env bats
# contract tests for Kimi's caveman and lofi context hooks.

setup() {
    REPO="$BATS_TEST_DIRNAME/../.."
    HOOKS="$REPO/stow/agents/kimi-code/.kimi-code/hooks"
    ACTIVATE="$HOOKS/caveman-activate.js"
    TRACKER="$HOOKS/caveman-mode-tracker.js"
    CONFIG="$REPO/stow/agents/kimi-code/.kimi-code/config.toml"

    export AGENT_STATE_DIR="$BATS_TEST_TMPDIR/state"
    export XDG_CONFIG_HOME="$BATS_TEST_TMPDIR/config"
    unset CAVEMAN_DEFAULT_MODE
    mkdir -p "$AGENT_STATE_DIR" "$XDG_CONFIG_HOME/agents"
    ln -s "$REPO/stow/agents/skills/.config/agents/skills" "$XDG_CONFIG_HOME/agents/skills"
    ln -s "$REPO/stow/agents/styles/.config/agents/styles" "$XDG_CONFIG_HOME/agents/styles"
    FLAG="$AGENT_STATE_DIR/caveman-active"
}

fire() {
    jq -cn --arg prompt "$1" '{prompt: $prompt}' | node "$TRACKER"
}

activate() {
    jq -cn --arg source "$1" '{source: $source}' | node "$ACTIVATE"
}

flag() {
    cat "$FLAG" 2>/dev/null || echo "(none)"
}

hook_command() {
    python3 -c 'import sys, tomllib; print(next(h["command"] for h in tomllib.load(open(sys.argv[1], "rb"))["hooks"] if "/" + sys.argv[2] in h["command"]))' "$CONFIG" "$1"
}

@test "startup is off by default and emits filtered caveman rules when enabled" {
    run activate startup
    [ "$status" -eq 0 ]
    [ -z "$output" ]
    [ "$(flag)" = "(none)" ]

    run env CAVEMAN_DEFAULT_MODE=full bash -c 'jq -cn "{source:\"startup\"}" | node "$1"' _ "$ACTIVATE"
    [ "$status" -eq 0 ]
    [[ "$output" == *"caveman mode active -- level: full"* ]] || false
    [[ "$output" == *"drop articles, fragments ok"* ]] || false
    [[ "$output" != *"abbreviate prose words"* ]] || false
    [[ "$output" != \{* ]] || false
    [ "$(flag)" = "full" ]
}

@test "resume preserves a selected mode and clear preserves deactivation" {
    activate startup >/dev/null
    fire "/skill:caveman ultra" >/dev/null
    run activate resume
    [[ "$output" == *"level: ultra"* ]] || false
    [ "$(flag)" = "ultra" ]

    fire "/skill:caveman off" >/dev/null
    run activate clear
    [ -z "$output" ]
    [ "$(flag)" = "(none)" ]
}

@test "configured default and off mode are honoured" {
    CAVEMAN_DEFAULT_MODE=lite activate startup >/dev/null
    [ "$(flag)" = "lite" ]
    CAVEMAN_DEFAULT_MODE=off activate startup >/dev/null
    [ "$(flag)" = "(none)" ]
}

@test "Kimi skill commands toggle caveman and emit plain reinforcement" {
    run fire "/skill:caveman ultra"
    [ "$status" -eq 0 ]
    [ "$(flag)" = "ultra" ]
    [[ "$output" == "caveman mode active (ultra)."* ]] || false
    [[ "$output" != \{* ]] || false

    fire "/skill:caveman sideways" >/dev/null
    [ "$(flag)" = "ultra" ]
    fire "/skill:caveman off" >/dev/null
    [ "$(flag)" = "(none)" ]
}

@test "Kimi content-part payloads toggle caveman" {
    run bash -c 'jq -cn '\''{prompt: [{type: "text", text: "/skill:caveman ultra"}]}'\'' | node "$1"' _ "$TRACKER"
    [ "$status" -eq 0 ]
    [ "$(flag)" = "ultra" ]
    [[ "$output" == "caveman mode active (ultra)."* ]]
}

@test "bare skill command activates full when default is off, or uses configured default" {
    fire "/skill:caveman" >/dev/null
    [ "$(flag)" = "full" ]
    export CAVEMAN_DEFAULT_MODE=lite
    fire "/skill:caveman" >/dev/null
    [ "$(flag)" = "lite" ]
}

@test "deactivation is strict and scheduled tasks stay untouched" {
    fire "/skill:caveman full" >/dev/null
    fire "explain why stop caveman clears the mode" >/dev/null
    [ "$(flag)" = "full" ]
    fire "stop caveman" >/dev/null
    [ "$(flag)" = "(none)" ]

    fire "/skill:caveman ultra" >/dev/null
    run fire '<scheduled-task id="1">check deploy</scheduled-task>'
    [ -z "$output" ]
    [ "$(flag)" = "ultra" ]
}

@test "independent commit mode is tracked without per-turn reinforcement" {
    run fire "/skill:caveman-commit"
    [ "$status" -eq 0 ]
    [ -z "$output" ]
    [ "$(flag)" = "commit" ]
}

@test "lofi startup and reminder hooks honour the shared off marker" {
    run bash -c "$(hook_command lofi.md)"
    [ "$status" -eq 0 ]
    [[ "$output" == *"lofi -- personal writing style"* ]] || false
    run bash -c "$(hook_command lofi-reminder.md)"
    [[ "$output" == *"lofi on. lowercase everything"* ]] || false

    mkdir -p "$AGENT_STATE_DIR"
    touch "$AGENT_STATE_DIR/lofi-off"
    run bash -c "$(hook_command lofi.md)"
    [ "$status" -eq 0 ]
    [ -z "$output" ]
    run bash -c "$(hook_command lofi-reminder.md)"
    [ "$status" -eq 0 ]
    [ -z "$output" ]
}

@test "Kimi config wires native tool, startup and prompt hooks" {
    run python3 - "$CONFIG" <<'PY'
import sys
import tomllib
with open(sys.argv[1], "rb") as file:
    config = tomllib.load(file)
hooks = config["hooks"]
assert [hook["event"] for hook in hooks] == [
    "PreToolUse", "PreToolUse", "SessionStart", "SessionStart",
    "SessionStart", "UserPromptSubmit", "UserPromptSubmit"
]
assert all(hook["timeout"] == 5 for hook in hooks)
assert hooks[0]["matcher"] == "Bash"
assert "safety-adapter.sh\" shell" in hooks[0]["command"]
assert hooks[1]["matcher"] == "Write|Edit"
assert "safety-adapter.sh\" write" in hooks[1]["command"]
assert "caveman-activate.js" in hooks[2]["command"]
assert "agents/styles/lofi.md" in hooks[3]["command"]
assert "agents/hooks/session-capabilities.sh" in hooks[4]["command"]
assert "caveman-mode-tracker.js" in hooks[5]["command"]
assert "agents/styles/lofi-reminder.md" in hooks[6]["command"]
state = "${AGENT_STATE_DIR:-${XDG_CONFIG_HOME:-$HOME/.config}/agents/state}"
assert state in hooks[3]["command"]
assert state in hooks[6]["command"]
PY
    [ "$status" -eq 0 ]
}
