#!/usr/bin/env bats

setup() {
    CONFIG="$BATS_TEST_DIRNAME/../../stow/common/git/.config/git/config"
    FILTER=$(git config -f "$CONFIG" filter.claudecfg.clean)
}

filter_config() {
    bash -c "$FILTER"
}

@test "removes claude machine-local settings and preserves stable preferences" {
    run filter_config <<'EOF'
{
  "effortLevel": "high",
  "model": "claude-opus-5",
  "skipWorkflowUsageWarning": true,
  "theme": "dark-ansi",
  "tui": "fullscreen",
  "voice": {"enabled": true, "mode": "hold"},
  "voiceEnabled": true,
  "agentPushNotifEnabled": true,
  "switchModelsOnFlag": false,
  "modelSettings": {
    "claude-fable-5-1": {"effortLevel": "high"},
    "claude-haiku-5-5": {"effortLevel": "medium", "maxEffortLevel": "medium"},
    "claude-opus-5": {"effortLevel": "low", "maxEffortLevel": "low"}
  }
}
EOF

    [ "$status" -eq 0 ]
    [[ "$output" != *'"effortLevel": "high"'* ]] || false
    [[ "$output" != *'"model": "claude-opus-5"'* ]] || false
    [[ "$output" != *'"skipWorkflowUsageWarning"'* ]] || false
    [[ "$output" != *'"theme"'* ]] || false
    [[ "$output" != *'"tui"'* ]] || false
    [[ "$output" != *'"voice"'* ]] || false
    [[ "$output" != *'"voiceEnabled"'* ]] || false
    [[ "$output" == *'"agentPushNotifEnabled": true'* ]] || false
    [[ "$output" == *'"switchModelsOnFlag": false'* ]] || false
    [[ "$output" != *'"claude-fable-5-1"'* ]] || false
    [[ "$output" == *'"claude-haiku-5-5": {'* ]] || false
    [[ "$output" == *'"effortLevel": "medium"'* ]] || false
    [[ "$output" == *'"maxEffortLevel": "medium"'* ]] || false
    [[ "$output" == *'"claude-opus-5": {'* ]] || false
    [[ "$output" != *'"effortLevel": "low"'* ]] || false
    [[ "$output" == *'"maxEffortLevel": "low"'* ]]
}

@test "is idempotent" {
    input=$'{"voice":{"enabled":true},"agentPushNotifEnabled":true}'
    once=$(printf '%s\n' "$input" | filter_config)
    twice=$(printf '%s\n' "$once" | filter_config)

    [ "$once" = "$twice" ]
}
