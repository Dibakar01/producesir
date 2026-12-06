#!/bin/bash
# produceSir installer: checks what it needs, builds the app, opens it. The app's Connect button does the rest.
set -e
cd "$(dirname "$0")"

need() { command -v "$1" >/dev/null 2>&1 || PATH="$HOME/.local/bin:/opt/homebrew/bin:$PATH" command -v "$1" >/dev/null 2>&1; }
missing=0
need swift  || { echo "Missing: Apple's Command Line Tools. Run:  xcode-select --install"; missing=1; }
need uv     || { echo "Missing: uv. Get it from https://docs.astral.sh/uv/"; missing=1; }
need claude || { echo "Missing: Claude Code. Get it from https://claude.com/code"; missing=1; }
[ "$missing" = 0 ] || { echo "Install the above, then run this again."; exit 1; }

echo "Building produceSir (about a minute the first time)…"
PATH="$HOME/.local/bin:/opt/homebrew/bin:$PATH" uv sync --quiet
app/build.sh

# Optional: also use produceSir from the Claude desktop app's chat.
config="$HOME/Library/Application Support/Claude/claude_desktop_config.json"
if [ -d "$(dirname "$config")" ] && ! grep -q '"producesir"' "$config" 2>/dev/null; then
  read -r -p "Also add produceSir to the Claude desktop app? [y/N] " yes
  if [ "$yes" = y ] || [ "$yes" = Y ]; then
    UV="$(PATH="$HOME/.local/bin:/opt/homebrew/bin:$PATH" command -v uv)" python3 - "$config" "$PWD" <<'PY'
import json, os, sys
path, root = sys.argv[1], sys.argv[2]
data = json.load(open(path)) if os.path.exists(path) else {}
data.setdefault("mcpServers", {})["producesir"] = {"command": os.environ["UV"], "args": ["run", "--directory", root, "producesir"]}
json.dump(data, open(path, "w"), indent=2)
PY
    echo "Added. Quit and reopen the Claude desktop app to see it."
  fi
fi

open app/build/produceSir.app
echo "Done. Look for Sir in the menu bar and press Connect."
echo "Tip: press Connect while Ableton is closed and it switches produceSir on for you."
echo "If Ableton is already open, the panel shows the one step to do there:"
echo "  Ableton > Settings (Cmd+comma) > Tempo & MIDI > Control Surface > producesir"
