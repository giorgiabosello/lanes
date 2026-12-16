#!/usr/bin/env python3
"""Spike Track 1: `lanes migrate <from> <to> --dry-run`, as a prototype.

Prints what would move from one lane to another (copy, translate, by hand, or
skip, and why) and writes nothing. Secrets are never printed: env and header
values are counted, not shown.

    scripts/spike/migrate.py chatgpt:Spike Spike      # ChatGPT -> Claude
    scripts/spike/migrate.py Spike chatgpt:Spike      # Claude -> ChatGPT

Throwaway spike code: not shipped with Lanes.
"""
import glob
import json
import os
import re
import subprocess
import sys

HOME = os.path.expanduser("~")
PROFILES = f"{HOME}/Library/Application Support/Lanes/profiles"
VENDOR_MARKERS = ("/Applications/ChatGPT.app/", "/Applications/Claude.app/",
                  "/Lanes/apps/", "CODEX_CLI_PATH", "NODE_REPL_")


def find_profile(ref):
    provider, _, name = ref.rpartition(":")
    provider = provider or "claude"
    for d in sorted(os.listdir(PROFILES)):
        path = os.path.join(PROFILES, d)
        p = open(f"{path}/.lanes-provider").read().strip() if os.path.exists(f"{path}/.lanes-provider") else "claude"
        n = open(f"{path}/.lanes-name").read().strip() if os.path.exists(f"{path}/.lanes-name") else d
        if p == provider and n == name:
            return provider, name, path
    sys.exit(f"no {provider} profile named {name!r}")


def is_vendor(server):
    blob = json.dumps(server)
    return any(m in blob for m in VENDOR_MARKERS)


def hidden_values_note(server):
    env = server.get("env") or {}
    headers = server.get("headers") or server.get("http_headers") or {}
    bits = []
    if env:
        bits.append(f"{len(env)} env value(s)")
    if headers:
        bits.append(f"{len(headers)} header(s)")
    return f" · carries {', '.join(bits)}, copied but never shown" if bits else ""


def skill_dirs(root):
    return sorted(os.path.dirname(p) for p in glob.glob(f"{root}/*/SKILL.md")
                  if "/.system/" not in p)


# ---------- readers ----------

def read_chatgpt(ref, path):
    home = f"{path}/codex-home"
    out = subprocess.run(["lanes", "codex", ref, "--", "mcp", "list", "--json"],
                         capture_output=True, text=True)
    servers = []
    for s in json.loads(out.stdout or "[]"):
        t = s["transport"]
        servers.append({"name": s["name"], "enabled": s["enabled"], "type": t.get("type"),
                        "command": t.get("command"), "args": t.get("args") or [],
                        "env": t.get("env") or {}, "env_vars": t.get("env_vars") or [],
                        "url": t.get("url"), "headers": t.get("http_headers") or {}})
    toml = open(f"{home}/config.toml").read() if os.path.exists(f"{home}/config.toml") else ""
    return {
        "mcp": servers,
        "instructions": f"{home}/AGENTS.md" if os.path.exists(f"{home}/AGENTS.md") else None,
        "skills": skill_dirs(f"{home}/skills"),
        "shared_skills": skill_dirs(f"{HOME}/.agents/skills"),
        "agents": sorted(glob.glob(f"{home}/agents/*.toml")),
        "hooks": os.path.exists(f"{home}/hooks.json"),
        "plugins": re.findall(r'^\[plugins\."([^"]+)"\]', toml, re.M),
    }


def read_claude(path):
    cfg = f"{path}/claude-config"
    desk = f"{path}/claude_desktop_config.json"
    dj = json.load(open(desk)) if os.path.exists(desk) else {}
    cj = json.load(open(f"{cfg}/.claude.json")) if os.path.exists(f"{cfg}/.claude.json") else {}
    settings = json.load(open(f"{cfg}/settings.json")) if os.path.exists(f"{cfg}/settings.json") else {}

    def norm(name, s, where):
        kind = s.get("type") or ("http" if s.get("url") else "stdio")
        return {"name": name, "where": where, "type": kind, "command": s.get("command"),
                "args": s.get("args") or [], "env": s.get("env") or {}, "url": s.get("url"),
                "headers": s.get("headers") or {}, "enabled": True}
    servers = [norm(n, s, "Desktop") for n, s in dj.get("mcpServers", {}).items()]
    seen = {s["name"] for s in servers}
    # The same server in both files is one server (the Code tab loads both, see E0).
    servers += [norm(n, s, "Claude Code") for n, s in cj.get("mcpServers", {}).items() if n not in seen]
    ext = f"{path}/Claude Extensions"
    return {
        "mcp": servers,
        "extensions": sorted(os.listdir(ext)) if os.path.isdir(ext) else [],
        "instructions": f"{cfg}/CLAUDE.md" if os.path.exists(f"{cfg}/CLAUDE.md") else None,
        "skills": skill_dirs(f"{cfg}/skills"),
        "commands": sorted(glob.glob(f"{cfg}/commands/**/*.md", recursive=True)),
        "agents": sorted(glob.glob(f"{cfg}/agents/*.md")),
        "hooks": bool(settings.get("hooks")),
        "plugins": sorted(settings.get("enabledPlugins", {}).keys()),
        "memory": sorted(glob.glob(f"{cfg}/projects/*/memory/*.md")),
    }


# ---------- plans ----------

def plan_chatgpt_to_claude(src, dst_path):
    cfg = f"{dst_path}/claude-config"
    plan = []
    for s in src["mcp"]:
        n = s["name"]
        if is_vendor(s):
            plan.append(("skip", f"MCP {n}", "part of the ChatGPT app itself"))
        elif not s["enabled"]:
            plan.append(("skip", f"MCP {n}", "disabled in the source"))
        elif s["type"] == "stdio":
            note = hidden_values_note(s)
            if s["env_vars"]:
                note += f" · {len(s['env_vars'])} variable(s) read from the shell: must exist for the app too"
            plan.append(("translate", f"MCP {n} (stdio)",
                         f"→ claude_desktop_config.json mcpServers (chat + Code tab). Not also in "
                         f"claude-config, or the Code tab sees it twice (E0){note}"))
        else:
            plan.append(("by hand", f"MCP {n} ({s['type']})",
                         "remote server: add it as a claude.ai connector (Settings → Connectors), "
                         f"it then follows the account{hidden_values_note(s)}"))
    if src["instructions"]:
        exists = os.path.exists(f"{cfg}/CLAUDE.md")
        plan.append(("skip" if exists else "translate", "AGENTS.md",
                     "CLAUDE.md already there: show a diff instead" if exists else
                     "→ claude-config/CLAUDE.md, with Codex → Claude wording (as Codex does the other way)"))
    for d in src["skills"]:
        plan.append(("copy", f"skill {os.path.basename(d)}", "→ claude-config/skills/ (SKILL.md is the same format)"))
    for d in src["shared_skills"]:
        plan.append(("copy", f"skill {os.path.basename(d)} (~/.agents/skills, shared by every ChatGPT lane)",
                     "→ claude-config/skills/"))
    for a in src["agents"]:
        plan.append(("translate", f"subagent {os.path.basename(a)}",
                     "TOML → claude-config/agents/*.md (developer_instructions → body)"))
    if src["hooks"]:
        plan.append(("by hand", "hooks.json", "event names differ; list them in the guide"))
    builtin = [p for p in src["plugins"] if p.endswith(("@openai-bundled", "@openai-primary-runtime"))]
    if builtin:
        plan.append(("skip", f"{len(builtin)} built-in plugins", "part of the ChatGPT app (documents, pdf, browser…)"))
    for p in src["plugins"]:
        if p not in builtin:
            plan.append(("account", f"plugin {p}", "comes with the ChatGPT account; look for a Claude equivalent"))
    return plan


def plan_claude_to_chatgpt(src, dst_path):
    home = f"{dst_path}/codex-home"
    plan = [("note", "Codex's own importer (/import)",
             "covers Claude Code's CLAUDE.md, .claude.json MCP, skills, commands, subagents, hooks and "
             "plugins, but reads only $HOME/.claude: Lanes must run it with HOME pointing at a shim "
             "that links .claude → this lane's claude-config")]
    for s in src["mcp"]:
        n = s["name"]
        if is_vendor(s):
            plan.append(("skip", f"MCP {n}", "part of the Claude app itself"))
        elif s["where"] == "Desktop":
            plan.append(("translate", f"MCP {n} (Desktop, {s['type']})",
                         "Codex never reads claude_desktop_config.json: Lanes adds it with "
                         f"`codex mcp add`{hidden_values_note(s)}"))
        else:
            plan.append(("codex /import", f"MCP {n} (Claude Code, {s['type']})",
                         "SSE servers and ${…} in command/args/url are dropped by Codex" + hidden_values_note(s)))
    for e in src["extensions"]:
        plan.append(("by hand", f"extension {e}", "a .mcpb bundle: no Codex equivalent, list it in the guide"))
    if src["instructions"]:
        plan.append(("codex /import", "CLAUDE.md", f"→ {home}/AGENTS.md, only if empty"))
    for d in src["skills"]:
        plan.append(("copy", f"skill {os.path.basename(d)}",
                     "→ codex-home/skills/. Not via /import: with Lanes' CODEX_HOME it writes to "
                     "<profile>/.agents/skills, which Codex doesn't read"))
    for c in src["commands"]:
        plan.append(("codex /import", f"command {os.path.basename(c)}", "becomes a skill (same path caveat)"))
    for a in src["agents"]:
        plan.append(("codex /import", f"subagent {os.path.basename(a)}", "model, tools and color are dropped"))
    if src["hooks"]:
        plan.append(("codex /import", "hooks", "command hooks only"))
    for p in src["plugins"]:
        plan.append(("codex /import", f"plugin {p}", "installed from the matching marketplace"))
    if src["memory"]:
        plan.append(("codex /import", f"{len(src['memory'])} memory file(s)",
                     "behind the off-by-default flag external_agent_memory_import"))
    return plan


def main():
    args = [a for a in sys.argv[1:] if a != "--dry-run"]
    if len(args) != 2:
        sys.exit(__doc__)
    sp, sn, spath = find_profile(args[0])
    dp, dn, dpath = find_profile(args[1])
    if sp == dp:
        sys.exit("same app on both sides: nothing to translate (copying a lane is another feature)")
    if sp == "chatgpt":
        plan = plan_chatgpt_to_claude(read_chatgpt(args[0], spath), dpath)
    else:
        plan = plan_claude_to_chatgpt(read_claude(spath), dpath)
    print(f"Dry run: {sp} {sn} → {dp} {dn}. Nothing is written.\n")
    width = max(len(i[1]) for i in plan)
    for action, item, why in plan:
        print(f"  {action:<13} {item:<{width}}  {why}")
    counts = {}
    for a, _, _ in plan:
        counts[a] = counts.get(a, 0) + 1
    print("\n" + " · ".join(f"{v} {k}" for k, v in counts.items()))


if __name__ == "__main__":
    main()
