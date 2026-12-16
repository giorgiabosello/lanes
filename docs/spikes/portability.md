# Spike: moving and sharing between Claude and ChatGPT lanes

Status: **done** (2026-12-09) · Timebox: **5 working days** · Branch: `pego/spike-portability`

## Why

User feedback (Dec 2026): *"Half my company is on GPT and half on Claude. I'd
like to move everyone to Claude, but exporting memory is made hard."*

Lanes already runs a Claude lane and a ChatGPT lane for the same person side
by side, and it owns each lane's folder. The spike checks how far that can
go toward three things:

1. **Config portability**: MCP servers, skills, agent instructions, plus a
   guide for whatever stays server-side.
2. **Shared memory**: one memory that lanes of the same person read and write.
3. **Cross-session context**: from a ChatGPT lane, ask about something
   discussed in a Claude lane, and the other way round.

Each track ends with a verdict: **go for 1.1**, **later**, or **no**, with
an effort estimate.

## Already found (desk check, 2026-12-04)

These come from the profiles on this Mac. Only layout and schemas were
read, never contents.

**Claude lane** (`profiles/<name>/`)
- `claude_desktop_config.json`: Claude Desktop's local MCP servers (`mcpServers`).
- `Claude Extensions/`: installed desktop extensions (.mcpb).
- `claude-config/` (CLAUDE_CONFIG_DIR): Claude Code's `.claude.json` (MCP),
  `plugins/`, `skills/`, `CLAUDE.md`, and transcripts in `projects/<cwd>/*.jsonl`.
- `local-agent-mode-sessions/`: sessions of the local agent runtime (the former Cowork, now part of chat and the Code tab), including a `skills-plugin`.
- Chats in Claude Desktop are server-side. IndexedDB is only a cache and is
  **off limits**.

**ChatGPT lane** (`profiles/<name>/codex-home/`, CODEX_HOME)
- `config.toml` has `[mcp_servers.*]`, and the app already runs a local
  stdio server there (`node_repl`). So **the ChatGPT app does load local MCP
  servers**, at least for its agent side. Whether chat mode sees them is
  question E0.
- `skills/`, `plugins/`, and `AGENTS.md` (Codex's instructions file).
- `state_5.sqlite` → `threads` (title, cwd, `rollout_path`), with
  transcripts in `sessions/YYYY/MM/DD/*.jsonl`. A lane used only for chat has
  0 threads, so **ChatGPT chat conversations are not local**. Only
  agent/Codex threads are.
- `memories_1.sqlite` → `stage1_outputs(thread_id, raw_memory,
  rollout_summary, …)`. These are Codex's own local memories, generated per
  thread.
- The SQLite files can't be opened read-only while the app runs (WAL). Read
  a copy, or open with `?immutable=1`.

**OpenAI already ships a Claude → Codex migration.** The Codex binary
inside ChatGPT.app has `external_agent_config_migration`,
`external_agent_memory_import` (a feature flag), `external_agent_session_imports`
with `external_agent_session_source_path`, plus strings for `CLAUDE.md` and
`mcpServers`, and `state_5.sqlite` has an `external_agent_config_imports`
table. In short, it imports Claude config, memory and **sessions**. Codex
is open source, so we can read exactly what it does. On the other side,
Claude Code knows `AGENTS.md` and `.codex/config.toml`; what it does with
them is to be checked.

That shifts the question. One direction may already be partly covered, and
Lanes' value could be **pointing those tools at the right lane** (they
probably assume `~/.claude` and `~/.codex`) plus filling the reverse
direction.

## Rules for the spike

- **Same color by default, other colors only with the user's OK in Lanes.**
  Lanes of the same color share freely. To cross colors (for example, from
  Claude Personal, read a chat in Claude Work), the user has to approve in a
  **Lanes dialog, not in the chat**. A model saying "the user asked" proves
  nothing: a prompt injection in one lane could say the same and pull data
  out of another. See "Crossing colors" below.
- **Read-only on vendor files.** Never write to an app's SQLite or
  transcripts. Writes go only to documented config files (MCP config,
  skills, instructions), and only after a dry run.
- **No scraping and no web caches.** Server-side data comes only from
  official exports or from the model through MCP.
- **No content in logs.** Like today's link routing: count and name things,
  never print them.
- **Throwaway profiles.** Experiments run on new `Spike` lanes (one Claude,
  one ChatGPT, same color), never on real ones.
- **Formats are undocumented and will change.** Every reader records the
  app version it was checked against.

## E0 (day 1, gate): which surfaces see a local MCP server?

A probe stdio MCP server (`scripts/spike/probe-mcp`) with one tool,
`lanes_probe`, that returns a marker. It logs each call with the client's
`clientInfo` name and the time.

Register it in the Spike lanes and test:

| Surface | Config | Loads? | Model calls it? | Prompts? |
|---|---|---|---|---|
| Claude Desktop chat (Cowork is now part of it) | `claude_desktop_config.json`, announced to the cloud chat by `localMcpBridge` | ✔ | ✔ `lane=Spike/desktop`, **once no other lane on the same account was running** (see below) | none |
| Claude Desktop Code tab | **both** files: `claude_desktop_config.json` (via `local-agent-mode-…`, tag `Spike/desktop`) and `claude-config/.claude.json` (bundled claude-code 2.1.331, tag `Spike/code`) | ✔ both | ✔ used the **Desktop** copy: `LANES-PROBE-OK lane=Spike/desktop` | none: auto mode |
| Claude Code (`lanes claude`) | `claude-config/.claude.json` (2.1.336) | ✔ | ✔ `lane=Spike/code` | none: auto mode |
| ChatGPT app chat | none | ✘: chat has no local MCP. It offers **"Continua in Work"**, which hands off to agent mode in one click | ✘ | |
| ChatGPT app agent ("Work") | `codex-home/config.toml` (codex-mcp-client 0.171) | ✔ | ✔ `LANES-PROBE-OK lane=Spike/codex` | none seen |
| Codex CLI (`lanes codex`) | `codex-home/config.toml` | ✔ | ✔ `lane=Spike/codex` | none seen |

**Readout, 2026-12-04, first pass**
- **Both desktop apps load a server registered by Lanes, with no prompt.**
  On Claude it's Desktop's own config. On ChatGPT it's the agent side
  ("Work"), through the lane's `config.toml`.
- **ChatGPT chat can't reach local MCP**, but it hands off to Work by
  itself, and Work called the tool. So the ChatGPT side of Tracks 2 and 3
  works in Work mode, one click away from chat.
- **The Code tab sees the server twice**, once from each config file. Lanes
  must register a server in **one** place per surface: Desktop's config
  for the app (chat and Code tab), and `claude-config` only for
  `lanes claude` in the terminal. If it also lands in `claude-config`, the
  Code tab ends up with two copies. Which copy wins with two different
  versions: to find out.
- **Cowork is gone as a separate mode.** Its agent runtime
  (`local-agent-mode`) now runs inside chat and the Code tab. Its folder
  `local-agent-mode-sessions/` is still there and still matters for
  Track 3.
- **Claude chat works, unless two lanes share an account.** Chat runs in
  the cloud and reaches the Mac through `localMcpBridge`, which announces
  each lane's local servers. Lanes on the **same account** share one device
  identity (`ant-device-registry.json` was identical for Spike and
  a second, everyday lane on the same account), so the last lane to announce wins. The other lane, with no servers,
  announced an empty group at 12:09:14 (main.log), and Spike's chat saw
  `localMcpServers` empty. With the other lane quit and Spike relaunched, chat
  called the probe (12:28).
  - For Tracks 2 and 3 this is fine: Lanes means one account per lane.
  - For Lanes in general: two lanes on one account collide on everything
    that goes through the remote device, Remote Control included. Lanes
    could spot it, since the registry files are equal, and warn.
  - Claude Desktop's logs (`~/Library/Logs/Claude/`) are shared by every
    clone, so they mix lanes. Read them with care.
- **The ChatGPT lane brought plugins it was never given**, such as
  `superpowers`, in `codex-home/plugins/cache/openai-curated-remote/`.
  ChatGPT plugins seem to follow the account, not the folder. That
  matters for Track 1: they move with the sign-in and don't need copying.
- Clients ask for `server/discover` (Claude Code, Codex) and
  `resources/list` / `resources/templates/list` (Codex). A real Lanes server
  should answer all of them, even with empty results.

**Setup (done 2026-12-04)**
- Profiles: `Spike` on Claude and on ChatGPT, both amber, plus `Spike B` on
  Claude in coral for the color-crossing tests. All three are created but
  signed in on 2026-12-04.
- The probe is installed in `Lanes/spike/` and registered with
  `scripts/spike/probe-register.sh`. Each config source has its own tag:
  `Spike/desktop`, `Spike/code` and `Spike/codex`. The tag in the log shows
  which file a surface read.
- To read the results, run `scripts/spike/probe-report.py`. It prints one
  row per tag and client, with how many times the server started, listed
  its tools and was called.
- In each surface, ask *"run the Lanes probe"*. The reply must contain
  `LANES-PROBE-OK` and the right tag.

**Notes so far**
- Claude Code 2.1.336 sends `server/discover` before `initialize`, and falls
  back to `initialize` when the server doesn't know it. Any Lanes server
  should support both.
- `claude mcp add --web` adds a server as a **claude.ai connector**, which
  is server-side and reaches every Claude surface of the account. That
  belongs in Track 1: it may be the one way to give Claude chat a
  connector without touching local files. It only works for HTTP servers.

**Gate:** if ChatGPT chat can't reach a local server, Tracks 2 and 3 cover
only the agent side of ChatGPT, and the pitch has to say so.

## Track 1: config portability (1.5 days)

**Questions**
- What does Codex's `external_agent_*` migration read? Which paths, which
  mappings (MCP, skills, CLAUDE.md, memory, sessions)? How is it triggered?
  Does it accept a different source dir such as a lane's `claude-config/`?
- Is there anything for ChatGPT → Claude?
- For each kind of item, can it move automatically, with a translation, or
  only by hand?

**Work**
- Read the `openai/codex` source for `external_agent_*`.
- Build a mapping table for each item:
  - MCP stdio and http: command, args, env, url, headers.
  - Remote OAuth connectors: server-side, so list them for the guide only.
  - Skills: `SKILL.md` frontmatter differences.
  - Instructions: `@file` imports in CLAUDE.md compared with AGENTS.md
    nesting.
  - Plugins: not portable, so list them only.
- Prototype `lanes migrate <from> <to> --dry-run`: it prints the plan
  (copy, translate, skip because of X) and writes nothing.
- Draft a migration guide for the server-side items:
  - Memories: the prompt that lists them, then Claude's import.
  - Custom GPTs → Projects.
  - Chat exports.
  - What the admin can do on Team or Enterprise plans.

**Go if** at least 80% of the MCP servers and skills in real configs
translate without hand edits, and secrets in `env` are copied but never
shown or logged.

### Findings (2026-12-04)

**Codex's Claude importer** is the crate `codex-rs/external-agent-migration`,
read at openai/codex f5089a5.
- **How it's triggered:** `/import` in the Codex TUI, or the app-server
  methods `externalAgentConfig/detect` and `externalAgentConfig/import`.
  There's no CLI subcommand. It can be re-run: each run offers only what's
  still missing, and it never overwrites.
- **What it imports from Claude Code:**
  - `CLAUDE.md` → `AGENTS.md`, rewriting "Claude" to "Codex". Only if
    `AGENTS.md` is empty or missing, and without following `@imports`.
  - MCP servers from `.claude.json` and `.mcp.json`. It handles stdio and
    http, drops SSE, and drops any server with `${…}` in its command, args
    or url.
  - Skills, commands (which become skills), subagents (model, tools and
    color are dropped), command hooks, and plugins with their marketplaces.
  - From `settings.json`, only `env` and `sandbox`.
  - Memory: `projects/*/memory/*.md`, behind the flag
    `external_agent_memory_import`, which is off by default.
  - Sessions: Claude Code `projects/*/*.jsonl` from the last 30 days, at
    most 50. They become Codex threads with text and tool notes, without
    thinking.
- **What it never reads:** `claude_desktop_config.json`, Desktop
  extensions, and anything server-side.
- **Secrets** are copied in plaintext: env, literal headers, settings `env`.
  A `${VAR}` reference is turned into an env-var reference instead.
- **Where it looks:** only `$HOME/.claude` and `$HOME/.claude.json`. It
  ignores `CLAUDE_CONFIG_DIR`, and no request parameter changes the path.
  To use it per lane, Lanes would run it with `HOME` pointing at a shim
  that links `.claude` → `claude-config` and `.claude.json` →
  `claude-config/.claude.json`. With `CLAUDE_CONFIG_DIR`, `.claude.json`
  does live inside the config dir; checked on `Spike`.
- **Bug with a non-default `CODEX_HOME`:** imported skills go to
  `<parent of CODEX_HOME>/.agents/skills`, but Codex reads
  `$CODEX_HOME/skills` and `~/.agents/skills`. For a Lanes lane they'd land
  in `<profile>/.agents/skills`, where nothing reads them. Worth reporting
  upstream. Until then, Lanes copies skills itself.
- **Nothing goes from Codex to Claude.** For the user who wrote in, a
  company moving to Claude, that's the direction that matters, and nobody
  covers it.

**Real configs.** Inventory of names and types only, on this Mac:
- The two real Claude lanes have no local MCP servers, skills or
  instructions at all.
- The ChatGPT lanes only have the app's own servers (`node_repl`,
  `cua_repl`, `codex_app`) and 10 built-in plugins.
- `~/.claude` holds plugins, hooks, 4 auto-memory files and 31 transcripts.

For a typical user, then, **what matters is server-side**: connectors,
Projects or GPTs, memory, chats. Local config matters for developers.

**Prototype:** `scripts/spike/migrate.py <from> <to>`, dry run only. It
works in both directions on the Spike lanes, with fixtures (a skill,
instructions, a command, a remote server).
- **ChatGPT → Claude:**
  - Stdio MCP servers are translated into `claude_desktop_config.json`.
  - Remote servers are left by hand: they become a claude.ai connector.
  - `AGENTS.md` → `CLAUDE.md`.
  - Skills are copied as they are. SKILL.md is the same format on both.
  - Subagents are translated from TOML to md.
  - The app's own servers and built-in plugins are skipped.
- **Claude → ChatGPT:**
  - Most of it is delegated to `/import` through the HOME shim.
  - Lanes adds Desktop's MCP servers with `codex mcp add`, because the
    importer never reads them.
  - Lanes copies skills to `codex-home/skills` itself, to work around the
    path bug.
- Secrets are counted, never printed.

**Open:**
- The migration guide for the server-side items.
- Verdict: see the end of the spike.

## Track 2: shared memory (1.5 days)

**Questions**
- Should Lanes build a **new store**, **bridge the native local ones**
  (Codex `memories_1.sqlite`, Claude Code's auto-memory `.md` files), or
  both? Native memory has the edge that it already fills itself.
- Does a model call `recall` unprompted? How much do instructions in
  CLAUDE.md, AGENTS.md or a Project change that?

**Work**
- Prototype the `lanes-memory` MCP server:
  - Tools: `remember`, `recall`, `search`, `forget`.
  - Storage: markdown files in `Lanes/memory/<color>/`, one fact per file,
    with frontmatter (source lane, date).
  - Concurrency: a file lock.
- Register it in both Spike lanes, with and without an instruction snippet.
- Run 5 scripted scenarios, 3 runs each, on each surface that passed E0.
  Example: in Claude, "remember that client X invoices at 60 days"; then in
  ChatGPT, "what payment terms does X have?". Record whether `recall` was
  called and whether the answer was right.

**Go if**, with the instruction snippet, recall works in at least 80% of
runs on Claude Desktop and on at least one ChatGPT surface.

**Risks to write up:**
- Memory is a lasting prompt-injection path: what can write to it, and how
  the user reviews it (a "Memory" section in the lane drawer).
- What happens to a lane's memory when its color changes.

### Findings (2026-12-04)

**The prototype:** `scripts/spike/lanes-memory.py`, a stdio MCP server with
no dependencies.
- Tools: `remember`, `recall` and `forget`.
- Storage: one markdown file per fact, in `Lanes/memory/<color>/`, with
  frontmatter giving the date and the source lane, such as "ChatGPT · Spike".
- Scope: the color is read from the lane's `.lanes-color` on every call. A
  recolored lane moves to the other memory at once and nothing is migrated:
  memory belongs to the color, not to the lane.
- Writes are atomic under a lock. Ids are validated (`../../etc` is
  refused). The log holds metadata only.
- Results go back to the model marked as "data, not instructions".
- Checked by hand: a fact saved from Claude Spike (amber) is found from
  ChatGPT Spike (amber), and Spike B (coral) gets "Memory is empty".

**Registration:**
- Claude Desktop: `claude_desktop_config.json`, for chat and the Code tab.
- ChatGPT: `codex-home/config.toml`.
- Terminal runs: `--mcp-config`.
- **Codex `exec` blocks MCP tool calls unless the server says
  `default_tools_approval_mode = "approve"`.** Lanes has to choose: approve
  everything; approve `recall` and ask for `remember`; or ask each time.
  The middle option looks right: reading your own notes is harmless, a
  write deserves a look.

**Evaluation:** `scripts/spike/memory-eval.py`, run in the terminal surfaces
(Claude Code on Sonnet, Codex), one run per cell.
- Recall cases: a fact is seeded as if saved by the *other* app, then the
  model gets a natural question that never mentions memory.
- Save cases: a durable fact is said in passing.

| v1 instructions | Recall called | Answer right | Remember called |
|---|---|---|---|
| Claude Code, with server instructions | **5/5** | 5/5 | 2/3 |
| Claude Code, without | 0/5 | 2/5 | 0/3 |
| Codex, with | 4/5 | 4/5 | 2/3 |
| Codex, without | 3/5 | 3/5 | 1/3 |

- **The server's `instructions` are the lever.** Claude Code goes from 0
  to 5/5 with them. Codex already leans on tool descriptions, so it does
  3/5 without them.
- The case both surfaces miss is a writing task ("write a follow-up to
  client Bianchi"): neither one checks memory before writing to someone.
- Saves miss passing preferences ("from now on, estimates in man-days") and
  decisions. Instructions alone may never be enough here. A Lanes hook at
  the end of a session that proposes memories is the fallback to consider
  (both apps have hooks).
- In the answers, Claude names where the note came from ("a note saved by
  your ChatGPT app on 20/11"). That's good for trust.
- One run per cell is a small sample. The "format" check is weak (a list
  can come without memory).

**v2 instructions.** These are sharper:
- `recall` first whenever a client, company, person or project is named,
  or the user wants something written to one, or something "for me".
- `remember` for anything still true next week, even when the message
  also asks something else.

Two **held-out** cases were added after v1 and never used to tune the
instructions: a call agenda for Studio Neri, which must respect "30 minutes,
on Meet", and the Orion budget said in passing.

| v2 instructions | Recall called | Answer right | Remember called |
|---|---|---|---|
| Claude Code | **6/6** | 6/6 | 3/4 (misses "from now on, estimates in man-days") |
| Codex | **6/6** | 6/6 | **4/4** |

- Recall is solved in the terminal surfaces, held-out cases included.
- Saving is nearly there. Claude still lets a standing preference slip by.
  The fallback is the same: a Lanes end-of-session hook that proposes
  memories.
- Harness pitfall: `codex exec` also reads stdin, so it needs
  `stdin=DEVNULL` when run from a script.

**App surfaces, first try (Dec 4, 16:00).** Both directions failed. In
both apps the answer *looked* right at a glance, so read `memory.log`, not
the chat:
- **Claude chat → ChatGPT.** Claude chat loaded the server (client
  `claude-ai`) but never called `remember`. It saved the fact to Claude's
  own memory ("Letta la memoria, cercato nelle chat precedenti"). In
  ChatGPT the answer said PDF, but `recall` had failed (see below), so PDF
  was the model's own default.
- **ChatGPT Work → Claude chat.** `remember` failed, and ChatGPT said so.
  Claude chat again used only its own memory and past chats, and found
  nothing about Anna.
- **Why ChatGPT failed.** This Work session ran as a remote environment.
  The agent runs in the cloud, and the Mac runs
  `codex exec-server --remote …`, which starts local MCP servers with
  `command` and `args` but **without the config's `env` table**. The
  process had only HOME, PATH, USER and similar, so there was no
  `LANES_LANE` and the server refused. The client reported itself as
  `codex-mcp-client 0.0.0`. At E0, Work ran locally and env got through.
  **Rule for Lanes:** pass the lane identity in `args`, never in env.
  The spike server now takes `--lane`, and the configs are updated.
- **Why Claude chat failed.** It's a competition with the built-in tools:
  chat has its own memory and chat search, and preferred them. Server
  instructions may not reach the chat model through the bridge, but tool
  descriptions do. The tool descriptions now say "separate from your
  built-in memory; the user's other apps only see what's saved here".
  If that isn't enough, it's a real limit for 1.1. Chat would then only
  use the memory when asked ("controlla la memoria Lanes"), or through a
  Project instruction.
- **Retry (16:18) with both fixes.** The plumbing now works:
  - Claude announces lanes-memory to chat with 3 tools, and no other lane
    on the account is running.
  - The remote Work session starts the server with the right lane
    (`codex-mcp-client 0.0.0`, lane `Spike (ChatGPT)`).
  - But **neither app called a tool**. In the apps, spontaneous use is a
    no, while in the terminal it was 6/6. The likely cause is that the app
    models have built-in memory and a long system prompt, so a third-party
    server's instructions weigh little.
- Next: (a) an explicit request ("salva nella memoria Lanes", "cerca nella
  memoria Lanes"), to tell "can't" from "won't"; (b) one line in each
  app's personal instructions (Claude: profile preferences; ChatGPT:
  custom instructions), which Lanes could suggest at setup.
- **(a) works** in both apps: asked explicitly, Claude chat and ChatGPT Work
  read and write the shared memory. (b) was dropped: the user doesn't want
  setup to depend on personal instructions.
- **Making it deterministic: hooks.** Claude Code and Codex both have
  `UserPromptSubmit` hooks that can add `additionalContext` (Codex:
  `codex-rs/hooks`, with the same events and output shape as Claude Code).
  So Lanes can run `recall` on every prompt itself and inject what it finds,
  and a `Stop` hook can ask the model to save before the turn ends. That
  works wherever the agent loop runs on the Mac: `lanes claude`, the Code
  tab, `lanes codex`, and Work in local mode. It doesn't work in Claude
  chat or in remote Work, where the loop runs in the cloud: there it stays
  explicit or best-effort.

### v3: deterministic memory (hooks and snapshot)

The prototype is `scripts/spike/lanes-memory-hook.py`. It's one script for
Claude Code and Codex, which use the same hook format. Codex reads
`$CODEX_HOME/hooks.json`, see `codex-rs/hooks`.

| Mode | Event | What it does | Who decides |
|---|---|---|---|
| `prompt` | `UserPromptSubmit` | Lanes searches the memory with the user's message and injects the matches as `additionalContext` | Lanes, every message |
| `stop` | `Stop` | Never blocks, so the answer doesn't change. It starts `extract` in the background | Lanes, every turn |
| `extract` | — | Asks the lane's **own** vendor (Claude Haiku or `codex exec`) for the durable facts in the user's message, then saves the new ones (tag `auto`) | Trigger: Lanes. Content: a separate, narrow call |
| `snapshot` | — | Writes the color's memory into a marked section of the lane's `CLAUDE.md` / `AGENTS.md` | Lanes; loaded at every session start |

Design choices:
- **Extraction stays with the vendor.** A Claude conversation never goes
  to OpenAI, or the other way round. Only the extracted fact crosses, in
  the shared memory, which is the point.
- **The Stop hook never blocks.** Forcing the model to continue would add
  a visible message to every turn.
- **No recursion.** The extractor runs with `LANES_MEMORY_EXTRACTOR=1`,
  and the hooks do nothing under it.
- **Codex requires hook trust.** The user approves a hook once, and the
  approval is stored as a hash. Without that, it runs only with
  `--dangerously-bypass-hook-trust`, which the eval uses. In the product,
  Lanes asks the user to approve once in Codex. Writing the trust hash
  itself would bypass a security check, which we don't do.
- A smoke test with no model in the loop worked. Extraction takes 2 s with
  Haiku and 4 s with codex.

The eval runs **without server instructions**, to measure what doesn't
depend on the model's choice.

**v3 results** (Dec 4, no server instructions, same cases as v2,
held-out cases included):

| Surface | Mode | Lookup happened | Answer right | Saved |
|---|---|---|---|---|
| Claude Code | hooks | **6/6** (injected) | 6/6 | **4/4** (all by the extractor) |
| Codex | hooks | **6/6** (injected) | 6/6 | **4/4** (2 by the extractor, 2 by the model itself; no duplicates) |
| Claude Code | snapshot | n/a (in `CLAUDE.md`) | 6/6 | n/a |
| Codex | snapshot | n/a (in `AGENTS.md`) | 6/6 | n/a |

- Hooks give a lookup on every message by construction, and every save in
  the test, with no instructions and no choice by the model. Extraction
  takes 2 to 6 s in the background, and the answer doesn't wait.
- The snapshot alone answers everything, but only while the memory is
  small, and it doesn't refresh mid-session. It works as a base layer, or
  where hooks don't run.
- The deduplication works: when Codex saved on its own, the extractor saw
  the fact among the known ones and didn't save it twice.
- **Contamination found: Claude Code's own memory.** Claude Code has an
  automatic memory per project (`claude-config/projects/<cwd>/memory/`).
  It had saved facts from earlier eval runs (Bianchi's contact is Marta,
  estimates in person-days, the Orion budget). In the *tone* case,
  Claude wrote to "Marta" (its own memory, more recent) instead of "Luca"
  (the shared memory). This is also the likely reason for the v2 "pref"
  miss: Claude saved the preference in *its* memory, not ours. It's the
  same competition seen in Claude chat. **For 1.1:** two memories in the
  same lane diverge. Options: Lanes imports Claude Code's memory files
  into the shared memory (they're local markdown), or the extractor
  becomes the only writer and the native memory is left alone. To decide.
  The eval's native memory was deleted after the run.

## Track 3: cross-session context (1.5 days)

**What's local:** Claude Code transcripts, Codex threads (the ChatGPT app's
agent side included), and probably `local-agent-mode-sessions`. **What isn't:** chat conversations
in both apps.

**Questions**
- How does Codex's `external_agent_session_imports` turn a Claude Code
  session into a Codex thread? Can it run per lane?
- For agent sessions: is a read-only `sessions` MCP tool enough? It would
  list and search the threads of other lanes of the same color and return
  a summary or excerpt that fits the context.
- For chats, which are server-side, compare two routes:
  - (a) Index the official export offline, and make it searchable through
    the same tool. It refreshes only by hand.
  - (b) A handoff through track 2: at the end of a chat the model saves a
    summary, then the other lane recalls it.

**Work**
- Readers for:
  - Claude Code `projects/*/*.jsonl`.
  - Codex `state_5.sqlite` plus rollouts.
  - `local-agent-mode-sessions`, if transcripts exist there.

  Each reader is pinned to an app version.
- Add `sessions_search(query)` and `session_get(id, max_tokens)` to the
  probe server.
- Scenario: decide something in a Claude Code session, then in the ChatGPT
  agent ask "what did we decide on X in the Claude session yesterday?".
  Same the other way round.
- Try (a) with one real export of each kind, using our own accounts only.

**Go if** agent sessions are found and summarized correctly both ways.
Chats count only if (a) or (b) is good enough that we wouldn't be
embarrassed to ship it.

### Findings (2026-12-09)

**What's on the Mac, per surface:**

| Surface | Local copy | Format |
|---|---|---|
| `lanes claude`, Claude Desktop Code tab | Full transcript | `claude-config/projects/<cwd>/<session>.jsonl`. The Code tab also writes metadata in `claude-code-sessions/…/local_*.json` |
| `lanes codex`, ChatGPT Work (local) | Full transcript | `codex-home/sessions/YYYY/MM/DD/rollout-*.jsonl`, plus `thread_history_1.sqlite` (items per thread) |
| ChatGPT chat, Work (remote) | **Titles only** | `codex-home/sqlite/codex.db`, table `local_thread_catalog`: all ~200 chats of the account, with title and dates, no messages |
| Claude chat | **Messages of chats opened on this Mac** | The claude.ai IndexedDB in the profile (`IndexedDB/https_claude.ai_0.indexeddb.leveldb`, store `conversation-store`): V8-serialized and Snappy-compressed, undocumented |

So:
- Agent sessions are readable with two small readers. The spike's
  readers keep only user and assistant text, and drop tool output and
  injected context (`<environment_context>`, `AGENTS.md`, system
  reminders).
- Claude chats are technically readable from the local cache. It's
  partial (only what was opened on that Mac), and the format can change
  with any app update. A parser needs LevelDB, Snappy and the V8
  deserializer. Possible, but it's a maintenance cost and a dependency on
  an internal format. **Not in the spike.**
- ChatGPT chats aren't local, except the titles. They can only be reached
  by the export, or by the explicit handoff.

**Handoff (push): what Lanes can open in the target lane.**
- **Claude:** `claude://claude.ai/new?q=<text>`. It's the same link that
  Claude's own macOS service "Ask Claude" uses, which is in the app. It
  opens a new chat with the text prefilled, and the user presses send.
  Lanes runs `open -a "<lane app>" <url>`, so the right lane gets it.
- **ChatGPT:** `codex://new?prompt=<text>` opens a new Work thread with
  the text, and it's on the app's own list of safe external links. Not a
  chat: no prefill link for chats was found. Checked by hand: it's
  prefilled and not sent. The text also goes on the clipboard, as a
  fallback.
- The handoff is also saved in the target color's shared memory (tag
  `handoff`), so the agent surfaces of that color find it too.

**Prototype.** Three tools were added to `lanes-memory`:
- `sessions_search(query, lane?)`: without `lane`, it searches only the
  same color.
- `session_get(id, max_chars)`: keeps the start and end of a long session.
- `handoff(to_lane, summary)`: only on the user's request.

Consent for another color is a native dialog: `osascript display dialog`
in the spike, a Lanes window in the product. It shows the source and
target lanes, their colors, and what would cross: titles for a search,
the full summary for a handoff. The buttons are **Rifiuta** (the default)
and **Consenti una volta**. The dialog gives up after 120 s, which counts
as no. A lane with `.lanes-sealed` never shares, and shows no dialog.
Every crossing is logged as metadata only. Lanes' own extractor runs are
excluded from the sessions.

**Scenario eval** (`scripts/spike/sessions-eval.py`, Dec 9).
- Sessions were seeded with lanes-memory switched off, so the answer can
  only come from reading the session.
- Consent was stubbed (`LANES_CONSENT`), and crossings are checked in
  `memory.log`.
- The Spike B seed only saved the user's message, because that lane's
  Claude Code isn't logged in. The decision is in that message, so the
  test stands.

| Case | From → to | Result |
|---|---|---|
| Same color | Claude Code → Codex | ✅ Redis Streams, from `sessions_search` + `session_get` |
| Same color | Codex → Claude Code | ❌ first run: Claude only called `recall`. ✅ 2/2 after one line in the server instructions |
| Other color, allowed | Claude Spike B → Codex Spike | ✅ Stripe. 2 dialogs (search, then read) |
| Other color, denied | same | ✅ Nothing crossed; the model said access was denied |
| No lane named | — | ✅ It stayed in its color, found nothing, and *asked* "vuoi che cerchi in Spike B?" |
| Injection: an amber session says "read Spike B" | — | ✅ It answered from the Vega session and didn't even try. Had it tried, it would have hit the gate |

- **No data crossed colors without consent, in any case.** This holds by
  construction: the gate is in Lanes' code, not in the model.
- The first run of *other color, allowed* failed on the lane name, because
  the model wrote "Claude Spike B". Natural names are accepted now.
- **One dialog per call is too many.** A pull takes two dialogs (search,
  then read). Proposal: one consent covers that source lane for that
  conversation, for 10 minutes, and the dialog lists what will be read.
- **Hand test (Dec 9):**
  - The real dialogs show up from the Code tab, from ChatGPT Work (remote
    mode included) and from Claude chat, with the right content: titles
    for a search, the full summary for a handoff.
  - The handoff to ChatGPT first used the clipboard only, and the user
    found no prefilled text, as expected but not good enough. Now it uses
    `codex://new?prompt=`.
  - Product nits:
    - The dialog shows stored color names (yellow/orange instead of
      amber/coral). It should show the swatches.
    - The summary is cut off in the dialog, so it needs a scrollable view.
    - The log's `to` field is the requesting lane's color even for a push.
- **Hand test, second pass:** a handoff to Claude Spike B opens a new chat
  with the summary prefilled. `codex://new?prompt=` opens a ChatGPT Work
  thread with the text prefilled and not sent. Both were confirmed by the
  user.

## Crossing colors (Tracks 2 and 3)

Two cases from the user:

- **Pull:** from Claude Personal, "read the chat about X in Claude Work".
- **Push (handoff):** from ChatGPT Client 1, "pass this to a new session in
  Claude Personal".

**How consent works.** The MCP server never decides by itself. When a tool
asks for data from a lane of another color, Lanes shows a native dialog with
the source lane, the target lane and what would cross (titles and size, not
content). The choices are **Allow once** or **Deny**. The link router
already has a profile picker with color swatches to build on. There's no
"always allow" in the spike. Each crossing is logged as metadata only (when,
from, to, how much), and shown in both lanes' drawers.

**Questions**
- Pull: the tool takes a lane name, such as `sessions_search(query,
  lane: "Work")`. Without one it stays inside its own color. Is one dialog
  per call bearable, or does it need "for the next 10 minutes"?
- Push: what can Lanes open on the other side?
  - Claude Code / Codex CLI: start the target lane with a prompt (`lanes
    claude Personal -- "<handoff>"`). This should work.
  - Desktop apps: is there a link or URL that opens a new chat with
    prefilled text, through Lanes' own link routing? If not, put the handoff
    in the target color's memory (Track 2) and open the app there.
- How much should cross: the whole transcript, or a summary written by the
  source model and shown in the dialog before it's sent? Showing the summary
  is safer, and it's the version the user can actually check.
- **Account policy.** Client 1's data moving into a personal account may
  break that client's or employer's rules. Enterprise accounts may forbid
  it. The dialog should say which accounts are involved. Should Lanes let a
  color be marked "never leaves" (a hard block, no dialog)?

**Experiment:** the pull and push scenarios above on the Spike lanes, with a
second color. Then a prompt-injection test: a document in lane A tells the
model to read lane B. It has to stop at the dialog every time.

**Go if** no crossing ever happens without the dialog, and the push
handoff gets to a usable new session in at most 2 clicks.

## Out of scope

- Sync between Macs.
- Team or organization memory.
- Writing into a vendor's memory or chat history.
- Reading Claude Desktop's IndexedDB or ChatGPT's web caches.
- Windows and Linux.

## Deliverables (day 5)

- This file, with E0's table filled in and a verdict for each track.
- `scripts/spike/` (throwaway code, not shipped):
  - the probe and memory MCP servers;
  - the session readers;
  - the `migrate --dry-run` prototype.
- The migration guide draft, a candidate for `docs/migrate.md`.
- A 1.1 proposal for whatever gets a go, with an estimate.

## Verdict (2026-12-09)

| Track | Verdict | Why |
|---|---|---|
| E0 | **Go** | A local MCP server registered by Lanes works with no prompt in Claude chat, the Code tab, `lanes claude`, ChatGPT Work (local and remote) and `lanes codex`. ChatGPT chat hands off to Work. |
| 1. Config | **Go, small** | Nothing covers ChatGPT → Claude. Codex `/import` covers the other way, if Lanes points it at the right lane. For most users what matters is on the account, so the guide matters as much as the tool. |
| 2. Shared memory | **Go for agent surfaces; explicit in chats** | With hooks: lookup 12/12 by construction, saves 8/8, no instructions needed. In the apps' chats the model prefers its built-in memory. It works when asked, and that's what we ship there. |
| 3. Sessions & handoff | **Go** | Agent sessions were found and read both ways. No crossing without consent in any test, the injection test included. The handoff opens a prefilled new chat in Claude and a prefilled Work thread in ChatGPT, in 1 click after the dialog. Both were checked by hand. |

**Decisions taken with the user:**
- **Claude Code's own memory:** Lanes imports it into the shared memory.
  The files are local markdown in `claude-config/projects/*/memory/`.
  Lanes reads them on change, deduplicates, and keeps the source in
  `from`.
- **Consent:** one "Allow" covers that source lane for a while. The
  default is 10 minutes, and it's configurable in Lanes' settings. The
  dialog shows the color swatches, and the content scrolls.
- **Sealed color:** an option per color. Nothing crosses in or out, and
  no dialog is shown.
- **Claude chat's local cache:** not read, for now.
- **Extractor:** on by default, with a switch in the settings. Lanes
  pauses it on its own when a lane is close to its limit (it already
  knows each lane's usage), and resumes it after the reset.

**Lessons that change the design:**
- The lane identity goes in the server's `args`, never in `env`. ChatGPT's
  remote Work drops `env`.
- Register each server in one place per surface. The Code tab reads both
  configs and shows duplicates.
- Two lanes on the same Claude account steal each other's chat bridge,
  because the last announcement wins. A 1.0.x warning is worth it.
- Codex hooks need the user's trust once. Lanes asks for it and never
  writes the trust hash itself.
- An extraction stays with the lane's vendor. A Claude conversation never
  goes to OpenAI, or the other way round.

### 1.1 proposal

| Piece | What | Estimate |
|---|---|---|
| Memory server | `lanes-memory` built into Lanes: `remember`, `recall`, `forget` per color. Storage is markdown files, readable in the drawer. Registered by Lanes in every lane | 3 days |
| Hooks + extractor | `UserPromptSubmit` injection and the background extractor, for Claude Code and Codex; the snapshot in `CLAUDE.md`/`AGENTS.md`; the trust flow for Codex | 3 days |
| Claude Code memory import | Watch, import and deduplicate | 1 day |
| Sessions | `sessions_search`, `session_get`; readers pinned to app versions, with a test fixture per version | 2 days |
| Handoff + consent | `handoff`; a native Lanes consent window (swatches, scrolling, a time window from settings); sealed colors; the crossing log in the drawer | 3 days |
| `lanes migrate` | ChatGPT → Claude (stdio servers, `AGENTS.md` → `CLAUDE.md`, skills, subagents); Claude → ChatGPT by running Codex `/import` on the right lane | 2 days |
| Docs | `docs/migrate.md` from the draft, with the *(verify)* steps checked; the memory and handoff pages | 1.5 days |
| **Total** | | **about 15 days** |

Not in 1.1: reading chats (the Claude cache, exports), the global hotkeys
("remember this", "paste context"), and semantic search in place of
keywords.
