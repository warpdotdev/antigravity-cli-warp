#!/bin/bash
# Hook script for Antigravity Stop.
# Fires when a turn finishes; sends a structured Warp notification so the
# session transitions to Success.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/should-use-structured.sh"

if ! should_use_structured; then
    printf '[DEBUG] antigravity-warp stop skipped: WARP_CLI_AGENT_PROTOCOL_VERSION=%s WARP_CLIENT_VERSION=%s\n' "${WARP_CLI_AGENT_PROTOCOL_VERSION:-}" "${WARP_CLIENT_VERSION:-}" >&2
    echo '{}'
    exit 0
fi

source "$SCRIPT_DIR/build-payload.sh"
source "$SCRIPT_DIR/transcript.sh"

INPUT=$(read_hook_input)

# fullyIdle is false for intermediate executions (e.g. background subagents);
# only report success once the trajectory is fully idle.
# Note: jq's `//` treats false as missing, so test for false explicitly.
FULLY_IDLE=$(echo "$INPUT" | jq -r 'if .fullyIdle == false then "false" else "true" end' 2>/dev/null)
if [ "$FULLY_IDLE" = "false" ]; then
    printf '[DEBUG] antigravity-warp stop skipped: fullyIdle=false session_id=%s\n' "$(input_session_id "$INPUT")" >&2
    echo '{}'
    exit 0
fi

TRANSCRIPT_PATH=$(input_transcript_path "$INPUT")
QUERY=$(latest_user_prompt "$TRANSCRIPT_PATH")
RESPONSE=$(latest_assistant_response "$TRANSCRIPT_PATH")

QUERY=$(truncate_text "$QUERY" 200)
RESPONSE=$(truncate_text "$RESPONSE" 200)

BODY=$(build_payload "$INPUT" "stop" \
    --arg query "$QUERY" \
    --arg response "$RESPONSE" \
    --arg transcript_path "$TRANSCRIPT_PATH")
printf '[DEBUG] antigravity-warp stop hook: session_id=%s cwd=%s query_len=%s response_len=%s transcript_path=%s\n' "$(input_session_id "$INPUT")" "$(input_cwd "$INPUT")" "${#QUERY}" "${#RESPONSE}" "$TRANSCRIPT_PATH" >&2
"$SCRIPT_DIR/warp-notify.sh" "warp://cli-agent" "$BODY"

echo '{}'
