#!/usr/bin/env bats
# tests for stow/common/claude/.claude/statusline.d/10-caveman.sh

setup() {
    BADGE="$BATS_TEST_DIRNAME/../../stow/common/claude/.claude/statusline.d/10-caveman.sh"
    export CLAUDE_CONFIG_DIR="$BATS_TEST_TMPDIR/claude"
    export AGENT_STATE_DIR="$BATS_TEST_TMPDIR/agent-state"
    mkdir -p "$CLAUDE_CONFIG_DIR"
}

strip_ansi() { sed 's/\x1b\[[0-9;]*m//g'; }

# helpers
write_settings() {
    cat > "$CLAUDE_CONFIG_DIR/settings.json"
}
write_flag() {
    mkdir -p "$AGENT_STATE_DIR"
    printf '%s' "$1" > "$AGENT_STATE_DIR/caveman-active"
}

@test "[x] when settings.json is absent and flag is missing" {
    run bash -c "echo '{}' | '$BADGE'"
    out=$(printf '%s' "$output" | strip_ansi)
    [ "$out" = "[x]" ]
}

@test "[x] when plugin missing from settings.json" {
    write_settings <<<'{"enabledPlugins":{}}'
    run bash -c "echo '{}' | '$BADGE'"
    out=$(printf '%s' "$output" | strip_ansi)
    [ "$out" = "[x]" ]
}

@test "[-] when plugin explicitly disabled" {
    write_settings <<<'{"enabledPlugins":{"caveman@caveman":false}}'
    run bash -c "echo '{}' | '$BADGE'"
    out=$(printf '%s' "$output" | strip_ansi)
    [ "$out" = "[-]" ]
}

@test "[x] when plugin enabled but flag is missing" {
    write_settings <<<'{"enabledPlugins":{"caveman@caveman":true}}'
    run bash -c "echo '{}' | '$BADGE'"
    out=$(printf '%s' "$output" | strip_ansi)
    [ "$out" = "[x]" ]
}

@test "[C] when flag is empty (defaults to full)" {
    write_settings <<<'{"enabledPlugins":{"caveman@caveman":true}}'
    write_flag ""
    run bash -c "echo '{}' | '$BADGE'"
    out=$(printf '%s' "$output" | strip_ansi)
    [ "$out" = "[C]" ]
}

@test "flag modes map to badges when the plugin is enabled" {
    write_settings <<<'{"enabledPlugins":{"caveman@caveman":true}}'
    for c in full:C lite:c ultra:C! commit:Cc compress:Cp off:x; do
        write_flag "${c%%:*}"
        run bash -c "echo '{}' | '$BADGE'"
        out=$(printf '%s' "$output" | strip_ansi)
        [ "$out" = "[${c#*:}]" ] || { echo "case: ${c%%:*}"; return 1; }
    done
}

@test "refuses symlink flag" {
    write_settings <<<'{"enabledPlugins":{"caveman@caveman":true}}'
    write_flag "full"
    mv "$AGENT_STATE_DIR/caveman-active" "$AGENT_STATE_DIR/caveman-real"
    ln -s "$AGENT_STATE_DIR/caveman-real" "$AGENT_STATE_DIR/caveman-active"
    run bash -c "echo '{}' | '$BADGE'"
    out=$(printf '%s' "$output" | strip_ansi)
    [ "$out" = "[x]" ]
}

@test "[x] when no plugin and no vendored hooks" {
    write_settings <<<'{"enabledPlugins":{"other@plugin":true}}'
    write_flag "full"
    run bash -c "echo '{}' | '$BADGE'"
    out=$(printf '%s' "$output" | strip_ansi)
    [ "$out" = "[x]" ]
}

# REGRESSION: vendored caveman hooks with no plugin entry showed [x]
@test "vendored hooks show the flag mode" {
    write_settings <<<'{"hooks":{"SessionStart":[{"hooks":[{"command":"node caveman-activate.js"}]}]}}'
    for c in full:C lite:c; do
        write_flag "${c%%:*}"
        run bash -c "echo '{}' | '$BADGE'"
        out=$(printf '%s' "$output" | strip_ansi)
        [ "$out" = "[${c#*:}]" ] || { echo "case: ${c%%:*}"; return 1; }
    done
}

@test "[x] with vendored hooks but flag missing" {
    write_settings <<<'{"hooks":{"SessionStart":[{"hooks":[{"command":"node caveman-activate.js"}]}]}}'
    run bash -c "echo '{}' | '$BADGE'"
    out=$(printf '%s' "$output" | strip_ansi)
    [ "$out" = "[x]" ]
}
