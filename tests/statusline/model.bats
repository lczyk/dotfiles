#!/usr/bin/env bats
# tests for stow/common/claude/.claude/statusline.d/20-model.sh

setup() {
    BADGE="$BATS_TEST_DIRNAME/../../stow/common/claude/.claude/statusline.d/20-model.sh"
}

# strip ansi escape sequences so assertions can match plain text
strip_ansi() {
    sed 's/\x1b\[[0-9;]*m//g'
}

@test "maps known display_name to alias" {
    run bash -c "echo '{\"model\":{\"display_name\":\"Opus 4.7\"}}' | '$BADGE'"
    [ "$status" -eq 0 ]
    out=$(printf '%s' "$output" | strip_ansi)
    [ "$out" = "[O47]" ]
}

@test "maps display_name with parens to alias" {
    run bash -c "echo '{\"model\":{\"display_name\":\"Opus 4.7 (1M context)\"}}' | '$BADGE'"
    out=$(printf '%s' "$output" | strip_ansi)
    [ "$out" = "[O47-1M]" ]
}

@test "maps sonnet 5.5 to S55" {
    run bash -c "echo '{\"model\":{\"display_name\":\"Sonnet 5.5\"}}' | '$BADGE'"
    out=$(printf '%s' "$output" | strip_ansi)
    [ "$out" = "[S55]" ]
    run bash -c "echo '{\"model\":{\"display_name\":\"Sonnet 5.5 (1M context)\"}}' | '$BADGE'"
    out=$(printf '%s' "$output" | strip_ansi)
    [ "$out" = "[S55-1M]" ]
}

@test "maps deepseek flash ids to aliases" {
    run bash -c "echo '{\"model\":{\"display_name\":\"deepseek-flash[1m]\"}}' | '$BADGE'"
    out=$(printf '%s' "$output" | strip_ansi)
    [ "$out" = "[DSF-1M]" ]
    run bash -c "echo '{\"model\":{\"display_name\":\"deepseek-flash\"}}' | '$BADGE'"
    out=$(printf '%s' "$output" | strip_ansi)
    [ "$out" = "[DSF]" ]
}

@test "passes through unknown display_name unchanged when short" {
    run bash -c "echo '{\"model\":{\"display_name\":\"Mystery 9.9\"}}' | '$BADGE'"
    out=$(printf '%s' "$output" | strip_ansi)
    [ "$out" = "[Mystery 9.9]" ]
}

@test "falls back to model.id when no display_name" {
    run bash -c "echo '{\"model\":{\"id\":\"claude-opus-4-7\"}}' | '$BADGE'"
    out=$(printf '%s' "$output" | strip_ansi)
    [ "$out" = "[claude-opus-4-7]" ]
}

@test "fable 5 badge is bold white on red background" {
    run bash -c "echo '{\"model\":{\"display_name\":\"Fable 5\"}}' | '$BADGE'"
    [ "$output" = $'\033[1;97;41m[F5]\033[0m' ]
}

@test "fable 5.1 aliases to F51 and is an ordinary badge" {
    run bash -c "echo '{\"model\":{\"display_name\":\"Fable 5.1\"}}' | '$BADGE'"
    [ "$output" = $'\033[34m[F51]\033[0m' ]
}

@test "fable 5.2 aliases to F52 and is an ordinary badge" {
    run bash -c "echo '{\"model\":{\"display_name\":\"Fable 5.2\"}}' | '$BADGE'"
    [ "$output" = $'\033[34m[F52]\033[0m' ]
    run bash -c "echo '{\"model\":{\"display_name\":\"Fable 5.2 (1M context)\"}}' | '$BADGE'"
    [ "$output" = $'\033[34m[F52-1M]\033[0m' ]
}

@test "fable 5 badge fires on the raw model id too, 5.1 does not" {
    run bash -c "echo '{\"model\":{\"id\":\"claude-fable-5\"}}' | '$BADGE'"
    [[ "$output" == *$'\033[1;97;41m'* ]]
    run bash -c "echo '{\"model\":{\"id\":\"claude-fable-5-1\"}}' | '$BADGE'"
    [ "$output" = $'\033[34m[claude-fable-5-1]\033[0m' ]
}

@test "non-fable badge keeps the default blue" {
    run bash -c "echo '{\"model\":{\"display_name\":\"Opus 4.8\"}}' | '$BADGE'"
    [ "$output" = $'\033[34m[O48]\033[0m' ]
}

@test "silent on empty stdin" {
    run bash -c "printf '' | '$BADGE'"
    [ "$status" -eq 0 ]
    [ -z "$output" ]
}

@test "silent when model field absent" {
    run bash -c "echo '{}' | '$BADGE'"
    [ "$status" -eq 0 ]
    [ -z "$output" ]
}

@test "strips characters outside whitelist" {
    run bash -c "echo '{\"model\":{\"display_name\":\"weird\$\$name\"}}' | '$BADGE'"
    out=$(printf '%s' "$output" | strip_ansi)
    [ "$out" = "[weirdname]" ]
}

@test "caps unknown name length at 20 chars" {
    long=$(printf 'A%.0s' {1..50})
    run bash -c "echo '{\"model\":{\"display_name\":\"$long\"}}' | '$BADGE'"
    out=$(printf '%s' "$output" | strip_ansi)
    inside=${out#[}; inside=${inside%]}
    [ "${#inside}" -eq 20 ]
}

@test "blocks ansi-escape injection in name" {
    # name with a `[31m`-shaped substring that's not a real ansi escape;
    # whitelist allows the chars but no esc byte ever reaches stdout.
    run bash -c "echo '{\"model\":{\"display_name\":\"[31mevil\"}}' | '$BADGE'"
    out=$(printf '%s' "$output" | strip_ansi)
    [ "$out" = "[31mevil]" ]
    # no real escape byte should appear anywhere in raw output beyond the badge's own colour codes
    raw_no_colour=$(printf '%s' "$output" | sed 's/\x1b\[34m//g; s/\x1b\[0m//g')
    [[ "$raw_no_colour" != *$'\x1b'* ]]
}
