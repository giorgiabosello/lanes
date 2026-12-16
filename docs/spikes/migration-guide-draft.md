# Draft: moving from ChatGPT to Claude (and back)

Status: **draft for the spike**, a candidate for `docs/migrate.md`. Steps
marked *(verify)* describe vendor menus that weren't checked while writing,
and must be checked on the current apps before publishing.

Lanes runs both apps side by side, so you can move one piece at a time
and check it in the other lane before you stop using the first.

## What moves, and how

| What | Where it lives | How it moves |
|---|---|---|
| Local MCP servers, skills, agent instructions | Your Mac, in the lane's folder | Lanes (`lanes migrate`, planned) |
| Connectors and apps (Drive, Notion, Slack…) | Your account | Connect them again in the new app. Remote MCP servers take the same URL |
| Memory | Your account | Copy and paste, below |
| Custom GPTs and Projects | Your account | By hand: instructions and files, below |
| Chats | Your account | Export only. Neither app imports the other's chats |
| Team or company data | The workspace | The admin, below |

## 1. Memory

1. In the **ChatGPT** lane, ask:
   > List everything you remember about me in your saved memory, one fact
   > per line, word for word, with no commentary.
2. Read the list. Delete anything you don't want to carry over, and
   anything about other people or clients.
3. In the **Claude** lane, give it to Claude's memory import *(verify:
   Settings → Capabilities → Memory)*, or paste it into a chat with
   "remember these facts about me".
4. Ask Claude "what do you remember about me?" to check.

To move the other way, do the same with the lanes swapped.

## 2. Custom GPTs → Claude Projects

For each GPT:
1. Copy its **Instructions** from the GPT editor *(verify)*.
2. Download its **Knowledge** files.
3. In Claude, create a Project, paste the instructions into the Project's
   instructions, and upload the files.
4. If the GPT used **Actions** (APIs), look for a connector or MCP server
   for the same service.

ChatGPT Projects move the same way: instructions and files.

## 3. Chats

- ChatGPT: *(verify: Settings → Data controls → Export)*. A link arrives
  by email, with every chat as HTML and JSON.
- Claude: *(verify: Settings → Privacy → Export data)*.

Neither app can import the other's export as chats. Keep it as an
archive. To carry over a specific discussion, upload the relevant part to
a Project, or ask the old lane for a summary and paste it in.

## 4. For the admin (Team, Business, Enterprise)

*(verify every point against the current plans)*
- Workspace-wide export and the compliance APIs depend on the plan.
  Enterprise plans have them on both sides, smaller plans less so.
- Shared GPTs and shared Projects have to be recreated, as in step 2.
- Workspace connectors and SSO are set up again in the new admin console.

## 5. Developers: local config

`lanes migrate <from> <to> --dry-run` (in the spike:
`scripts/spike/migrate.py`) shows what would move: local MCP servers, skills,
`AGENTS.md` ↔ `CLAUDE.md`, subagents. It writes nothing. Codex also has
its own Claude importer, `/import`, which Lanes can point at the right
lane.
