#!/bin/bash
# Helpers for extracting prompt/response summaries from Antigravity transcript JSONL.

latest_transcript_text_for_role() {
    local transcript_path="$1"
    local role="$2"

    [ -n "$transcript_path" ] || return 0
    [ -f "$transcript_path" ] || return 0

    jq -rs --arg role "$role" '
        def text:
            if type == "string" then .
            elif type == "array" then map(text) | join(" ")
            elif type == "object" then (.text // .content // .message // empty | text)
            else ""
            end;
        def clean_user_request:
            if contains("<USER_REQUEST>") then
                try (capture("(?s)<USER_REQUEST>\n?(?<request>.*?)\n?</USER_REQUEST>").request) catch .
            else
                .
            end;

        def role_value:
            .role? // .type? // .message?.role? // .author?.role? // "";

        def matches_role($role):
            if $role == "user" then
                ((role_value | ascii_downcase) == "user")
                or ((.source? // "" | ascii_downcase) | startswith("user"))
                or ((.type? // "" | ascii_downcase) == "user_input")
            elif $role == "assistant" then
                ((role_value | ascii_downcase) == "assistant")
                or ((.source? // "" | ascii_downcase) == "model")
                or ((.type? // "" | ascii_downcase) == "planner_response")
            else
                ((role_value | ascii_downcase) == $role)
                or ((.source? // "" | ascii_downcase) == $role)
            end;

        [
            .[]
            | select(matches_role($role))
            | (.content? // .message?.content? // .text? // .prompt? // empty | text | if $role == "user" then clean_user_request else . end)
        ]
        | map(gsub("[[:space:]]+"; " ") | ltrimstr(" ") | rtrimstr(" "))
        | map(select(length > 0))
        | last // ""
    ' "$transcript_path" 2>/dev/null
}

latest_user_prompt() {
    latest_transcript_text_for_role "$1" "user"
}

latest_assistant_response() {
    local transcript_path="$1"
    local response
    response=$(latest_transcript_text_for_role "$transcript_path" "assistant")
    if [ -z "$response" ]; then
        response=$(latest_transcript_text_for_role "$transcript_path" "model")
    fi
    printf '%s' "$response"
}

latest_transcript_step_index_for_role() {
    local transcript_path="$1"
    local role="$2"

    if [ -z "$transcript_path" ] || [ ! -f "$transcript_path" ]; then
        printf '%s' "-1"
        return 0
    fi

    jq -rs --arg role "$role" '
        def matches_role($role):
            if $role == "user" then
                ((.role? // "" | ascii_downcase) == "user")
                or ((.message?.role? // "" | ascii_downcase) == "user")
                or ((.source? // "" | ascii_downcase) | startswith("user"))
                or ((.type? // "" | ascii_downcase) == "user_input")
            elif $role == "assistant" then
                ((.role? // "" | ascii_downcase) == "assistant")
                or ((.message?.role? // "" | ascii_downcase) == "assistant")
                or ((.source? // "" | ascii_downcase) == "model")
                or ((.type? // "" | ascii_downcase) == "planner_response")
            else
                false
            end;

        [.[] | select(matches_role($role)) | (.step_index // .stepIdx // -1)]
        | max // -1
    ' "$transcript_path" 2>/dev/null
}
