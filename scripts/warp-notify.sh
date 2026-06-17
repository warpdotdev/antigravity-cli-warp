#!/bin/bash
# Warp notification utility using OSC escape sequences.
# Usage: warp-notify.sh <title> <body>

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/should-use-structured.sh"

# Only emit notifications when we've confirmed the Warp build can render them.
if ! should_use_structured; then
    printf '[DEBUG] antigravity-warp notify skipped: WARP_CLI_AGENT_PROTOCOL_VERSION=%s WARP_CLIENT_VERSION=%s\n' "${WARP_CLI_AGENT_PROTOCOL_VERSION:-}" "${WARP_CLIENT_VERSION:-}" >&2
    exit 0
fi

TITLE="${1:-Notification}"
BODY="${2:-}"
EVENT=$(printf '%s' "$BODY" | jq -r '.event // "unknown"' 2>/dev/null)

# OSC 777 format: \033]777;notify;<title>;<body>\007
# Write directly to /dev/tty to ensure it reaches the terminal.
if printf '\033]777;notify;%s;%s\007' "$TITLE" "$BODY" > /dev/tty 2>/dev/null; then
    printf '[DEBUG] antigravity-warp notify sent: title=%s event=%s body_bytes=%s tty=/dev/tty\n' "$TITLE" "$EVENT" "${#BODY}" >&2
else
    printf '[DEBUG] antigravity-warp notify failed: title=%s event=%s body_bytes=%s tty=/dev/tty\n' "$TITLE" "$EVENT" "${#BODY}" >&2
fi
