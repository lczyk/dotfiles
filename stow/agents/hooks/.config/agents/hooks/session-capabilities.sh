#!/usr/bin/env bash
# session-start context: the AGENT_UNFENCE capabilities this session carries,
# so an agent reads the fact instead of having to remember to check it.
# the tokens come from the fences' own lib, so the line lists exactly what a
# fence would honour, and free env text never reaches the context.

# shellcheck source-path=SCRIPTDIR source=lib.sh
if ! . "$(dirname "$(readlink -f "$0")")/lib.sh" 2>/dev/null; then
    echo "AGENT_UNFENCE: unknown (agents/hooks lib.sh is missing) -- run printenv AGENT_UNFENCE before saying what this session can or can't do."
    exit 0
fi

# what each capability allows. printed for the granted ones only.
function _capabilities() {
    cat <<'EOF'
- `branch` -- create / switch branches, `git checkout -b`, `git worktree add` (no delete, force, move, sweeping checkout or worktree remove).
- `history` -- `git rebase`, `git reset --soft`, wider `git cherry-pick` (`reset --hard` / `--mixed` / bare and force-push stay blocked).
- `remote` -- `ssh`, `scp`, `autossh`, `kubectl exec`, `gcloud compute ssh` (not `git push`).
- `push` -- fast-forward `git push` to a named remote (no force, delete, bulk, tags, `--no-verify`, url / path or `-c` overrides -- add `--no-follow-tags` if `push.followTags` drags a tag). base new branches on `origin/main` after `git fetch` (pull / merge stay blocked).
- `pr` -- `gh pr create` and title / body / labels `gh pr edit` on current repo (no `-R`, conventional title, ascii body, no attribution -- quoted heredoc for backticked titles, manual handoff if repo forbids conventional prefix). doesn't reach `push` -- push branch first (or pair with `push`) and pass `--head <branch>` so gh won't prompt.
- `issue` -- `gh issue create` and title / body `gh issue edit` on current repo (no `-R`, ascii body, no attribution, no required title prefix -- quoted heredoc for backticked titles).
- `labels` -- `--add-label` / `--remove-label` on `gh pr edit` / `gh issue edit`.
- `gh-token` -- `gh auth token` / `gh auth status -t`. send only where named, never echo to output, files or logs.
- `meta` -- lifts `protect-hooks.sh` to edit protected hook / prompt files (never lifts `block-dangerous.sh` overrides like `git -c core.hooksPath`).
EOF
}

caps=$(_unfence_tokens | paste -sd, -)
if [ -n "$caps" ]; then
    echo "AGENT_UNFENCE: $caps -- this session carries these capabilities, so use them. no relaunch needed for anything they cover."
    while IFS= read -r cap; do
        _capabilities | grep -F -- "- \`$cap\` -- "
    done < <(_unfence_tokens)
    exit 0
else
    echo "AGENT_UNFENCE: none -- a fenced write needs the user to relaunch with the matching capability."
fi
