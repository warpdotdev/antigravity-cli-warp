#!/bin/bash
# Stages this checkout as an Antigravity CLI plugin for local development.
#
# This mirrors the layout that `agy plugin import gemini` writes:
#   ~/.gemini/antigravity-cli/plugins/<plugin_name>/plugin.json
#   ~/.gemini/antigravity-cli/plugins/<plugin_name>/hooks.json
#
# Usage:
#   ./scripts/install-local.sh
#   ANTIGRAVITY_CLI_HOME=/tmp/agc ./scripts/install-local.sh

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
ANTIGRAVITY_CLI_HOME="${ANTIGRAVITY_CLI_HOME:-$HOME/.gemini/antigravity-cli}"
GEMINI_CONFIG_HOME="${GEMINI_CONFIG_HOME:-$HOME/.gemini/config}"
PLUGIN_JSON="$REPO_ROOT/plugin.json"
SOURCE_HOOKS_JSON="$REPO_ROOT/hooks/hooks.json"

require_file() {
    local path="$1"
    if [ ! -f "$path" ]; then
        echo "Missing required file: $path" >&2
        exit 1
    fi
}

require_file "$PLUGIN_JSON"
require_file "$SOURCE_HOOKS_JSON"

if ! command -v python3 >/dev/null 2>&1; then
    echo "python3 is required to stage the local plugin" >&2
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

# Older local-testing instructions used a symlink here. Replace it with the
# staged directory shape that Antigravity's Gemini import flow writes.
if [ -L "$PLUGIN_DIR" ]; then
    rm "$PLUGIN_DIR"
fi
mkdir -p "$PLUGIN_DIR"

if ! cmp -s "$PLUGIN_JSON" "$PLUGIN_DIR/plugin.json"; then
    cp "$PLUGIN_JSON" "$PLUGIN_DIR/plugin.json"
fi

# Copy hook definitions verbatim: agy only executes non-tool hooks
# (PreInvocation/PostInvocation/Stop) when they use the flat {type, command}
# format, and tool hooks (PreToolUse/PostToolUse) when they use the
# {matcher, hooks: [...]} format. Do NOT normalize between the two shapes.
python3 - "$SOURCE_HOOKS_JSON" "$PLUGIN_DIR/hooks.json" "$REPO_ROOT" <<'PY'
import json
import sys
from pathlib import Path

source_path, destination_path, repo_root = sys.argv[1:]

with open(source_path) as f:
    text = f.read()

text = text.replace("${extensionPath}", repo_root)
rendered = json.dumps(json.loads(text), indent=2) + "\n"

destination = Path(destination_path)
if not destination.exists() or destination.read_text() != rendered:
    destination.write_text(rendered)
PY

python3 - "$SOURCE_HOOKS_JSON" "$SHARED_HOOKS_JSON" "$REPO_ROOT" <<'PY'
import json
import sys
from pathlib import Path

source_path, destination_path, repo_root = sys.argv[1:]

with open(source_path) as f:
    source_text = f.read().replace("${extensionPath}", repo_root)
source = json.loads(source_text)

destination = Path(destination_path)
target = {"hooks": {}}
if destination.exists():
    with open(destination) as f:
        target = json.load(f)

target_hooks = target.setdefault("hooks", {})
incoming_by_event = {}
# Seed with hook names from older plugin versions so stale entries pointing at
# deleted scripts get cleaned up on reinstall.
incoming_names = {"warp-session-start", "warp-notification", "warp-pre-invocation"}
incoming_commands = set()

# Preserve each definition's shape exactly: flat {type, command} entries for
# non-tool hooks, {matcher, hooks: [...]} entries for tool hooks. agy silently
# no-ops non-tool hooks written in the wrapped format.
for event, definitions in source.get("hooks", {}).items():
    for definition in definitions:
        hooks = definition.get("hooks", [definition])
        for hook in hooks:
            name = hook.get("name")
            command = hook.get("command")
            if name:
                incoming_names.add(name)
            if command:
                incoming_commands.add(command)
    incoming_by_event[event] = definitions

def keep_definition(definition):
    if "hooks" not in definition:
        name = definition.get("name")
        command = definition.get("command")
        return name not in incoming_names and command not in incoming_commands

    hooks = []
    for hook in definition.get("hooks", []):
        name = hook.get("name")
        command = hook.get("command")
        if name in incoming_names or command in incoming_commands:
            continue
        hooks.append(hook)
    if not hooks:
        return None
    updated = dict(definition)
    updated["hooks"] = hooks
    return updated

for event, definitions in list(target_hooks.items()):
    kept = []
    for definition in definitions:
        result = keep_definition(definition)
        if result is True:
            kept.append(definition)
        elif result:
            kept.append(result)
    target_hooks[event] = kept

for event, definitions in incoming_by_event.items():
    target_hooks.setdefault(event, [])
    target_hooks[event].extend(definitions)

target["hooks"] = {
    event: definitions
    for event, definitions in target_hooks.items()
    if definitions
}

destination.parent.mkdir(parents=True, exist_ok=True)
rendered = json.dumps(target, indent=2) + "\n"
if not destination.exists() or destination.read_text() != rendered:
    destination.write_text(rendered)
PY

python3 - "$IMPORT_MANIFEST" "$PLUGIN_NAME" <<'PY'
import json
import sys
from datetime import datetime, timezone
from pathlib import Path

manifest_path = Path(sys.argv[1])
plugin_name = sys.argv[2]

data = {"imports": []}
if manifest_path.exists():
    with open(manifest_path) as f:
        data = json.load(f)

existing = next(
    (item for item in data.get("imports", []) if item.get("name") == plugin_name),
    {},
)
imports = [item for item in data.get("imports", []) if item.get("name") != plugin_name]
imports.append({
    "name": plugin_name,
    "source": "local-dev",
    "importedAt": existing.get("importedAt")
    or datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
    "components": ["hooks"],
})
data["imports"] = imports

manifest_path.parent.mkdir(parents=True, exist_ok=True)
rendered = json.dumps(data, indent=2) + "\n"
if not manifest_path.exists() or manifest_path.read_text() != rendered:
    manifest_path.write_text(rendered)
PY

echo "Staged $PLUGIN_NAME for local Antigravity CLI testing:"
echo "  plugin: $PLUGIN_DIR"
echo "  hooks: $SHARED_HOOKS_JSON"
echo "  manifest: $IMPORT_MANIFEST"
echo
echo "Restart agy for hooks to load."
