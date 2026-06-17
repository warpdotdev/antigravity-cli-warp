#!/bin/bash
# Hook script for Antigravity PreToolUse.
# Detects permission requests: agy surfaces them as ask_permission tool calls.
#
# IMPORTANT: this script must NEVER write to stdout. agy treats any
# decision-less stdout (including '{}') from a PreToolUse hook as a deny
# (fail-closed); staying silent means allow.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/should-use-structured.sh"

if ! should_use_structured; then
    printf '[DEBUG] antigravity-warp permission_request skipped: WARP_CLI_AGENT_PROTOCOL_VERSION=%s WARP_CLIENT_VERSION=%s\n' "${WARP_CLI_AGENT_PROTOCOL_VERSION:-}" "${WARP_CLIENT_VERSION:-}" >&2
    exit 0
fi

source "$SCRIPT_DIR/build-payload.sh"

INPUT=$(read_hook_input)

TOOL_NAME=$(echo "$INPUT" | jq -r '.toolCall.name // empty' 2>/dev/null)
if [ "$TOOL_NAME" != "ask_permission" ]; then
    exit 0
fi

TOOL_INPUT=$(echo "$INPUT" | jq -c '.toolCall.args // {}' 2>/dev/null)
[ -z "$TOOL_INPUT" ] && TOOL_INPUT='{}'

# ask_permission args: { Action, Reason, Target }.
ACTION=$(echo "$INPUT" | jq -r '.toolCall.args.Action // empty' 2>/dev/null)
TARGET=$(echo "$INPUT" | jq -r '.toolCall.args.Target // empty' 2>/dev/null)

SUMMARY="Wants permission"
if [ -n "$ACTION" ]; then
    SUMMARY="Wants permission: $ACTION"
    if [ -n "$TARGET" ]; then
        SUMMARY="$SUMMARY $(truncate_text "$TARGET" 120)"
    fi
fi

BODY=$(build_payload "$INPUT" "permission_request" \
    --arg summary "$SUMMARY" \
    --arg tool_name "$TOOL_NAME" \
    --argjson tool_input "$TOOL_INPUT")
printf '[DEBUG] antigravity-warp permission_request hook: session_id=%s cwd=%s action=%s target_len=%s\n' "$(input_session_id "$INPUT")" "$(input_cwd "$INPUT")" "$ACTION" "${#TARGET}" >&2
"$SCRIPT_DIR/warp-notify.sh" "warp://cli-agent" "$BODY"

exit 0
