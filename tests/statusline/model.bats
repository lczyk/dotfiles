#!/usr/bin/env bats
# tests for stow/agents/claude/.claude/statusline.d/20-model.sh

setup() {
    BADGE="$BATS_TEST_DIRNAME/../../stow/agents/claude/.claude/statusline.d/20-model.sh"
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

# REGRESSION: Sonnet 5.5 rendered the raw display name instead of S55
@test "maps sonnet 5.5 to S55" {
    run bash -c "echo '{\"model\":{\"display_name\":\"Sonnet 5.5\"}}' | '$BADGE'"
    out=$(printf '%s' "$output" | strip_ansi)
    [ "$out" = "[S55]" ]
    run bash -c "echo '{\"model\":{\"display_name\":\"Sonnet 5.5 (1M context)\"}}' | '$BADGE'"
    out=$(printf '%s' "$output" | strip_ansi)
    [ "$out" = "[S55-1M]" ]
}

@test "maps opus and sonnet 5.6 to O56 and S56" {
    for c in "Opus 5.6:O56" "Opus 5.6 (1M context):O56-1M" "Sonnet 5.6:S56" "Sonnet 5.6 (1M context):S56-1M"; do
        run bash -c "echo '{\"model\":{\"display_name\":\"${c%%:*}\"}}' | '$BADGE'"
        [ "$(printf '%s' "$output" | strip_ansi)" = "[${c#*:}]" ] || { echo "case: ${c%%:*}"; return 1; }
    done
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

@test "a 1M suffix on an unknown display_name is shortened too" {
    run bash -c "echo '{\"model\":{\"display_name\":\"Mystery 9.9 (1M context)\"}}' | '$BADGE'"
    [ "$(printf '%s' "$output" | strip_ansi)" = "[Mystery 9.9-1M]" ]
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

@test "fable 5.1 and 5.2 alias to F5x and are ordinary badges" {
    for c in "Fable 5.1:F51" "Fable 5.2:F52" "Fable 5.2 (1M context):F52-1M"; do
        run bash -c "echo '{\"model\":{\"display_name\":\"${c%%:*}\"}}' | '$BADGE'"
        [ "$output" = $'\033[34m['"${c#*:}"$']\033[0m' ] || { echo "case: ${c%%:*}"; return 1; }
    done
}

@test "fable 5 badge fires on the raw model id too, 5.1 does not" {
    run bash -c "echo '{\"model\":{\"id\":\"claude-fable-5\"}}' | '$BADGE'"
    [[ "$output" == *$'\033[1;97;41m'* ]] || return 1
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
