#!/usr/bin/env bats
# contract tests for the OpenCode safety plugin.

setup() {
    # a capability from the launching session would mask protect-hooks
    unset AGENT_UNFENCE
    REPO="$BATS_TEST_DIRNAME/../.."
    PLUGIN="${OPENCODE_PLUGIN:-$REPO/stow/agents/opencode/.config/opencode/plugin/safety.ts}"
    EVALUATOR="$REPO/stow/agents/hooks/.config/agents/hooks/evaluate.sh"
    # opencode runs plugins under bun. node strips the types too.
    RUNTIME=$(command -v bun || command -v node)
    DRIVER="$BATS_TEST_TMPDIR/driver.mjs"
    cat >"$DRIVER" <<'JS'
const [plugin, tool, args] = process.argv.slice(2);
const hooks = await (await import(plugin)).default({});
try {
  await hooks["tool.execute.before"]({ tool }, { args: JSON.parse(args) });
} catch (error) {
  console.log(error.message);
  process.exit(2);
}
JS
}

fire_tool() {
    env AGENT_HOOK_EVALUATOR="$EVALUATOR" "$RUNTIME" "$DRIVER" "$PLUGIN" "$1" "$2"
}

fire_patch() {
    fire_tool apply_patch "$(jq -cn --arg patch "$1" '{patch: $patch}')"
}

@test "OpenCode plugin allows safe shell and denies fenced shell" {
    run fire_tool bash '{"command":"git status"}'
    [ "$status" -eq 0 ]
    run fire_tool bash '{"command":"git push origin main"}'
    [ "$status" -eq 2 ]
    [[ "$output" == BLOCKED:* ]]
}

@test "OpenCode plugin judges direct write paths" {
    run fire_tool write '{"filePath":"/tmp/note.md"}'
    [ "$status" -eq 2 ]
    run fire_tool write '{"filePath":"/tmp/ai/note.md"}'
    [ "$status" -eq 0 ]
}

@test "OpenCode plugin refuses to delete a protected hook" {
    run fire_patch "*** Begin Patch"$'\n'"*** Delete File: $HOME/.config/agents/hooks/lib.sh"$'\n'"*** End Patch"
    [ "$status" -eq 2 ]
    [[ "$output" == *"not agent-editable"* ]]

    run fire_patch $'--- a/.claude/settings.json\n+++ /dev/null\n@@ -1 +0,0 @@\n-{}'
    [ "$status" -eq 2 ]
}

@test "OpenCode plugin checks the deletes in a mixed patch" {
    run fire_patch "*** Begin Patch"$'\n'"*** Add File: /tmp/ai/note.md"$'\n'"+x"$'\n'"*** Delete File: $HOME/.config/agents/hooks/lib.sh"$'\n'"*** End Patch"
    [ "$status" -eq 2 ]
}

@test "OpenCode plugin catches a protected rename beside a benign hunk" {
    run fire_patch $'--- a/keep.md\n+++ b/keep.md\n@@ -1 +1 @@\n-a\n+b\ndiff --git a/.claude/settings.json b/x\nrename from .claude/settings.json\nrename to x'
    [ "$status" -eq 2 ]
}

@test "OpenCode plugin allows ordinary deletes" {
    run fire_patch $'*** Begin Patch\n*** Delete File: /tmp/ai/stray.md\n*** End Patch'
    [ "$status" -eq 0 ]
}

@test "OpenCode plugin fails closed on a patch with no paths" {
    run fire_patch $'*** Begin Patch\n*** End Patch'
    [ "$status" -eq 2 ]
}
