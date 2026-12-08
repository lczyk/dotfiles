# always start in bypass-permissions mode (shift+tab leaves it) -- without the
# flag at launch the mode can't be entered at all. auto-memory is off everywhere.
# in a private fish session (`fish -P`) also run claude with local persistence
# and nonessential upstream traffic off. see `claude --help` for what --bare
# would add; not used here because it also drops hooks. agent progress summaries
# (the 30s per-background-agent transcript resend) are off too.
if type -q claude
    function claude --wraps claude
        set -l vars \
            CLAUDE_CODE_DISABLE_AUTO_MEMORY=1 \
            CLAUDE_CODE_DISABLE_AGENT_PROGRESS_SUMMARIES=1
        if set -q fish_private_mode
            set -a vars \
                CLAUDE_CODE_SKIP_PROMPT_HISTORY=1 \
                CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC=1 \
                DISABLE_TELEMETRY=1 \
                DISABLE_ERROR_REPORTING=1 \
                DO_NOT_TRACK=1
        end
        __agent_run claude $vars claude --dangerously-skip-permissions $argv
    end
end
