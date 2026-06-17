# Antigravity CLI + Warp

Official [Warp](https://warp.dev) terminal integration for [Antigravity CLI](https://github.com/google-antigravity/antigravity-cli).

## Features

### Native notifications

Get native Warp notifications when Antigravity CLI:

- completes a task
- requests permission via its `ask_permission` tool

### Session status

The plugin emits structured session events so Warp can show inline status for `agy` sessions:

- prompt submitted (turn started)
- tool completed
- permission requested / replied
- task completed

## Installation

```bash
agy plugin install https://github.com/warpdotdev/antigravity-warp
```

For local development:

```bash
./scripts/install-local.sh
```

Restart Antigravity CLI after installing or updating the plugin so new sessions load the hooks.
The local installer writes active hook entries to `~/.gemini/config/hooks.json` and stages plugin metadata under `~/.gemini/antigravity-cli/plugins/antigravity-warp`.

## Requirements

- Warp terminal
- Antigravity CLI (`agy`)
- `jq` for JSON parsing

## How it works

The plugin registers Antigravity hook scripts under `hooks/hooks.json`. Hook scripts build structured JSON payloads and send them to Warp via OSC 777 notifications with the `warp://cli-agent` title.

Antigravity supports exactly five hook events, and they require two different
config shapes in `hooks.json`:

- Non-tool hooks (`PreInvocation`, `PostInvocation`, `Stop`) must be flat
  `{"type": "command", "command": ...}` entries. If they are wrapped in the
  `{"matcher": ..., "hooks": [...]}` shape, agy logs that it is executing them
  but silently never runs the command.
- Tool hooks (`PreToolUse`, `PostToolUse`) use the wrapped
  `{"matcher": ..., "hooks": [...]}` shape.

Event mapping:

- `PreInvocation` with `invocationNum == 0` → `prompt_submit` (turn started);
  also emits `session_start` on the first turn of a conversation. Mid-turn
  invocations are ignored.
- `PreToolUse` for the `ask_permission` tool → `permission_request`. This
  script must never write to stdout: agy treats any decision-less stdout
  (including `{}`) from a `PreToolUse` hook as a deny (fail-closed).
- `PostToolUse` → `tool_complete` (or `permission_replied` for
  `ask_permission`). Events with `toolCall: null` are internal steps and are
  ignored.
- `Stop` with `fullyIdle: true` → `stop` (task completed).

Payloads include:

- protocol version
- `agent: "agy"`
- event name
- session/conversation ID
- current workspace path
- event-specific fields such as prompt, response, tool name, or permission summary

## Local testing

```bash
./tests/test-hooks.sh
agy plugin validate /Users/harryalbert/antigravity-warp
./scripts/install-local.sh
jq '.hooks | keys' ~/.gemini/config/hooks.json
```

Then restart `agy` in Warp and run a simple prompt. When finished, remove the local plugin if desired:

```bash
./scripts/uninstall-local.sh
```

## Versioning

The version in `plugin.json` is checked by the Warp client to detect outdated installations. When bumping this version, also update the matching minimum plugin version in the Warp client.

## License

MIT License — see [LICENSE](LICENSE) for details.
