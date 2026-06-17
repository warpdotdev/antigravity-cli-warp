#!/bin/bash
# Tests for the Warp Antigravity CLI plugin hook scripts.

set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../scripts" && pwd)"
source "$SCRIPT_DIR/build-payload.sh"
source "$SCRIPT_DIR/transcript.sh"

PASSED=0
FAILED=0

assert_eq() {
    local test_name="$1"
    local expected="$2"
    local actual="$3"
    if [ "$expected" = "$actual" ]; then
        echo "  ✓ $test_name"
        PASSED=$((PASSED + 1))
    else
        echo "  ✗ $test_name"
        echo "    expected: $expected"
        echo "    actual:   $actual"
        FAILED=$((FAILED + 1))
    fi
}

assert_json_field() {
    local test_name="$1"
    local json="$2"
    local field="$3"
    local expected="$4"
    local actual
    actual=$(echo "$json" | jq -r "$field" 2>/dev/null)
    assert_eq "$test_name" "$expected" "$actual"
}

echo "=== build-payload.sh ==="

echo ""
echo "--- Common fields from Antigravity camelCase input ---"
PAYLOAD=$(build_payload '{"conversationId":"conv-123","workspacePaths":["/Users/alice/my-project"],"transcriptPath":"/tmp/t.jsonl"}' "stop")
assert_json_field "v is 1" "$PAYLOAD" ".v" "1"
assert_json_field "agent is agy" "$PAYLOAD" ".agent" "agy"
assert_json_field "event is stop" "$PAYLOAD" ".event" "stop"
assert_json_field "session_id extracted from conversationId" "$PAYLOAD" ".session_id" "conv-123"
assert_json_field "cwd extracted from workspacePaths" "$PAYLOAD" ".cwd" "/Users/alice/my-project"
assert_json_field "project is basename of cwd" "$PAYLOAD" ".project" "my-project"

echo ""
echo "--- Common fields from snake_case input ---"
PAYLOAD=$(build_payload '{"session_id":"sess-123","cwd":"/tmp/proj"}' "prompt_submit")
assert_json_field "session_id extracted" "$PAYLOAD" ".session_id" "sess-123"
assert_json_field "cwd extracted" "$PAYLOAD" ".cwd" "/tmp/proj"
assert_json_field "project extracted" "$PAYLOAD" ".project" "proj"

echo ""
echo "--- Extra args are merged ---"
PAYLOAD=$(build_payload '{"conversationId":"c1","workspacePaths":["/tmp/proj"]}' "stop" \
    --arg query "hello" \
    --arg response "world")
assert_json_field "query merged" "$PAYLOAD" ".query" "hello"
assert_json_field "response merged" "$PAYLOAD" ".response" "world"

echo ""
echo "--- Protocol version negotiation ---"
unset WARP_CLI_AGENT_PROTOCOL_VERSION
PAYLOAD=$(build_payload '{"conversationId":"c1","workspacePaths":["/tmp"]}' "stop")
assert_json_field "defaults to v1 when env var absent" "$PAYLOAD" ".v" "1"

export WARP_CLI_AGENT_PROTOCOL_VERSION=99
PAYLOAD=$(build_payload '{"conversationId":"c1","workspacePaths":["/tmp"]}' "stop")
assert_json_field "caps to plugin current" "$PAYLOAD" ".v" "1"

PLUGIN_CURRENT_PROTOCOL_VERSION=5
export WARP_CLI_AGENT_PROTOCOL_VERSION=3
PAYLOAD=$(build_payload '{"conversationId":"c1","workspacePaths":["/tmp"]}' "stop")
assert_json_field "uses warp version when lower" "$PAYLOAD" ".v" "3"
PLUGIN_CURRENT_PROTOCOL_VERSION=1
unset WARP_CLI_AGENT_PROTOCOL_VERSION

echo ""
echo "=== transcript.sh ==="
TRANSCRIPT=$(mktemp /tmp/agy-transcript.XXXXXX)
cat > "$TRANSCRIPT" << 'EOF'
{"type":"user","content":"write a haiku"}
{"type":"assistant","content":[{"type":"text","text":"Code flows like water"}]}
{"message":{"role":"user","content":"now make it shorter"}}
{"message":{"role":"assistant","content":[{"text":"Code flows."}]}}
EOF

assert_eq "latest user prompt" "now make it shorter" "$(latest_user_prompt "$TRANSCRIPT")"
assert_eq "latest assistant response" "Code flows." "$(latest_assistant_response "$TRANSCRIPT")"
rm -f "$TRANSCRIPT"

TRANSCRIPT=$(mktemp /tmp/agy-transcript.XXXXXX)
cat > "$TRANSCRIPT" << 'EOF'
{"step_index":0,"source":"USER_EXPLICIT","type":"USER_INPUT","status":"DONE","content":"<USER_REQUEST>\nfirst\n</USER_REQUEST>"}
{"step_index":2,"source":"MODEL","type":"PLANNER_RESPONSE","status":"DONE","content":"done"}
{"step_index":3,"source":"USER_EXPLICIT","type":"USER_INPUT","status":"DONE","content":"<USER_REQUEST>\nsecond\n</USER_REQUEST>"}
EOF

assert_eq "new prompt user step is newer" "3" "$(latest_transcript_step_index_for_role "$TRANSCRIPT" "user")"
assert_eq "new prompt assistant step is older" "2" "$(latest_transcript_step_index_for_role "$TRANSCRIPT" "assistant")"
rm -f "$TRANSCRIPT"

TRANSCRIPT=$(mktemp /tmp/agy-transcript.XXXXXX)
cat > "$TRANSCRIPT" << 'EOF'
{"step_index":0,"source":"USER_EXPLICIT","type":"USER_INPUT","status":"DONE","content":"<USER_REQUEST>\nSay OK only.\n</USER_REQUEST>\n<ADDITIONAL_METADATA>\nmetadata\n</ADDITIONAL_METADATA>"}
{"step_index":1,"source":"SYSTEM","type":"CONVERSATION_HISTORY","status":"DONE"}
{"step_index":2,"source":"MODEL","type":"PLANNER_RESPONSE","status":"DONE","content":"OK"}
EOF

assert_eq "antigravity latest user prompt" "Say OK only." "$(latest_user_prompt "$TRANSCRIPT")"
assert_eq "antigravity latest assistant response" "OK" "$(latest_assistant_response "$TRANSCRIPT")"
assert_eq "antigravity latest user step" "0" "$(latest_transcript_step_index_for_role "$TRANSCRIPT" "user")"
assert_eq "antigravity latest assistant step" "2" "$(latest_transcript_step_index_for_role "$TRANSCRIPT" "assistant")"
rm -f "$TRANSCRIPT"

echo ""
echo "=== should-use-structured.sh ==="
source "$SCRIPT_DIR/should-use-structured.sh"

unset WARP_CLI_AGENT_PROTOCOL_VERSION
unset WARP_CLIENT_VERSION
should_use_structured
assert_eq "no protocol version returns false" "1" "$?"

export WARP_CLI_AGENT_PROTOCOL_VERSION=1
unset WARP_CLIENT_VERSION
should_use_structured
assert_eq "missing WARP_CLIENT_VERSION returns false" "1" "$?"

export WARP_CLI_AGENT_PROTOCOL_VERSION=1
export WARP_CLIENT_VERSION="local"
should_use_structured
assert_eq "local build returns true" "0" "$?"

unset WARP_CLI_AGENT_PROTOCOL_VERSION
unset WARP_CLIENT_VERSION

echo ""
echo "=== Hook scripts without structured support ==="
for HOOK in on-pre-invocation.sh on-post-tool-use.sh on-stop.sh; do
    OUTPUT=$(echo '{}' | bash "$SCRIPT_DIR/$HOOK" 2>/dev/null)
    assert_eq "$HOOK outputs empty JSON without protocol version" "{}" "$OUTPUT"
done

# A PreToolUse hook must NEVER write to stdout: agy treats any decision-less
# stdout (including '{}') as a deny.
OUTPUT=$(echo '{}' | bash "$SCRIPT_DIR/on-pre-tool-use.sh" 2>/dev/null)
assert_eq "on-pre-tool-use.sh outputs nothing without protocol version" "" "$OUTPUT"

echo ""
echo "=== Hook script event gating (structured support enabled) ==="
# Enable structured mode but stub out warp-notify.sh by running scripts from a
# copy of the repo layout where warp-notify.sh records its payload instead.
STUB_ROOT=$(mktemp -d /tmp/agy-hook-stub.XXXXXX)
STUB_DIR="$STUB_ROOT/scripts"
mkdir -p "$STUB_DIR"
cp "$SCRIPT_DIR"/*.sh "$STUB_DIR/"
cp "$SCRIPT_DIR/../plugin.json" "$STUB_ROOT/plugin.json"
cat > "$STUB_DIR/warp-notify.sh" << 'EOF'
#!/bin/bash
printf '%s\n' "$2" >> "${NOTIFY_LOG:?}"
EOF
chmod +x "$STUB_DIR/warp-notify.sh"

export WARP_CLI_AGENT_PROTOCOL_VERSION=1
export WARP_CLIENT_VERSION="local"

run_hook() {
    local hook="$1"
    local input="$2"
    NOTIFY_LOG=$(mktemp /tmp/agy-notify.XXXXXX)
    export NOTIFY_LOG
    printf '%s' "$input" | bash "$STUB_DIR/$hook" > /dev/null 2>&1
    cat "$NOTIFY_LOG"
    rm -f "$NOTIFY_LOG"
}

# PreInvocation: mid-turn invocations (invocationNum > 0) emit nothing.
EVENTS=$(run_hook on-pre-invocation.sh '{"conversationId":"c1","workspacePaths":["/tmp/proj"],"invocationNum":1,"initialNumSteps":5}')
assert_eq "pre-invocation mid-turn emits nothing" "" "$EVENTS"

# PreInvocation: first invocation of first turn emits session_start + prompt_submit.
EVENTS=$(run_hook on-pre-invocation.sh '{"conversationId":"c1","workspacePaths":["/tmp/proj"],"invocationNum":0,"initialNumSteps":1}' | jq -r '.event' | paste -sd, -)
assert_eq "pre-invocation first turn emits session_start,prompt_submit" "session_start,prompt_submit" "$EVENTS"

# PreInvocation: first invocation of a later turn emits only prompt_submit.
EVENTS=$(run_hook on-pre-invocation.sh '{"conversationId":"c1","workspacePaths":["/tmp/proj"],"invocationNum":0,"initialNumSteps":7}' | jq -r '.event' | paste -sd, -)
assert_eq "pre-invocation later turn emits prompt_submit" "prompt_submit" "$EVENTS"

# PostToolUse: toolCall null (internal step) emits nothing.
EVENTS=$(run_hook on-post-tool-use.sh '{"conversationId":"c1","workspacePaths":["/tmp/proj"],"toolCall":null,"stepIdx":4}')
assert_eq "post-tool-use toolCall null emits nothing" "" "$EVENTS"

# PostToolUse: real tool call emits tool_complete.
EVENTS=$(run_hook on-post-tool-use.sh '{"conversationId":"c1","workspacePaths":["/tmp/proj"],"toolCall":{"name":"run_command","args":{"CommandLine":"ls"}}}')
assert_eq "post-tool-use emits tool_complete" "tool_complete" "$(echo "$EVENTS" | jq -r '.event')"
assert_eq "post-tool-use tool_name" "run_command" "$(echo "$EVENTS" | jq -r '.tool_name')"

# PostToolUse: ask_permission completing emits permission_replied.
EVENTS=$(run_hook on-post-tool-use.sh '{"conversationId":"c1","workspacePaths":["/tmp/proj"],"toolCall":{"name":"ask_permission","args":{}}}')
assert_eq "post-tool-use ask_permission emits permission_replied" "permission_replied" "$(echo "$EVENTS" | jq -r '.event')"

# PreToolUse: ordinary tools emit nothing and print nothing to stdout.
NOTIFY_LOG=$(mktemp /tmp/agy-notify.XXXXXX); export NOTIFY_LOG
STDOUT=$(printf '%s' '{"conversationId":"c1","toolCall":{"name":"run_command","args":{}}}' | bash "$STUB_DIR/on-pre-tool-use.sh" 2>/dev/null)
assert_eq "pre-tool-use ordinary tool stdout is empty" "" "$STDOUT"
assert_eq "pre-tool-use ordinary tool emits nothing" "" "$(cat "$NOTIFY_LOG")"
rm -f "$NOTIFY_LOG"

# PreToolUse: ask_permission emits permission_request, still no stdout.
NOTIFY_LOG=$(mktemp /tmp/agy-notify.XXXXXX); export NOTIFY_LOG
STDOUT=$(printf '%s' '{"conversationId":"c1","workspacePaths":["/tmp/proj"],"toolCall":{"name":"ask_permission","args":{"Action":"read_file","Reason":"why","Target":"/tmp/proj"}}}' | bash "$STUB_DIR/on-pre-tool-use.sh" 2>/dev/null)
PAYLOAD=$(cat "$NOTIFY_LOG")
assert_eq "pre-tool-use ask_permission stdout is empty" "" "$STDOUT"
assert_eq "pre-tool-use ask_permission emits permission_request" "permission_request" "$(echo "$PAYLOAD" | jq -r '.event')"
assert_eq "pre-tool-use ask_permission summary" "Wants permission: read_file /tmp/proj" "$(echo "$PAYLOAD" | jq -r '.summary')"
rm -f "$NOTIFY_LOG"

# Stop: fullyIdle false emits nothing.
EVENTS=$(run_hook on-stop.sh '{"conversationId":"c1","workspacePaths":["/tmp/proj"],"fullyIdle":false}')
assert_eq "stop fullyIdle=false emits nothing" "" "$EVENTS"

# Stop: fullyIdle true emits stop with transcript-derived query/response.
TRANSCRIPT=$(mktemp /tmp/agy-transcript.XXXXXX)
cat > "$TRANSCRIPT" << 'EOF'
{"step_index":0,"source":"USER_EXPLICIT","type":"USER_INPUT","status":"DONE","content":"<USER_REQUEST>\nSay OK only.\n</USER_REQUEST>"}
{"step_index":2,"source":"MODEL","type":"PLANNER_RESPONSE","status":"DONE","content":"OK"}
EOF
EVENTS=$(run_hook on-stop.sh "{\"conversationId\":\"c1\",\"workspacePaths\":[\"/tmp/proj\"],\"fullyIdle\":true,\"transcriptPath\":\"$TRANSCRIPT\"}")
assert_eq "stop emits stop event" "stop" "$(echo "$EVENTS" | jq -r '.event')"
assert_eq "stop query from transcript" "Say OK only." "$(echo "$EVENTS" | jq -r '.query')"
assert_eq "stop response from transcript" "OK" "$(echo "$EVENTS" | jq -r '.response')"
rm -f "$TRANSCRIPT"

unset WARP_CLI_AGENT_PROTOCOL_VERSION
unset WARP_CLIENT_VERSION
rm -rf "$STUB_ROOT"

echo ""
echo "=== Results: $PASSED passed, $FAILED failed ==="

if [ "$FAILED" -gt 0 ]; then
    exit 1
fi
