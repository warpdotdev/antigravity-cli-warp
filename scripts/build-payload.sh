#!/bin/bash
# Builds a structured JSON notification payload for warp://cli-agent.

# The current protocol version this plugin knows how to produce.
PLUGIN_CURRENT_PROTOCOL_VERSION=1

# Negotiate the protocol version with Warp.
# Uses min(plugin_current, warp_declared), falling back to 1 if Warp doesn't advertise a version.
negotiate_protocol_version() {
    local warp_version="${WARP_CLI_AGENT_PROTOCOL_VERSION:-1}"
    if [ "$warp_version" -lt "$PLUGIN_CURRENT_PROTOCOL_VERSION" ] 2>/dev/null; then
        echo "$warp_version"
    else
        echo "$PLUGIN_CURRENT_PROTOCOL_VERSION"
    fi
}

extract_common_field() {
    local input="$1"
    local jq_expr="$2"
    echo "$input" | jq -r "$jq_expr // empty" 2>/dev/null
}

input_session_id() {
    extract_common_field "$1" '.session_id // .sessionId // .conversationId'
}

input_cwd() {
    extract_common_field "$1" '.cwd // (.workspacePaths[0] // empty)'
}

input_transcript_path() {
    extract_common_field "$1" '.transcript_path // .transcriptPath'
}
read_hook_input() {
    local timeout_seconds="${1:-2}"
    local input=""
    IFS= read -r -t "$timeout_seconds" -d '' input || true
    printf '%s' "$input"
}

build_payload() {
    local input="$1"
    local event="$2"
    shift 2

    local protocol_version
    protocol_version=$(negotiate_protocol_version)

    local session_id cwd project
    session_id=$(input_session_id "$input")
    cwd=$(input_cwd "$input")
    project=""
    if [ -n "$cwd" ]; then
        project=$(basename "$cwd")
    fi

    jq -nc \
        --argjson v "$protocol_version" \
        --arg agent "agy" \
        --arg event "$event" \
        --arg session_id "$session_id" \
        --arg cwd "$cwd" \
        --arg project "$project" \
        "$@" \
        '{v:$v, agent:$agent, event:$event, session_id:$session_id, cwd:$cwd, project:$project} + $ARGS.named'
}

truncate_text() {
    local text="$1"
    local limit="${2:-200}"
    if [ -n "$text" ] && [ ${#text} -gt "$limit" ]; then
        local prefix_len=$((limit - 3))
        text="${text:0:$prefix_len}..."
    fi
    printf '%s' "$text"
}
