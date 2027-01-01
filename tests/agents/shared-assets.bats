#!/usr/bin/env bats
# tests for shared agent sources and harness-specific shims

setup() {
    REPO="$BATS_TEST_DIRNAME/../.."
    TARGET="$BATS_TEST_TMPDIR/home"
    SKILLS="$REPO/stow/agents/skills/.config/agents/skills"
    # <package>:<skill dir>, the dir being the same in the package and in $HOME
    SKILL_DIRS=(claude:.claude/skills codex:.codex/skills copilot:.copilot/skills
        hax:.config/hax/skills pi:.pi/agent/skills)
}

skill_names() {
    (cd "$SKILLS" && printf '%s\n' */SKILL.md) | sed 's|/SKILL.md$||'
}

@test "canonical shared agent sources exist" {
    for path in \
        "$REPO/stow/agents/guidance/.config/agents/guidance/workflow.md" \
        "$REPO/stow/agents/styles/.config/agents/styles/lofi.md" \
        "$REPO/stow/agents/skills/.config/agents/skills/caveman/SKILL.md"; do
        [ -f "$path" ]
    done
}

@test "instruction shims point at the canonical shared source" {
    [ "$(readlink "$REPO/stow/agents/claude/.claude/CLAUDE.md")" = "../../guidance/.config/agents/guidance/workflow.md" ]
    [ "$(readlink "$REPO/stow/agents/codex/.codex/AGENTS.md")" = "../../guidance/.config/agents/guidance/workflow.md" ]
    [ "$(readlink "$REPO/stow/agents/copilot/.copilot/copilot-instructions.md")" = "../../guidance/.config/agents/guidance/workflow.md" ]
    [ "$(readlink "$REPO/stow/agents/hax/.config/hax/AGENTS.md")" = "../../../guidance/.config/agents/guidance/workflow.md" ]
    [ "$(readlink "$REPO/stow/agents/opencode/.config/opencode/AGENTS.md")" = "../../../guidance/.config/agents/guidance/workflow.md" ]
}

@test "every harness links every shared skill and nothing else" {
    want=$(skill_names)
    [ -n "$want" ]
    for entry in "${SKILL_DIRS[@]}"; do
        dir="$REPO/stow/agents/${entry%%:*}/${entry#*:}"
        diff <(printf '%s\n' "$want" | sort) <(ls "$dir" | sort) || { echo "skills differ: $entry"; false; }
        for skill in $want; do
            [[ "$(readlink "$dir/$skill")" == ../* ]] || { echo "not a relative link: $entry/$skill"; false; }
            [ "$dir/$skill" -ef "$SKILLS/$skill" ] || { echo "wrong target: $entry/$skill"; false; }
        done
    done
}

@test "stow resolves cross-package agent links" {
    mkdir -p "$TARGET"
    run make -C "$REPO" stow STOW_TARGET="$TARGET"
    [ "$status" -eq 0 ]

    for path in \
        "$TARGET/.claude/CLAUDE.md" \
        "$TARGET/.config/agents/styles/lofi.md" \
        "$TARGET/.claude/skills/caveman/SKILL.md" \
        "$TARGET/.codex/AGENTS.md" \
        "$TARGET/.codex/skills/caveman/SKILL.md" \
        "$TARGET/.copilot/copilot-instructions.md" \
        "$TARGET/.copilot/skills/caveman/SKILL.md" \
        "$TARGET/.copilot/hooks/agent-hooks.json" \
        "$TARGET/.config/hax/AGENTS.md" \
        "$TARGET/.config/hax/config.json" \
        "$TARGET/.config/hax/skills/lofi/SKILL.md" \
        "$TARGET/.config/opencode/AGENTS.md"; do
        [ -r "$path" ]
    done
    for entry in "${SKILL_DIRS[@]}"; do
        for skill in $(skill_names); do
            [ -r "$TARGET/${entry#*:}/$skill/SKILL.md" ] || { echo "not stowed: $entry/$skill"; false; }
        done
    done
}

@test "make stow fails and names the failed package, after trying the rest" {
    mkdir -p "$TARGET/.config/git"
    echo mine >"$TARGET/.config/git/config"
    run make -C "$REPO" stow STOW_TARGET="$TARGET"
    [ "$status" -ne 0 ]
    [[ "$output" == *"failed to stow: common/git"* ]]
    [ "$(cat "$TARGET/.config/git/config")" = mine ]
    [ -r "$TARGET/.claude/CLAUDE.md" ]
}

@test "adapters use shared sources and state" {
    # the instruction shims already load workflow.md, so nothing injects it again.
    run rg -F 'workflow.md' \
        "$REPO/stow/agents/codex/.codex/hooks.json" \
        "$REPO/stow/agents/hax/.config/hax/config.json"
    [ "$status" -eq 1 ]

    run rg -F 'agents/styles/lofi' \
        "$REPO/stow/agents/claude/.claude/settings.json" \
        "$REPO/stow/agents/codex/.codex/hooks.json" \
        "$REPO/stow/agents/copilot/.copilot/hooks/context.js"
    [ "$status" -eq 0 ]

    run rg -F 'AGENT_STATE_DIR' \
        "$REPO/stow/agents/skills/.config/agents/skills/lofi/SKILL.md" \
        "$REPO/stow/agents/claude/.claude/settings.json" \
        "$REPO/stow/agents/claude/.claude/statusline.d" \
        "$REPO/stow/agents/codex/.codex/hooks.json" \
        "$REPO/stow/agents/copilot/.copilot/hooks"
    [ "$status" -eq 0 ]

    # claude and codex hand off to the shared adapter; it, copilot and
    # opencode reach the shared evaluator.
    for adapter in "$REPO/stow/agents/claude/.claude/hooks/safety-adapter.sh" \
        "$REPO/stow/agents/codex/.codex/hooks/safety-adapter.sh"; do
        run rg -F 'hooks/.config/agents/hooks/adapter.sh' "$adapter"
        [ "$status" -eq 0 ] || { echo "no shared adapter: $adapter"; false; }
    done
    run rg -F 'evaluate.sh' "$REPO/stow/agents/hooks/.config/agents/hooks/adapter.sh"
    [ "$status" -eq 0 ]
    run rg -F "'hooks', '.config', 'agents', 'hooks', 'evaluate.sh'" "$REPO/stow/agents/copilot/.copilot/hooks/pre-tool-use.js"
    [ "$status" -eq 0 ]
    run rg -F '"agents", "hooks", "evaluate.sh"' "$REPO/stow/agents/opencode/.config/opencode/plugin/safety.ts"
    [ "$status" -eq 0 ]

    run rg -F '.claude' "$REPO/stow/agents/copilot/.copilot/hooks"
    [ "$status" -eq 1 ]
}

@test "copilot configuration uses native user-level contracts" {
    hooks="$REPO/stow/agents/copilot/.copilot/hooks/agent-hooks.json"
    settings="$REPO/stow/agents/copilot/.copilot/settings.json"

    run jq -e '
        .version == 1 and
        (.hooks.sessionStart | length == 1) and
        (.hooks | has("userPromptSubmitted") | not) and
        (.hooks.preToolUse | length == 1) and
        ([.hooks[][] | has("hooks")] | any | not)
    ' "$hooks"
    [ "$status" -eq 0 ]

    run jq -e '.includeCoAuthoredBy == false' "$settings"
    [ "$status" -eq 0 ]
}

@test "claude settings turn attribution off" {
    run jq -e '.attribution.commit == "" and .attribution.pr == ""' \
        "$REPO/stow/agents/claude/.claude/settings.json"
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
