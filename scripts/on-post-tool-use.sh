#!/bin/bash
# Hook script for Antigravity PostToolUse.
# Signals to Warp that a tool call completed and agy is running again.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/should-use-structured.sh"

if ! should_use_structured; then
    printf '[DEBUG] antigravity-warp tool_complete skipped: WARP_CLI_AGENT_PROTOCOL_VERSION=%s WARP_CLIENT_VERSION=%s\n' "${WARP_CLI_AGENT_PROTOCOL_VERSION:-}" "${WARP_CLIENT_VERSION:-}" >&2
    echo '{}'
    exit 0
fi

source "$SCRIPT_DIR/build-payload.sh"

INPUT=$(read_hook_input)

TOOL_NAME=$(echo "$INPUT" | jq -r '.toolCall.name // empty' 2>/dev/null)

# agy also fires PostToolUse with toolCall:null after internal (non-tool)
# steps, including mid-turn planner steps. Those carry no signal for Warp.
if [ -z "$TOOL_NAME" ]; then
    echo '{}'
    exit 0
fi

# ask_permission completing means the user answered the permission prompt.
EVENT="tool_complete"
if [ "$TOOL_NAME" = "ask_permission" ]; then
    EVENT="permission_replied"
fi

BODY=$(build_payload "$INPUT" "$EVENT" \
    --arg tool_name "$TOOL_NAME")
printf '[DEBUG] antigravity-warp %s hook: session_id=%s cwd=%s tool_name=%s\n' "$EVENT" "$(input_session_id "$INPUT")" "$(input_cwd "$INPUT")" "$TOOL_NAME" >&2
"$SCRIPT_DIR/warp-notify.sh" "warp://cli-agent" "$BODY"

echo '{}'
