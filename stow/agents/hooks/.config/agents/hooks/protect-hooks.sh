#!/usr/bin/env bash
# Shell/write policy. the agent safety hooks, the harness config that wires
# them in, and the agents' own prompts are not agent-editable: a fence the
# agent can rewrite is not a fence. exit 2 means policy denial; evaluate.sh translates that into a
# harness-neutral verdict.
#
# request channels:
#   - write: normalized destination paths supplied in write_paths.
#   - shell: any `;|&` segment naming a protected path that is not a plain
#            read (redirects and non-allowlisted commands both deny).
#
# opt out with the `meta` capability -- see _unfenced.
#
# TODO(lczyk): the shell side is a read-allowlist over crude segments, not a
# shell parser. still walks past it:
#   - $VAR-built or $(...)-built paths
#   - cd ~/.claude/hooks then a relative edit
#   - writes from inside an interpreter (python3 -c "open(...,'w')")
#   - `git -C <path> diff <hook>` -- global options before a read subcommand
#     read as unknown and deny (fail-safe, but noisy)

# shellcheck source-path=SCRIPTDIR source=lib.sh
. "$(dirname "$(readlink -f "$0")")/lib.sh" 2>/dev/null ||
    { echo "BLOCKED: agents/hooks lib.sh is missing next to $0" >&2; exit 2; }

INPUT=$(cat)
OPERATION=$(printf '%s' "$INPUT" | jq -r '.operation')
COMMAND=$(_fold "$(printf '%s' "$INPUT" | jq -r '.command // empty')")

# expand the two home shorthands so `~/.claude/hooks/x` and `$HOME/.claude/...`
# compare against the absolute globs below.
COMMAND=${COMMAND//\$\{HOME\}/$HOME}
COMMAND=${COMMAND//\$HOME/$HOME}
COMMAND=${COMMAND//\~\//$HOME/}
# and the current user's own ~name, which bash would expand the same way.
_me=$(id -un 2>/dev/null); [ -n "$_me" ] || _me=${HOME##*/}
[ -n "$_me" ] && COMMAND=${COMMAND//\~$_me\//$HOME/}

_unfenced meta && exit 0

# installed locations first, then their dotfiles sources. both families are
# needed: an installed path is a symlink into the source tree, but a file that
# does not exist yet resolves to nothing, so it only ever matches the
# installed form. source globs are anchored on the stow package layout rather
# than an absolute prefix, so a second clone or a worktree is covered too.
PROTECTED_GLOBS=(
    "$HOME/.config/agents/hooks"
    "$HOME/.config/agents/hooks/*"
    # pre-migration paths, kept while they live on as compat links into
    # ~/.config/agents.
    "$HOME/.config/agent-hooks"
    "$HOME/.config/agent-hooks/*"
    "$HOME/.config/git/hooks"
    "$HOME/.config/git/hooks/*"
    "$HOME/.claude/hooks"
    "$HOME/.claude/hooks/*"
    "$HOME/.claude/settings.json"
    "$HOME/.claude/settings.local.json"
    # project-level claude settings, any repo: their env block feeds future
    # sessions, so a persisted AGENT_UNFENCE there would be a self-grant.
    # relative forms cover shell tokens when cwd is the repo root.
    '*/.claude/settings.json'
    '*/.claude/settings.local.json'
    '.claude/settings.json'
    '.claude/settings.local.json'
    "$HOME/.codex/hooks"
    "$HOME/.codex/hooks/*"
    "$HOME/.codex/hooks.json"
    "$HOME/.copilot/hooks"
    "$HOME/.copilot/hooks/*"
    "$HOME/.kimi-code/hooks"
    "$HOME/.kimi-code/hooks/*"
    # config that switches the hooks off without touching a hook file: every
    # git config that can set core.hooksPath (a repo's own .git/config wins
    # over the global one, and a worktree's config.worktree or a submodule's
    # module config over that), codex's hook switch, copilot's hook list, and
    # kimi's native hook declarations.
    "$HOME/.config/git/config"
    "$HOME/.config/git/config.local"
    "$HOME/.gitconfig"
    '*/.git/config'
    '*/.git/config.worktree'
    '*/.git/worktrees/*/config.worktree'
    '*/.git/modules/*/config'
    '.git/config'
    '.git/config.worktree'
    '.git/worktrees/*/config.worktree'
    '.git/modules/*/config'
    "$HOME/.codex/config.toml"
    "$HOME/.copilot/settings.json"
    "$HOME/.kimi-code/config.toml"
    "$HOME/.config/opencode/opencode.json"
    "$HOME/.config/opencode/plugin"
    "$HOME/.config/opencode/plugin/*"
    # the agents' own prompts: shared guidance, styles and skills, plus each
    # harness's instruction file, skill dir and prompt wiring. an agent that
    # can rewrite its instructions can rewrite the rules the fences back up.
    "$HOME/.config/agents/guidance"
    "$HOME/.config/agents/guidance/*"
    "$HOME/.config/agents/styles"
    "$HOME/.config/agents/styles/*"
    "$HOME/.config/agents/skills"
    "$HOME/.config/agents/skills/*"
    "$HOME/.config/agent-guidance"
    "$HOME/.config/agent-guidance/*"
    "$HOME/.config/agent-styles"
    "$HOME/.config/agent-styles/*"
    "$HOME/.config/agent-skills"
    "$HOME/.config/agent-skills/*"
    "$HOME/.claude/CLAUDE.md"
    "$HOME/.claude/subagent-policy.md"
    "$HOME/.claude/skills"
    "$HOME/.claude/skills/*"
    "$HOME/.claude/commands"
    "$HOME/.claude/commands/*"
    "$HOME/.claude/agents"
    "$HOME/.claude/agents/*"
    "$HOME/.codex/AGENTS.md"
    "$HOME/.codex/skills"
    "$HOME/.codex/skills/*"
    "$HOME/.copilot/copilot-instructions.md"
    "$HOME/.copilot/skills"
    "$HOME/.copilot/skills/*"
    "$HOME/.kimi-code/AGENTS.md"
    "$HOME/.kimi-code/skills"
    "$HOME/.kimi-code/skills/*"
    "$HOME/.config/opencode/AGENTS.md"
    "$HOME/.config/hax/AGENTS.md"
    "$HOME/.config/hax/config.json"
    "$HOME/.config/hax/skills"
    "$HOME/.config/hax/skills/*"
    # the dirs themselves: a cp / mv / tee naming only the dir lands a file on
    # the protected config inside. reads are excused by command, not by path.
    "$HOME/.codex"
    "$HOME/.copilot"
    "$HOME/.kimi-code"
    '*/stow/agents/hooks/.config/agents/hooks'
    '*/stow/agents/hooks/.config/agents/hooks/*'
    '*/stow/common/git/.config/git/hooks'
    '*/stow/common/git/.config/git/hooks/*'
    '*/stow/agents/claude/.claude/hooks'
    '*/stow/agents/claude/.claude/hooks/*'
    '*/stow/agents/claude/.claude/settings.json'
    '*/stow/agents/codex/.codex/hooks'
    '*/stow/agents/codex/.codex/hooks/*'
    '*/stow/agents/codex/.codex/hooks.json'
    '*/stow/agents/copilot/.copilot/hooks'
    '*/stow/agents/copilot/.copilot/hooks/*'
    '*/stow/agents/kimi-code/.kimi-code/hooks'
    '*/stow/agents/kimi-code/.kimi-code/hooks/*'
    '*/stow/common/git/.config/git/config'
    '*/stow/*/git/.config/git/config.local'
    '*/stow/agents/codex/.codex/config.toml'
    '*/stow/agents/copilot/.copilot/settings.json'
    '*/stow/agents/kimi-code/.kimi-code/config.toml'
    '*/stow/agents/opencode/.config/opencode/opencode.json'
    '*/stow/agents/opencode/.config/opencode/plugin'
    '*/stow/agents/opencode/.config/opencode/plugin/*'
    '*/stow/agents/guidance'
    '*/stow/agents/guidance/*'
    '*/stow/agents/styles'
    '*/stow/agents/styles/*'
    '*/stow/agents/skills'
    '*/stow/agents/skills/*'
    '*/stow/agents/claude/.claude/CLAUDE.md'
    '*/stow/agents/claude/.claude/subagent-policy.md'
    '*/stow/agents/claude/.claude/skills'
    '*/stow/agents/claude/.claude/skills/*'
    '*/stow/agents/claude/.claude/commands'
    '*/stow/agents/claude/.claude/commands/*'
    '*/stow/agents/claude/.claude/agents'
    '*/stow/agents/claude/.claude/agents/*'
    '*/stow/agents/codex/.codex/AGENTS.md'
    '*/stow/agents/codex/.codex/skills'
    '*/stow/agents/codex/.codex/skills/*'
    '*/stow/agents/copilot/.copilot/copilot-instructions.md'
    '*/stow/agents/copilot/.copilot/skills'
    '*/stow/agents/copilot/.copilot/skills/*'
    '*/stow/agents/kimi-code/.kimi-code/AGENTS.md'
    '*/stow/agents/kimi-code/.kimi-code/skills'
    '*/stow/agents/kimi-code/.kimi-code/skills/*'
    '*/stow/agents/opencode/.config/opencode/AGENTS.md'
    '*/stow/agents/hax/.config/hax/AGENTS.md'
    '*/stow/agents/hax/.config/hax/config.json'
    '*/stow/agents/hax/.config/hax/skills'
    '*/stow/agents/hax/.config/hax/skills/*'
)

# commands that cannot modify their arguments. deliberately excludes the ones
# that can write to a path they were only "reading": sed (-i), shfmt (-w),
# awk (print >), and every interpreter. find sits in its own branch below --
# a read until
# -delete / -exec and friends make it a write.
READ_CMDS="ls|cd|pushd|cat|bat|head|tail|less|more|grep|rg|egrep|fgrep|wc|stat|file|du|tree|diff|cmp|readlink|realpath|dirname|basename|shellcheck|bats|shasum|md5|md5sum|sha256sum"
GIT_READ_SUBCMDS="diff|show|log|blame|status|ls-files|grep|cat-file|rev-parse"
FIND_WRITE_RE="(^| )-(delete|exec|execdir|ok|okdir|fls|fprint0?|fprintf)( |$)"

bad=()
excused=()

function _protected() {
    local path="$1" glob
    [[ -z "$path" ]] && return 1
    for glob in "${PROTECTED_GLOBS[@]}"; do
        # shellcheck disable=SC2254  # $glob is a pattern; quoting would kill it
        case "$path" in ($glob) return 0 ;; esac
    done
    return 1
}

# lexical normalisation: made absolute against the cwd, `.` and empty
# segments dropped, `..` folded -- so `./x`, `a//b` and a relative new file
# read as the path they name, whether it exists yet or not.
function _normpath() {
    local p="$1" seg parts out=()
    [[ "$p" == /* ]] || p="$PWD/$p"
    IFS=/ read -ra parts <<< "$p"
    for seg in "${parts[@]}"; do
        case "$seg" in
            ("" | .) ;;
            (..) ((${#out[@]})) && out=("${out[@]:0:${#out[@]}-1}") ;;
            (*) out+=("$seg") ;;
        esac
    done
    (IFS=/; printf '/%s' "${out[*]}")
}

# a path may arrive as the symlink in $HOME or as the file in the dotfiles
# checkout, and spelled any number of ways. judge the raw form, the
# normalised one, and its resolution -- readlink -f prints nothing for a file
# that does not exist yet, so a new file is resolved through its parent dir.
function _protected_either() {
    local path="$1" norm resolved
    _protected "$path" && return 0
    norm=$(_normpath "$path")
    _protected "$norm" && return 0
    resolved=$(readlink -f "$norm" 2>/dev/null)
    [[ -n "$resolved" ]] && _protected "$resolved" && return 0
    resolved=$(readlink -f "${norm%/*}" 2>/dev/null)
    [[ -n "$resolved" ]] && _protected "$resolved/${norm##*/}"
}

# -- normalized write destinations --------------------------------------
if [[ "$OPERATION" == write ]]; then
    while IFS= read -r path; do
        path=${path//\$\{HOME\}/$HOME}
        path=${path//\$HOME/$HOME}
        path=${path/#\~\//$HOME/}
        [ -n "$_me" ] && path=${path/#\~$_me\//$HOME/}
        _protected_either "$path" && bad+=("$path")
    done < <(printf '%s' "$INPUT" | jq -r '.write_paths[]')
fi

# strip a glued redirect and every quote char (`"$HOME"/x` names $HOME/x),
# then judge the token.
function _bare_token() {
    local tok="$1"
    tok=${tok##*>}
    tok=${tok//[\"\']/}
    printf '%s' "${tok%/}"
}

# the first token that is neither an env assignment nor a wrapper nor a flag,
# reduced to its basename so /usr/bin/cat reads as cat.
function _leading_cmd() {
    local seg="$1" tok toks
    read -ra toks <<< "$seg"
    for tok in "${toks[@]}"; do
        case "$tok" in
            (*=*) ;;
            (sudo | command | env | exec | time | nohup | builtin) ;;
            (-*) ;;
            (*) printf '%s' "${tok##*/}"; return ;;
        esac
    done
}

# -- shell command -------------------------------------------------------
# allowlist, not blocklist: an unrecognised command touching a hook denies.
if [[ "$OPERATION" == shell && -n "$COMMAND" ]]; then
    # unstow removes the fence's symlinks without naming a protected path,
    # so the token checks below never see it. restow and plain stow re-link
    # the same tree and stay allowed.
    if printf '%s' "$COMMAND" |
        grep -qE -- "(^|[ ;|&])(make [^;|&]*unstow|stow[^;|&]*( -[a-zA-Z]*D|--delete))"; then
        bad+=("unstow (removes the fence symlinks)")
    fi

    SEGMENTS=$(_segments "$COMMAND")

    while IFS= read -r seg; do
        hits=()
        read -ra toks <<< "$seg"
        for tok in "${toks[@]}"; do
            tok=$(_bare_token "$tok")
            # a path can hide after an = (dd of=, curl --output=, git --output=,
            # GIT_CONFIG=): judge the value, not the --opt= / key= wrapper.
            [[ "$tok" == *=*/* ]] && tok=${tok##*=}
            # only path-shaped tokens. without this, readlink resolves every
            # bare word against the cwd, and `ls` run from inside a protected
            # directory would deny itself.
            [[ "$tok" == */* ]] || continue
            _protected_either "$tok" && hits+=("$tok")
        done
        ((${#hits[@]})) || continue

        # a redirect anywhere in the segment outweighs any allowlisted
        # command leading it -- `cat x > <hook>` is a write.
        if [[ "$seg" != *">"* ]]; then
            leading=$(_leading_cmd "$seg")
            if [[ "$leading" == git ]]; then
                # --output <file> makes a read subcommand WRITE that file (-o is
                # a read flag for ls-files / grep, so only --output counts). a
                # protected target is a write; a safe one leaves the read excuse.
                otgt=$(printf '%s' "$seg" | sed -nE 's/.*--output[= ]+([^ ]+).*/\1/p')
                otgt=$(_bare_token "$otgt")
                if [[ -n "$otgt" ]] && _protected_either "$otgt"; then
                    bad+=("$otgt")
                    continue
                fi
                if printf '%s' "$seg" |
                    grep -qE -- "(^| )git +(${GIT_READ_SUBCMDS})( |$)"; then
                    excused+=("${hits[@]}")
                    continue
                fi
            elif [[ "$leading" == find ]]; then
                if ! printf '%s' "$seg" | grep -qE -- "$FIND_WRITE_RE"; then
                    excused+=("${hits[@]}")
                    continue
                fi
            elif printf '%s' "$leading" | grep -qE -- "^(${READ_CMDS})$"; then
                excused+=("${hits[@]}")
                continue
            fi
        fi
        bad+=("${hits[@]}")
    done <<< "$SEGMENTS"

    # a read's excuse doesn't survive piping into a command runner -- the
    # protected path crosses the pipe as text and comes back as an argument
    # (`ls <dir> | xargs rm`).
    if ((${#excused[@]})) &&
        printf '%s' "$COMMAND" | grep -qE -- "(^|[ ;|&])(xargs|parallel)( |$)"; then
        bad+=("${excused[@]}")
    fi
fi

if ((${#bad[@]})); then
    {
        printf 'BLOCKED: agent safety hooks and prompts are not agent-editable:\n\n'
        for t in "${bad[@]}"; do printf '    %s\n' "$t"; done
        printf '\na fence the agent can rewrite is not a fence -- this covers the policy\n'
        printf 'scripts, the harness adapters, the git hooks, the settings that wire\n'
        printf 'them in, and the agent instructions, styles and skills, in both ~/ and\n'
        printf 'the dotfiles checkout.\n\n'
        printf 'if the user asked for a hook or prompt change, they relaunch with the meta\n'
        printf 'capability: AGENT_UNFENCE=meta <agent>. until then, say what you\n'
        printf 'would have changed and stop. reads via the Read tool are unaffected.\n'
    } >&2
    exit 2
fi

exit 0
