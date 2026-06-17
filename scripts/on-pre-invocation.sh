#!/bin/bash
# Hook script for Antigravity PreInvocation.
# PreInvocation fires before every model invocation; invocationNum 0 marks the
# start of a turn, which is when we tell Warp the user submitted a prompt.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/should-use-structured.sh"

if ! should_use_structured; then
    printf '[DEBUG] antigravity-warp prompt_submit skipped: WARP_CLI_AGENT_PROTOCOL_VERSION=%s WARP_CLIENT_VERSION=%s\n' "${WARP_CLI_AGENT_PROTOCOL_VERSION:-}" "${WARP_CLIENT_VERSION:-}" >&2
    echo '{}'
    exit 0
fi

source "$SCRIPT_DIR/build-payload.sh"
source "$SCRIPT_DIR/transcript.sh"

INPUT=$(read_hook_input)

INVOCATION_NUM=$(echo "$INPUT" | jq -r '.invocationNum // 0' 2>/dev/null)
if [ "$INVOCATION_NUM" != "0" ]; then
    # Mid-turn model invocation (after a tool call) — not a new prompt.
    echo '{}'
    exit 0
fi

TRANSCRIPT_PATH=$(input_transcript_path "$INPUT")

# agy has no SessionStart hook event, so synthesize session_start on the first
# turn of a conversation (only the initial USER_INPUT step exists yet).
INITIAL_NUM_STEPS=$(echo "$INPUT" | jq -r '.initialNumSteps // 0' 2>/dev/null)
if [ "$INITIAL_NUM_STEPS" -le 1 ] 2>/dev/null; then
    PLUGIN_VERSION=$(jq -r '.version // "unknown"' "$SCRIPT_DIR/../plugin.json" 2>/dev/null)
    BODY=$(build_payload "$INPUT" "session_start" \
        --arg plugin_version "$PLUGIN_VERSION")
    printf '[DEBUG] antigravity-warp session_start hook: plugin_version=%s session_id=%s cwd=%s\n' "$PLUGIN_VERSION" "$(input_session_id "$INPUT")" "$(input_cwd "$INPUT")" >&2
    "$SCRIPT_DIR/warp-notify.sh" "warp://cli-agent" "$BODY"
fi

# The transcript is written asynchronously and may not contain the new user
# prompt yet when this hook fires (it can still show the previous turn's
# prompt). At turn start the trajectory has initialNumSteps steps, the last of
# which is the new USER_INPUT, so wait until the transcript's latest user step
# reaches index initialNumSteps - 1 before trusting the query.
EXPECTED_USER_STEP=$((INITIAL_NUM_STEPS - 1))
QUERY=""
for ATTEMPT in 1 2 3 4; do
    USER_STEP=$(latest_transcript_step_index_for_role "$TRANSCRIPT_PATH" "user")
    if [ "$USER_STEP" -ge "$EXPECTED_USER_STEP" ] 2>/dev/null; then
        QUERY=$(latest_user_prompt "$TRANSCRIPT_PATH")
        break
    fi
    [ "$ATTEMPT" -lt 4 ] && sleep 0.3
done
QUERY=$(truncate_text "$QUERY" 200)

BODY=$(build_payload "$INPUT" "prompt_submit" \
    --arg query "$QUERY")
printf '[DEBUG] antigravity-warp prompt_submit hook: session_id=%s cwd=%s query_len=%s transcript_path=%s\n' "$(input_session_id "$INPUT")" "$(input_cwd "$INPUT")" "${#QUERY}" "$TRANSCRIPT_PATH" >&2
"$SCRIPT_DIR/warp-notify.sh" "warp://cli-agent" "$BODY"

echo '{}'
