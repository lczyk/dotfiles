#!/usr/bin/env bats
# tests for .misc/debx.sh debx_tree -- uses real tree/ls on host

setup() {
    DEBX="$BATS_TEST_DIRNAME/../../.misc/debx.sh"
    # shellcheck disable=SC1090
    source "$DEBX"
    DIR="$BATS_TEST_TMPDIR/sample"
    mkdir -p "$DIR/sub"
    touch "$DIR/alpha" "$DIR/sub/beta"
}

@test "debx_tree: lists the files of a real dir" {
    run debx::debx_tree "$DIR"
    [ "$status" -eq 0 ]
    [[ "$output" == *"alpha"* ]] || false
    [[ "$output" == *"beta"* ]]
}
