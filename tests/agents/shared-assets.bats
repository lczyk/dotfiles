#!/usr/bin/env bats
# tests for shared agent sources and harness-specific shims

setup() {
    REPO="$BATS_TEST_DIRNAME/../.."
    TARGET="$BATS_TEST_TMPDIR/home"
}

@test "canonical shared agent sources exist" {
    for path in \
        "$REPO/stow/common/agent-guidance/.config/agent-guidance/workflow.md" \
        "$REPO/stow/common/agent-styles/.config/agent-styles/lofi.md" \
        "$REPO/stow/common/agent-skills/.config/agent-skills/caveman/SKILL.md"; do
        [ -f "$path" ]
    done
}

@test "instruction and skill shims point at canonical shared sources" {
    [ "$(readlink "$REPO/stow/common/claude/.claude/CLAUDE.md")" = "../../agent-guidance/.config/agent-guidance/workflow.md" ]
    [ "$(readlink "$REPO/stow/common/copilot/.copilot/copilot-instructions.md")" = "../../agent-guidance/.config/agent-guidance/workflow.md" ]
    [ "$(readlink "$REPO/stow/common/opencode/.config/opencode/AGENTS.md")" = "../../../agent-guidance/.config/agent-guidance/workflow.md" ]
    [ "$(readlink "$REPO/stow/common/kimi-code/.kimi-code/AGENTS.md")" = "../../agent-guidance/.config/agent-guidance/workflow.md" ]

    for harness in claude codex copilot; do
        for skill in caveman caveman-commit grill-me lofi to-issue fizz fizz-check fizz-debug fizz-mbt fizz-spec anneal-review tighten-tests; do
            [ "$(readlink "$REPO/stow/common/$harness/.${harness}/skills/$skill")" = "../../../agent-skills/.config/agent-skills/$skill" ]
        done
    done
    [ "$(readlink "$REPO/stow/common/claude/.claude/skills/to-pr")" = "../../../agent-skills/.config/agent-skills/to-pr" ]

    for skill in caveman caveman-commit grill-me lofi to-issue to-pr fizz fizz-check fizz-debug fizz-mbt fizz-spec anneal-review tighten-tests; do
        [ "$(readlink "$REPO/stow/common/kimi-code/.kimi-code/skills/$skill")" = "../../../agent-skills/.config/agent-skills/$skill" ]
    done

    for skill in caveman caveman-commit grill-me lofi to-issue to-pr fizz fizz-check fizz-debug fizz-mbt fizz-spec anneal-review tighten-tests; do
        [ "$(readlink "$REPO/stow/common/hax/.config/hax/skills/$skill")" = "../../../../agent-skills/.config/agent-skills/$skill" ]
    done

    for skill in caveman caveman-commit grill-me lofi to-issue to-pr fizz fizz-check fizz-debug fizz-mbt fizz-spec anneal-review tighten-tests; do
        [ "$(readlink "$REPO/stow/common/pi/.pi/agent/skills/$skill")" = "../../../../agent-skills/.config/agent-skills/$skill" ]
    done
}

@test "stow resolves cross-package agent links" {
    mkdir -p "$TARGET"
    run make -C "$REPO" stow STOW_TARGET="$TARGET"
    [ "$status" -eq 0 ]

    for path in \
        "$TARGET/.claude/CLAUDE.md" \
        "$TARGET/.config/agent-styles/lofi.md" \
        "$TARGET/.claude/skills/caveman/SKILL.md" \
        "$TARGET/.codex/skills/caveman/SKILL.md" \
        "$TARGET/.copilot/copilot-instructions.md" \
        "$TARGET/.copilot/skills/caveman/SKILL.md" \
        "$TARGET/.copilot/hooks/agent-hooks.json" \
        "$TARGET/.config/hax/AGENTS.md" \
        "$TARGET/.config/hax/config.json" \
        "$TARGET/.config/hax/skills/lofi/SKILL.md" \
        "$TARGET/.config/opencode/AGENTS.md" \
        "$TARGET/.kimi-code/AGENTS.md" \
        "$TARGET/.kimi-code/config.toml" \
        "$TARGET/.kimi-code/tui.toml" \
        "$TARGET/.kimi-code/hooks/caveman-activate.js" \
        "$TARGET/.kimi-code/hooks/caveman-config.js" \
        "$TARGET/.kimi-code/hooks/caveman-mode-tracker.js" \
        "$TARGET/.kimi-code/hooks/flag-io.js" \
        "$TARGET/.kimi-code/hooks/safety-adapter.sh" \
        "$TARGET/.kimi-code/statusline.sh" \
        "$TARGET/.kimi-code/statusline-colour.sh" \
        "$TARGET/.kimi-code/statusline.d/14-unfence.sh" \
        "$TARGET/.kimi-code/statusline.d/20-model.sh" \
        "$TARGET/.kimi-code/statusline.d/25-git-branch.sh" \
        "$TARGET/.kimi-code/statusline.d/30-context.sh"; do
        [ -r "$path" ]
    done
    for skill in caveman caveman-commit grill-me lofi to-issue to-pr fizz fizz-check fizz-debug fizz-mbt fizz-spec anneal-review tighten-tests; do
        [ -r "$TARGET/.kimi-code/skills/$skill/SKILL.md" ]
        [ -r "$TARGET/.pi/agent/skills/$skill/SKILL.md" ]
    done
}

@test "adapters use shared sources and state" {
    run rg -F '$HOME/.config/agent-guidance/workflow.md' "$REPO/stow/common/codex/.codex/hooks.json"
    [ "$status" -eq 0 ]

    run rg -F 'agent-styles/lofi' \
        "$REPO/stow/common/claude/.claude/settings.json" \
        "$REPO/stow/common/codex/.codex/hooks.json" \
        "$REPO/stow/common/copilot/.copilot/hooks/context.js"
    [ "$status" -eq 0 ]

    run rg -F 'AGENT_STATE_DIR' \
        "$REPO/stow/common/agent-skills/.config/agent-skills/lofi/SKILL.md" \
        "$REPO/stow/common/claude/.claude/settings.json" \
        "$REPO/stow/common/claude/.claude/hooks" \
        "$REPO/stow/common/claude/.claude/statusline.d" \
        "$REPO/stow/common/codex/.codex/hooks.json" \
        "$REPO/stow/common/copilot/.copilot/hooks" \
        "$REPO/stow/common/kimi-code/.kimi-code/config.toml" \
        "$REPO/stow/common/opencode/.config/opencode/plugin/caveman.ts"
    [ "$status" -eq 0 ]

    # claude, codex and kimi hand off to the shared adapter; it, copilot and
    # opencode reach the shared evaluator.
    for adapter in "$REPO/stow/common/claude/.claude/hooks/safety-adapter.sh" \
        "$REPO/stow/common/codex/.codex/hooks/safety-adapter.sh" \
        "$REPO/stow/common/kimi-code/.kimi-code/hooks/safety-adapter.sh"; do
        run rg -F 'agent-hooks/.config/agent-hooks/adapter.sh' "$adapter"
        [ "$status" -eq 0 ] || { echo "no shared adapter: $adapter"; false; }
    done
    run rg -F 'evaluate.sh' "$REPO/stow/common/agent-hooks/.config/agent-hooks/adapter.sh"
    [ "$status" -eq 0 ]
    run rg -F "'agent-hooks', '.config', 'agent-hooks', 'evaluate.sh'" "$REPO/stow/common/copilot/.copilot/hooks/pre-tool-use.js"
    [ "$status" -eq 0 ]
    run rg -F '"agent-hooks", "evaluate.sh"' "$REPO/stow/common/opencode/.config/opencode/plugin/safety.ts"
    [ "$status" -eq 0 ]

    run rg -F '.claude' \
        "$REPO/stow/common/copilot/.copilot/hooks" \
        "$REPO/stow/common/opencode/.config/opencode/plugin/caveman.ts"
    [ "$status" -eq 1 ]
}

@test "copilot configuration uses native user-level contracts" {
    hooks="$REPO/stow/common/copilot/.copilot/hooks/agent-hooks.json"
    settings="$REPO/stow/common/copilot/.copilot/settings.json"

    run jq -e '
        .version == 1 and
        (.hooks.sessionStart | length == 1) and
        (.hooks.userPromptSubmitted | length == 1) and
        (.hooks.preToolUse | length == 1) and
        ([.hooks[][] | has("hooks")] | any | not)
    ' "$hooks"
    [ "$status" -eq 0 ]

    run jq -e '.includeCoAuthoredBy == false' "$settings"
    [ "$status" -eq 0 ]
}

@test "copilot discovers stowed shared skills" {
    command -v copilot >/dev/null 2>&1 || skip "copilot is not installed"
    copilot_target="$BATS_TEST_TMPDIR/copilot-home"
    mkdir -p "$copilot_target"

    run make -C "$REPO" stow STOW_TARGET="$copilot_target"
    [ "$status" -eq 0 ]

    run env COPILOT_HOME="$copilot_target/.copilot" copilot skill list
    [ "$status" -eq 0 ]
    for skill in caveman caveman-commit grill-me lofi; do
        [[ "$output" == *"$skill"* ]] || { echo "no skill: $skill"; return 1; }
    done
}

@test "claude mode adapter resolves the shared config and state paths" {
    config_home="$BATS_TEST_TMPDIR/config"
    state_dir="$BATS_TEST_TMPDIR/state"
    mkdir -p "$config_home/agent-modes"
    printf '{"defaultMode":"lite"}\n' > "$config_home/agent-modes/caveman.json"

    run env XDG_CONFIG_HOME="$config_home" AGENT_STATE_DIR="$state_dir" node -e '
        const caveman = require(process.argv[1]);
        console.log(caveman.getDefaultMode());
        console.log(caveman.getStatePath());
    ' \
        "$REPO/stow/common/claude/.claude/hooks/caveman-config.js"
    [ "$status" -eq 0 ]
    [ "$output" = $'lite\n'"$state_dir"'/caveman-active' ]
}
