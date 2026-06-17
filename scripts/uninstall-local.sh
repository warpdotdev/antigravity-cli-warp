#!/bin/bash
# Removes the local-development Antigravity CLI staging written by install-local.sh.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
ANTIGRAVITY_CLI_HOME="${ANTIGRAVITY_CLI_HOME:-$HOME/.gemini/antigravity-cli}"
GEMINI_CONFIG_HOME="${GEMINI_CONFIG_HOME:-$HOME/.gemini/config}"
PLUGIN_JSON="$REPO_ROOT/plugin.json"
SOURCE_HOOKS_JSON="$REPO_ROOT/hooks/hooks.json"

if ! command -v python3 >/dev/null 2>&1; then
    echo "python3 is required to remove the local plugin staging" >&2
    exit 1
fi

PLUGIN_NAME="$(python3 - "$PLUGIN_JSON" <<'PY'
import json
import sys

with open(sys.argv[1]) as f:
    data = json.load(f)

print(data.get("name") or data.get("id") or "antigravity-warp")
PY
)"

PLUGIN_DIR="$ANTIGRAVITY_CLI_HOME/plugins/$PLUGIN_NAME"
IMPORT_MANIFEST="$ANTIGRAVITY_CLI_HOME/import_manifest.json"
SHARED_HOOKS_JSON="$GEMINI_CONFIG_HOME/hooks.json"

rm -rf "$PLUGIN_DIR"

python3 - "$SOURCE_HOOKS_JSON" "$SHARED_HOOKS_JSON" "$REPO_ROOT" <<'PY'
import json
import sys
from pathlib import Path

source_path, destination_path, repo_root = sys.argv[1:]
destination = Path(destination_path)

if not destination.exists():
    raise SystemExit(0)

with open(source_path) as f:
    source = json.loads(f.read().replace("${extensionPath}", repo_root))

incoming_names = set()
incoming_commands = set()
for definitions in source.get("hooks", {}).values():
    for definition in definitions:
        hooks = definition.get("hooks", [definition])
        for hook in hooks:
            name = hook.get("name")
            command = hook.get("command")
            if name:
                incoming_names.add(name)
            if command:
                incoming_commands.add(command)

with open(destination) as f:
    target = json.load(f)

hooks_by_event = target.get("hooks", {})
for event, definitions in list(hooks_by_event.items()):
    kept = []
    for definition in definitions:
        if "hooks" not in definition:
            name = definition.get("name")
            command = definition.get("command")
            if name in incoming_names or command in incoming_commands:
                continue
            kept.append(definition)
            continue

        hooks = []
        for hook in definition.get("hooks", []):
            name = hook.get("name")
            command = hook.get("command")
            if name in incoming_names or command in incoming_commands:
                continue
            hooks.append(hook)
        if hooks:
            updated = dict(definition)
            updated["hooks"] = hooks
            kept.append(updated)
    if kept:
        hooks_by_event[event] = kept
    else:
        hooks_by_event.pop(event, None)

target["hooks"] = hooks_by_event
destination.write_text(json.dumps(target, indent=2) + "\n")
PY

python3 - "$IMPORT_MANIFEST" "$PLUGIN_NAME" <<'PY'
import json
import sys
from pathlib import Path

manifest_path = Path(sys.argv[1])
plugin_name = sys.argv[2]

if not manifest_path.exists():
    raise SystemExit(0)

with open(manifest_path) as f:
    data = json.load(f)

data["imports"] = [
    item for item in data.get("imports", [])
    if item.get("name") != plugin_name
]

manifest_path.write_text(json.dumps(data, indent=2) + "\n")
PY

echo "Removed local Antigravity CLI staging for $PLUGIN_NAME."
