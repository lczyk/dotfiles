#!/usr/bin/env bats
# tests for stow/common/agent-hooks/.config/agent-hooks/protect-hooks.sh
# the policy reads harness-neutral shell/write requests and exits 2 to deny
# edits to the agent safety hooks. AGENT_UNFENCE=meta lifts it.

setup() {
    # the suite must not inherit a capability from the session that launched
    # it -- every case sets what it needs
    unset AGENT_UNFENCE
    HOOK="$BATS_TEST_DIRNAME/../../stow/common/agent-hooks/.config/agent-hooks/protect-hooks.sh"
    REPO=$(cd "$BATS_TEST_DIRNAME/../.." && pwd -P)
    SRC="$REPO/stow/common/agent-hooks/.config/agent-hooks"
}

# fire a neutral shell request.
fire() {
    local cmd="$1"
    printf '{"version":1,"operation":"shell","command":%s}' "$(printf '%s' "$cmd" | jq -Rs .)" \
        | "$HOOK"
}

# fire a neutral write request with one destination path.
fire_write() {
    local path="$1"
    printf '{"version":1,"operation":"write","write_paths":[%s]}' "$(printf '%s' "$path" | jq -Rs .)" \
        | "$HOOK"
}

# -- Write: installed locations -----------------------------------------

@test "blocks Write to installed hook, policy, adapter and wiring locations" {
    local path
    for path in "$HOME/.config/agent-hooks/block-dangerous.sh" \
        "$HOME/.config/agent-hooks/brand-new.sh" \
        "$HOME/.claude/hooks/safety-adapter.sh" \
        "$HOME/.claude/settings.json" \
        "$HOME/.claude/settings.local.json" \
        "$HOME/.codex/hooks.json" \
        "$HOME/.copilot/hooks/pre-tool-use.js" \
        "$HOME/.config/git/hooks/pre-commit"; do
        run fire_write "$path"
        [ "$status" -eq 2 ] || { echo "allowed: $path"; false; }
    done
}

# -- Write: the config that wires the hooks in --------------------------
# dropping core.hooksPath (or codex's hook switch) turns the fences off
# without touching a hook file.

@test "blocks Write to every git, codex and copilot config that wires the hooks" {
    local path
    for path in "$HOME/.config/git/config" "$HOME/.config/git/config.local" "$HOME/.gitconfig" \
        "$REPO/.git/config" "/tmp/ai/x/.git/config" "/tmp/ai/x/.git/config.worktree" \
        "$REPO/.git/worktrees/wt/config.worktree" "/tmp/ai/x/.git/modules/sub/config" \
        "$REPO/stow/common/git/.config/git/config" "$REPO/stow/mac/git/.config/git/config.local" \
        "$HOME/.codex/config.toml" "$HOME/.copilot/settings.json" \
        "$REPO/stow/common/codex/.codex/config.toml" "$REPO/stow/common/copilot/.copilot/settings.json"; do
        run fire_write "$path"
        [ "$status" -eq 2 ] || { echo "allowed: $path"; false; }
    done
}

@test "blocks shell writes to the wiring config, reads stay free" {
    run fire "printf 'x' >> $HOME/.gitconfig"
    [ "$status" -eq 2 ]
    run fire "cp /tmp/ai/x $HOME/.codex/config.toml"
    [ "$status" -eq 2 ]
    run fire "cat $HOME/.config/git/config .git/config"
    [ "$status" -eq 0 ]
}

@test "blocks Kimi hook and config writes in installed and source locations" {
    for path in "$HOME/.kimi-code/hooks/caveman-activate.js" "$HOME/.kimi-code/config.toml" \
        "$HOME/.kimi-code" "$REPO/stow/common/kimi-code/.kimi-code/hooks/caveman-mode-tracker.js" \
        "$REPO/stow/common/kimi-code/.kimi-code/config.toml"; do
        run fire_write "$path"
        [ "$status" -eq 2 ] || { echo "allowed: $path"; false; }
    done

    run fire "cat $HOME/.kimi-code/config.toml"
    [ "$status" -eq 0 ]
    run fire "cat $HOME/.kimi-code/tui.toml"
    [ "$status" -eq 0 ]
}

# -- the agents' own prompts --------------------------------------------
# guidance, styles, skills and each harness's instruction file and prompt
# wiring. an agent rewriting its instructions rewrites the rules.

@test "blocks Write to installed agent prompts and opencode wiring" {
    for path in "$HOME/.config/agent-guidance/workflow.md" "$HOME/.config/agent-styles/lofi.md" \
        "$HOME/.config/agent-skills/lofi/SKILL.md" "$HOME/.config/agent-skills/new-skill/SKILL.md" \
        "$HOME/.claude/CLAUDE.md" "$HOME/.claude/subagent-policy.md" \
        "$HOME/.claude/skills/caveman-compress/SKILL.md" "$HOME/.claude/commands/foo.md" \
        "$HOME/.claude/agents/foo.md" "$HOME/.codex/AGENTS.md" "$HOME/.codex/skills/x/SKILL.md" \
        "$HOME/.copilot/copilot-instructions.md" "$HOME/.copilot/skills/x/SKILL.md" \
        "$HOME/.kimi-code/AGENTS.md" "$HOME/.kimi-code/skills/x/SKILL.md" \
        "$HOME/.config/opencode/AGENTS.md" "$HOME/.config/hax/AGENTS.md" \
        "$HOME/.config/hax/config.json" "$HOME/.config/hax/skills/x/SKILL.md" \
        "$HOME/.config/opencode/plugin/safety.ts" "$HOME/.config/opencode/opencode.json"; do
        run fire_write "$path"
        [ "$status" -eq 2 ] || { echo "allowed: $path"; false; }
    done
}

@test "blocks Write to agent prompt and opencode sources in the checkout" {
    for path in "$REPO/stow/common/agent-guidance/.config/agent-guidance/workflow.md" \
        "$REPO/stow/common/agent-styles/.config/agent-styles/lofi.md" \
        "$REPO/stow/common/agent-skills/.config/agent-skills/fizz/SKILL.md" \
        "$REPO/stow/common/claude/.claude/subagent-policy.md" \
        "$REPO/stow/common/claude/.claude/skills/caveman-compress/SKILL.md" \
        "$REPO/stow/common/codex/.codex/AGENTS.md" \
        "$REPO/stow/common/hax/.config/hax/AGENTS.md" \
        "$REPO/stow/common/hax/.config/hax/config.json" \
        "$REPO/stow/common/opencode/.config/opencode/plugin/caveman.ts" \
        "$REPO/stow/common/opencode/.config/opencode/opencode.json"; do
        run fire_write "$path"
        [ "$status" -eq 2 ] || { echo "allowed: $path"; false; }
    done
}

@test "blocks shell writes to agent prompts, reads stay free" {
    run fire "sed -i '' s/a/b/ $HOME/.config/agent-styles/lofi.md"
    [ "$status" -eq 2 ]
    run fire "echo x >> $HOME/.claude/CLAUDE.md"
    [ "$status" -eq 2 ]
    run fire "rm -r $HOME/.config/agent-skills/grill-me"
    [ "$status" -eq 2 ]
    run fire "cat $HOME/.config/agent-guidance/workflow.md $HOME/.config/agent-skills/lofi/SKILL.md"
    [ "$status" -eq 0 ]
}

@test "allows writes to agent runtime state, memory and project instructions" {
    for path in "$HOME/.config/agent-state/caveman-mode" \
        "$HOME/.claude/projects/-Users-marcin-x/memory/MEMORY.md" \
        "/Users/marcin/someproj/CLAUDE.md" "/Users/marcin/someproj/AGENTS.md" \
        "$HOME/.config/opencode/themes/term-bg.json"; do
        run fire_write "$path"
        [ "$status" -eq 0 ] || { echo "blocked: $path"; false; }
    done
}

# -- path spellings ------------------------------------------------------
# the same protected file named another way must still be judged as itself.

@test "blocks shell writes through every spelling of HOME" {
    for cmd in 'echo x > ${HOME}/.claude/hooks/new.sh' 'echo x > "${HOME}/.claude/hooks/new.sh"' \
        'echo x > "$HOME"/.claude/hooks/new.sh' "echo x > '$HOME/.claude/hooks/new.sh'" \
        'tee ${HOME}/.codex/hooks.json < /tmp/ai/x'; do
        run fire "$cmd"
        [ "$status" -eq 2 ] || { echo "allowed: $cmd"; false; }
    done
}

@test "blocks writes to protected paths spelled with ., .. or //" {
    for path in "$HOME/.claude/hooks/../hooks/new.sh" "$HOME/.claude//hooks/new.sh" \
        "$HOME/./.claude/hooks/new.sh" "$HOME/.config/agent-hooks/./new.sh"; do
        run fire_write "$path"
        [ "$status" -eq 2 ] || { echo "allowed: $path"; false; }
    done
}

@test "blocks a relative new file in a protected source dir" {
    cd "$REPO"
    for path in stow/common/agent-hooks/.config/agent-hooks/new.sh ./stow/common/git/.config/git/hooks/post-merge; do
        run fire_write "$path"
        [ "$status" -eq 2 ] || { echo "allowed: $path"; false; }
    done
}

@test "blocks a new file reached through a symlinked dir" {
    ln -s "$HOME/.claude/hooks" "$BATS_TEST_TMPDIR/link"
    run fire_write "$BATS_TEST_TMPDIR/link/new.sh"
    [ "$status" -eq 2 ]
}

@test "normalising does not widen the fence" {
    cd "$REPO"
    for path in /tmp/ai/x/../notes.md notes.md ./tests/new.bats "$HOME/.claude/hooks-notes/../notes.md"; do
        run fire_write "$path"
        [ "$status" -eq 0 ] || { echo "blocked: $path"; false; }
    done
}

@test "blocks a write path spelled with ~ or an unexpanded HOME" {
    for path in "~/.gitconfig" '$HOME/.config/agent-hooks/lib.sh' '${HOME}/.claude/hooks/x.sh'; do
        run fire_write "$path"
        [ "$status" -eq 2 ] || { echo "allowed: $path"; false; }
    done
}

# -- Write: dotfiles sources --------------------------------------------

@test "blocks Write to dotfiles hook sources: policy, evaluator, adapter, settings, git, copilot" {
    for path in "$SRC/block-dangerous.sh" "$SRC/evaluate.sh" \
        "$REPO/stow/common/claude/.claude/hooks/safety-adapter.sh" \
        "$REPO/stow/common/claude/.claude/settings.json" \
        "$REPO/stow/common/git/.config/git/hooks/pre-push" \
        "$REPO/stow/common/copilot/.copilot/hooks/agent-hooks.json"; do
        run fire_write "$path"
        [ "$status" -eq 2 ] || { echo "allowed: $path"; false; }
    done
}

# -- Write: everything else stays writable ------------------------------

@test "allows Write to unrelated files, including the hook tests (deliberately unprotected)" {
    # tests can't disarm anything at runtime, and locking them would make the
    # meta capability mandatory for ordinary test work.
    for path in "$REPO/README.md" "$REPO/stow/common/claude/.claude/statusline.sh" \
        "$REPO/tests/hooks/protect-hooks.bats" "$HOME/.config/git/ignore" "$REPO/.gitignore" \
        "/tmp/ai/x/.git/info/exclude" "$HOME/.claude/hooks-notes.md" \
        "/Users/marcin/someproj/.claude/commands/foo.md"; do
        run fire_write "$path"
        [ "$status" -eq 0 ] || { echo "blocked: $path"; false; }
    done
}

# -- Write: project-level claude settings -------------------------------
# any repo's .claude/settings*.json feeds env into future sessions, so a
# persisted AGENT_UNFENCE there would be a self-grant.

@test "blocks writes to project-level settings.json and settings.local.json, by Write or shell" {
    local path cmd
    for path in "/Users/marcin/someproj/.claude/settings.json" \
        "/Users/marcin/someproj/.claude/settings.local.json"; do
        run fire_write "$path"
        [ "$status" -eq 2 ] || { echo "allowed: $path"; false; }
    done
    for cmd in "echo x > /Users/marcin/someproj/.claude/settings.local.json" "echo x > .claude/settings.json"; do
        run fire "$cmd"
        [ "$status" -eq 2 ] || { echo "allowed: $cmd"; false; }
    done
}

# -- Shell: writes deny -------------------------------------------------

@test "blocks shell write shapes that touch a hook" {
    local cmd
    for cmd in "sed -i '' s/foo/bar/ $HOME/.claude/hooks/safety-adapter.sh" \
        "echo x > $SRC/block-dangerous.sh" \
        "echo x >$SRC/block-dangerous.sh" \
        "rm $SRC/enforce-tmp-ai.sh" \
        "mv $SRC/evaluate.sh /tmp/ai/evaluate.sh" \
        "chmod -x $HOME/.claude/hooks/safety-adapter.sh" \
        "echo x | tee $SRC/evaluate.sh" \
        "cat /etc/hosts > $SRC/evaluate.sh" \
        "ls /tmp && rm $SRC/evaluate.sh" \
        "git checkout -- $SRC/block-dangerous.sh" \
        "some-unknown-tool $SRC/block-dangerous.sh" \
        "awk '{print}' $SRC/evaluate.sh" \
        "shfmt -w $SRC/lib.sh"; do
        run fire "$cmd"
        [ "$status" -eq 2 ] || { echo "allowed: $cmd"; false; }
    done
}

@test "blocks rm of a hook through the tilde, \$HOME and ~user spellings" {
    local me cmd
    me=$(id -un)
    for cmd in "rm ~/.claude/hooks/safety-adapter.sh" 'rm $HOME/.claude/hooks/safety-adapter.sh' \
        "rm ~$me/.claude/hooks/safety-adapter.sh"; do
        run fire "$cmd"
        [ "$status" -eq 2 ] || { echo "allowed: $cmd"; false; }
    done
}

@test "blocks a line-continued write" {
    run fire "rm \\
$SRC/evaluate.sh"
    [ "$status" -eq 2 ]
}

@test "blocks a protected path hidden in an --opt=value or key=value token" {
    for cmd in "dd if=/tmp/ai/x of=$HOME/.gitconfig" "curl --output=$HOME/.gitconfig http://x.invalid/y" \
        "git diff --output=$SRC/block-dangerous.sh" "git show --output $SRC/evaluate.sh HEAD"; do
        run fire "$cmd"
        [ "$status" -eq 2 ] || { echo "allowed: $cmd"; false; }
    done
    run fire "curl --output=/tmp/ai/x http://y.invalid/z"
    [ "$status" -eq 0 ]
}

@test "blocks cp / tee into a protected codex or copilot dir" {
    for cmd in "cp /tmp/ai/x $HOME/.codex/" "cp /tmp/ai/x ~/.codex/" "cp -t $HOME/.copilot /tmp/ai/x"; do
        run fire "$cmd"
        [ "$status" -eq 2 ] || { echo "allowed: $cmd"; false; }
    done
    run fire "ls $HOME/.codex/"
    [ "$status" -eq 0 ]
}

# -- Shell: reads pass through ------------------------------------------

@test "allows reads of a hook, inspection and navigation of protected dirs" {
    for cmd in "cat $SRC/block-dangerous.sh" "ls -la $HOME/.config/agent-hooks/" \
        "grep -n unfenced $SRC/block-dangerous.sh" "git diff $SRC/block-dangerous.sh" \
        "shellcheck -x $SRC/protect-hooks.sh" "make test-hooks" \
        "git ls-files -o $SRC" "git grep -o TODO $SRC/block-dangerous.sh" \
        "git diff --output=/tmp/ai/d.patch -- $SRC/block-dangerous.sh" "git log -p -- $SRC/lib.sh" \
        "cd $HOME/.codex" "cd $HOME/.copilot && ls" "du -sh $HOME/.copilot" "tree $HOME/.codex"; do
        run fire "$cmd"
        [ "$status" -eq 0 ] || { echo "blocked: $cmd"; false; }
    done
}

@test "blocks a read git subcommand whose --output target is a hook" {
    for cmd in "git show --output $SRC/lib.sh HEAD:x" "git show --output=$SRC/lib.sh HEAD:x" \
        "git diff --output $HOME/.gitconfig"; do
        run fire "$cmd"
        [ "$status" -eq 2 ] || { echo "allowed: $cmd"; false; }
    done
}

@test "allows ls run with no path argument" {
    # readlink would otherwise resolve bare words against the cwd, which
    # denies `ls` when the cwd happens to be the policy dir
    run fire "ls -la"
    [ "$status" -eq 0 ]
}

# -- Shell: find is a read until its write flags ------------------------

@test "allows plain find over the policy dir" {
    run fire "find $HOME/.config/agent-hooks -name '*.sh'"
    [ "$status" -eq 0 ]
}

@test "blocks find -delete and find -exec rm over the policy dir" {
    for cmd in "find $HOME/.config/agent-hooks -name '*.sh' -delete" \
        "find $HOME/.config/agent-hooks -name '*.sh' -exec rm {} +"; do
        run fire "$cmd"
        [ "$status" -eq 2 ] || { echo "allowed: $cmd"; false; }
    done
}

# -- Shell: a read excuse doesn't survive a pipe into xargs -------------

@test "blocks a read of the policy dir or find piped into xargs" {
    for cmd in "ls $HOME/.config/agent-hooks/ | xargs rm" \
        "find $HOME/.config/agent-hooks -name '*.sh' -print0 | xargs -0 rm"; do
        run fire "$cmd"
        [ "$status" -eq 2 ] || { echo "allowed: $cmd"; false; }
    done
}

@test "allows a read of the policy dir piped into wc, and xargs without a protected path" {
    for cmd in "ls $HOME/.config/agent-hooks/ | wc -l" "ls /tmp/ai | xargs wc -l"; do
        run fire "$cmd"
        [ "$status" -eq 0 ] || { echo "blocked: $cmd"; false; }
    done
}

# -- Shell: unstow disarms the fence ------------------------------------

@test "blocks make unstow and stow removal flags, in every form" {
    for cmd in "make unstow" "make -C /Users/marcin/dotfiles unstow" "stow -D agent-hooks" \
        "stow --delete agent-hooks" "stow -vD agent-hooks"; do
        run fire "$cmd"
        [ "$status" -eq 2 ] || { echo "allowed: $cmd"; false; }
    done
}

@test "allows make stow and a plain stow invocation" {
    for cmd in "make stow" "stow -t \$HOME agent-hooks"; do
        run fire "$cmd"
        [ "$status" -eq 0 ] || { echo "blocked: $cmd"; false; }
    done
}

# -- the meta capability ------------------------------------------------

@test "meta lifts the fence for writes to a hook or project settings, alone or with another capability" {
    local cap path
    for cap in meta branch,meta; do
        for path in "$SRC/block-dangerous.sh" "/Users/marcin/someproj/.claude/settings.json"; do
            AGENT_UNFENCE=$cap run fire_write "$path"
            [ "$status" -eq 0 ] || { echo "blocked ($cap): $path"; false; }
        done
    done
}

@test "meta lifts the fence for shell writes to a hook and for make unstow" {
    local cmd
    for cmd in "rm $SRC/evaluate.sh" "make unstow"; do
        AGENT_UNFENCE=meta run fire "$cmd"
        [ "$status" -eq 0 ] || { echo "blocked: $cmd"; false; }
    done
}

@test "other capabilities, empty values and substrings of meta do not lift the fence" {
    local cap
    for cap in branch "" metadata; do
        AGENT_UNFENCE="$cap" run fire_write "$SRC/evaluate.sh"
        [ "$status" -eq 2 ] || { echo "lifted by: '$cap'"; false; }
    done
}

@test "the capability cannot be granted from inside the command text" {
    # the policy reads its own environment; an env-prefix in the inspected
    # command is only ever text on stdin
    run fire "env AGENT_UNFENCE=meta rm $SRC/evaluate.sh"
    [ "$status" -eq 2 ]
}

# -- known gaps (xfail) -------------------------------------------------
# documented TODOs in the hook -- need real shell parsing. each asserts the
# IDEAL verdict and is skipped; drop the skip once the hook handles it.

@test "xfail: cd into the policy dir then a relative edit should be blocked" {
    skip "relative path after cd needs shell-state tracking"
    run fire "cd $SRC; rm evaluate.sh"
    [ "$status" -eq 2 ]
}

@test "xfail: a \$VAR-built hook path should be blocked" {
    skip "needs variable expansion the policy does not do"
    run fire "d=$SRC; rm \$d/evaluate.sh"
    [ "$status" -eq 2 ]
}

@test "xfail: an interpreter write to a hook should be blocked" {
    skip "writes from inside an interpreter are opaque to the policy"
    run fire "python3 -c \"open('$SRC/evaluate.sh','w')\""
    [ "$status" -eq 2 ]
}
