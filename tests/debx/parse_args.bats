#!/usr/bin/env bats
# tests for .misc/debx.sh parse_args -- pure flag/mode parsing

setup() {
    DEBX="$BATS_TEST_DIRNAME/../../.misc/debx.sh"
    # shellcheck disable=SC1090
    source "$DEBX"
}

# -- mode parsing -------------------------------------------------------
# MODE is not reset by parse_args, so each alias starts from an empty MODE.
# ARGS must stay empty, otherwise an unrecognised alias would still pass
# through the unpack default.

@test "default mode is unpack" {
    debx::parse_args
    [ "$MODE" = "unpack" ]
}

@test "install: -I, --install, I and install" {
    local a
    for a in -I --install I install; do
        MODE=
        debx::parse_args "$a"
        [ "$MODE" = "install" ] && [ "${#ARGS[@]}" -eq 0 ] || { echo "arg: $a"; return 1; }
    done
}

@test "download: d, D, --download and download" {
    local a
    for a in d D --download download; do
        MODE=
        debx::parse_args "$a"
        [ "$MODE" = "download" ] && [ "${#ARGS[@]}" -eq 0 ] || { echo "arg: $a"; return 1; }
    done
}

@test "info: i, --info and info" {
    local a
    for a in i --info info; do
        MODE=
        debx::parse_args "$a"
        [ "$MODE" = "info" ] && [ "${#ARGS[@]}" -eq 0 ] || { echo "arg: $a"; return 1; }
    done
}

@test "unpack: U, --unpack and unpack" {
    local a
    for a in U --unpack unpack; do
        MODE=
        debx::parse_args "$a"
        [ "$MODE" = "unpack" ] && [ "${#ARGS[@]}" -eq 0 ] || { echo "arg: $a"; return 1; }
    done
}

# -- flags --------------------------------------------------------------

@test "FORCE default 0" {
    FORCE=0
    debx::parse_args unpack
    [ "$FORCE" -eq 0 ]
}

@test "-f and --force set FORCE=1" {
    local a
    for a in -f --force; do
        FORCE=0
        debx::parse_args unpack "$a"
        [ "$FORCE" -eq 1 ] || { echo "arg: $a"; return 1; }
    done
}

# -- positional capture -------------------------------------------------

@test "captures positional after flag" {
    debx::parse_args unpack -f foo.deb
    [ "$FORCE" -eq 1 ]
    [ "${ARGS[0]}" = "foo.deb" ]
}

@test "no mode + positional defaults to unpack" {
    debx::parse_args foo.deb
    [ "$MODE" = "unpack" ]
    [ "${ARGS[0]}" = "foo.deb" ]
}

@test "captures multiple positional args" {
    debx::parse_args unpack a.deb b.deb
    [ "${ARGS[0]}" = "a.deb" ]
    [ "${ARGS[1]}" = "b.deb" ]
}
