#!/usr/bin/env bats
# tests for .misc/debx.sh help / version output

setup() {
    DEBX="$BATS_TEST_DIRNAME/../../.misc/debx.sh"
}

@test "-h and --help exit 0" {
    local f
    for f in -h --help; do
        run bash "$DEBX" "$f"
        [ "$status" -eq 0 ] || { echo "flag: $f"; return 1; }
    done
}

@test "-h prints usage and lists all modes" {
    run bash "$DEBX" -h
    [[ "$output" == *"Usage:"* ]] || false
    [[ "$output" == *"Install"* ]] || false
    [[ "$output" == *"Download"* ]] || false
    [[ "$output" == *"Info"* ]] || false
    [[ "$output" == *"Unpack"* ]]
}

@test "-v and --version exit 0 and print the version" {
    local f
    for f in -v --version; do
        run bash "$DEBX" "$f"
        [ "$status" -eq 0 ] || { echo "flag: $f"; return 1; }
        [[ "$output" == *"version"* ]] || { echo "flag: $f"; return 1; }
        [[ "$output" == *"0.3."* ]] || { echo "flag: $f"; return 1; }
    done
}
