#!/usr/bin/env bats
# tests for stow/common/fish/.config/fish/scrub-rm-rf.sh
# the predicate exits 0 when a command should be scrubbed from history, 1 otherwise.

setup() {
    MATCH="$BATS_TEST_DIRNAME/../../stow/common/fish/.config/fish/scrub-rm-rf.sh"
}

scrub() {  # asserts the command IS scrubbed
    run "$MATCH" "$1"
    [ "$status" -eq 0 ]
}

keep() {   # asserts the command is KEPT
    run "$MATCH" "$1"
    [ "$status" -eq 1 ]
}

# REGRESSION: split, long and capital-R rm flags, and rm inside a pipeline, were kept in history
@test "scrubs rm with a recursive and a force flag, in any form" {
    local c
    for c in "rm -rf build" "rm -fr /tmp/x" "rm -Rf cap" "rm -fRv x" "rm -rf" \
        "rm -r -f sep" "rm -R -f cap" "rm --recursive --force x" \
        "/bin/ls . | grep -v keep | xargs -r rm -rf" "cd /tmp; rm -rf junk"; do
        scrub "$c" || { echo "case: $c"; return 1; }
    done
}

@test "keeps rm with only one of recursive or force" {
    local c
    for c in "rm -f only" "rm -r only" "rm -rv verbose-recursive" "rm -ri foo" \
        "find . -type f | xargs rm -f"; do
        keep "$c" || { echo "case: $c"; return 1; }
    done
}

@test "keeps commands that are not a bare rm, and the empty command" {
    local c
    for c in "confirm rm please" "rm file.rf" "alarm -refresh now" ""; do
        keep "$c" || { echo "case: $c"; return 1; }
    done
}
