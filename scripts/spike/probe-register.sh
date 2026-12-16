#!/bin/bash
# Spike E0: register (or remove) the probe MCP server in one profile.
#
#   scripts/spike/probe-register.sh add    <profile> [claude|chatgpt]
#   scripts/spike/probe-register.sh remove <profile> [claude|chatgpt]
#
# Each config source gets its own lane tag, so probe.log shows which file a
# surface read: <profile>/desktop (claude_desktop_config.json),
# <profile>/code (Claude Code's config), <profile>/codex (config.toml).
# Claude Code and Codex are changed through their own `mcp` commands. Claude
# Desktop's JSON is edited directly, with a backup, and only while that
# profile isn't running. Throwaway spike code: only for the Spike profiles.
set -euo pipefail

action=${1:?add or remove}
name=${2:?profile name}
provider=${3:-claude}
case "$name" in Spike*) ;; *) echo "refusing: only Spike* profiles" >&2; exit 2 ;; esac

spike_dir="$HOME/Library/Application Support/Lanes/spike"
profiles="$HOME/Library/Application Support/Lanes/profiles"
probe="$spike_dir/probe-mcp.py"
py=/usr/bin/python3
mkdir -p "$spike_dir"
cp "$(dirname "$0")/probe-mcp.py" "$probe"

if [ "$provider" = chatgpt ]; then
  ref="chatgpt:$name"
  if [ "$action" = add ]; then
    lanes codex "$ref" -- mcp add lanes_probe --env "LANES_PROBE_LANE=$name/codex" -- "$py" -I "$probe"
  else
    lanes codex "$ref" -- mcp remove lanes_probe
  fi
  exit 0
fi

# Claude Code (the profile's CLAUDE_CONFIG_DIR, also used by its Code and Cowork tabs)
if [ "$action" = add ]; then
  lanes claude "$name" -- mcp add lanes-probe -s user -e "LANES_PROBE_LANE=$name/code" -- "$py" -I "$probe"
else
  lanes claude "$name" -- mcp remove -s user lanes-probe || true
fi

# Claude Desktop (claude_desktop_config.json in the profile folder)
dir="$profiles/$name"
if pgrep -f -- "--user-data-dir=$dir" >/dev/null 2>&1; then
  echo "Claude $name is running: quit it, then run this again for Desktop's config." >&2
  exit 1
fi
cfg="$dir/claude_desktop_config.json"
[ -f "$cfg" ] && cp "$cfg" "$cfg.spike-bak"
"$py" -I - "$cfg" "$action" "$name/desktop" "$probe" <<'PY'
import json, os, sys
cfg, action, lane, probe = sys.argv[1:]
d = json.load(open(cfg)) if os.path.exists(cfg) else {}
servers = d.setdefault("mcpServers", {})
if action == "add":
    servers["lanes-probe"] = {"command": "/usr/bin/python3", "args": ["-I", probe],
                              "env": {"LANES_PROBE_LANE": lane}}
else:
    servers.pop("lanes-probe", None)
json.dump(d, open(cfg, "w"), indent=2)
print(f"Claude Desktop: lanes-probe {'added to' if action == 'add' else 'removed from'} {cfg}")
PY
