# The `lanes` command

Everything Lanes does goes through one zsh script, `lanes`. The window, the
menu bar, the Spotlight launchers and the widget all call it, and so can
you.

[← Back to the README](../README.md)

---

## Put it on your PATH

The script ships inside the app:

```sh
sudo mkdir -p /usr/local/bin
sudo ln -sf /Applications/Lanes.app/Contents/Resources/lanes /usr/local/bin/lanes
```

(A source install with `./install.sh` links it for you.)

## Everyday

```sh
lanes add work --color blue     # a new profile, with its Spotlight launcher
lanes add research --provider chatgpt   # a ChatGPT profile
lanes launch work               # launch it, or bring it forward if it's running
lanes launch --best             # the Claude profile with the most 5-hour room
lanes claude work               # Claude Code in this terminal, on Work's account
lanes codex research            # Codex in this terminal, on Research's account
lanes usage                     # 5-hour and weekly usage, with reset times
lanes history work --days 7     # a week of usage readings, as CSV
lanes list                      # every profile, and whether its launcher is healthy
lanes color work teal           # recolor its Dock tile and launcher
lanes remove work               # remove it; asks before touching its data
```

Names are forgiving: `lanes add "client acme"` creates **Client Acme**, and
its launcher is **Claude Client Acme** (**ChatGPT Client Acme** for a
ChatGPT profile). The colors are Lanes' palette, by the names profiles
store: `orange` (Coral), `yellow` (Amber), `lime`, `green`, `teal`, `blue`
(Azure), `purple` (Violet), `pink` and `red`. The palette's names work too:
`lanes color work azure`.

A name is unique within one app, so you can have a **Work** on Claude and
a **Work** on ChatGPT. Then a command that isn't about one app doesn't
guess: `lanes launch work` lists the choices. Say which with the app
before the name, or with `--provider`:

```sh
lanes launch chatgpt:work
lanes color work teal --provider chatgpt
```

`lanes claude work` and `lanes codex work` need neither: each takes its
own app's Work. `lanes add work` without `--provider` means Claude, and
asks when Work is only on ChatGPT.

## All commands

| Command | What it does |
|---|---|
| `lanes add <name> [--color <c>] [--provider chatgpt]` | Creates a profile and its Spotlight launcher, and installs the watchdog. `--provider chatgpt` makes it a ChatGPT profile (the default is Claude). Another app's profile of the same name is no conflict. Running it again on an existing profile of that app rebuilds the launcher and keeps the color unless you pass a new one. |
| `lanes launch <name> [--provider <p>]` | Launches the profile from its own clone of Claude.app or ChatGPT.app, or focuses it if it's already running. With the name on two apps, give `chatgpt:<name>` or `--provider`. |
| `lanes launch --best [--provider chatgpt]` | Launches the Claude profile (or, with `--provider chatgpt`, the ChatGPT profile) with the most headroom in its first limit. A profile whose second limit is used up is skipped, unless they all are. |
| `lanes usage --statusline [<name>]` | One line of usage for Claude Code's status line. See [below](#claude-code-in-the-terminal). |
| `lanes usage [--json]` | The latest usage per profile, as last loaded by the menu bar app. `●` marks running profiles. Per-model weekly limits (such as Opus) are listed under their profile, followed by a warning for any limit on pace to run out before it resets. |
| `lanes history [<name>] [--days N] [--json]` | The usage readings behind the drawer's chart, one every ten minutes, for up to 30 days: every profile, or just one. A name on two apps reads `Work · ChatGPT`. CSV by default, times in UTC, JSON with `--json`. With Claude profiles only, the columns are `profile,time,five_hour,weekly`. Once a ChatGPT profile is in, they're `profile,time,limit1,window1,limit2,window2`, each limit followed by its window (`5h`, `7d`, `30d`). |
| `lanes claude <name> [--] [<args>]` | Runs Claude Code (`claude`) in this terminal on the profile's own config dir, the same one its Code and Cowork tabs use, so it shares their sign-in, settings and history. `--best` picks the profile with the most 5-hour room, and `default` runs it on your usual `~/.claude`. Every other argument goes to `claude`. Put a `--` before them if one would clash with Lanes' own arguments: `lanes claude work -- -p "…"`. A ChatGPT profile is refused. |
| `lanes codex <name> [--] [<args>]` | Runs Codex (`codex`) in this terminal with the ChatGPT profile's own Codex home (`CODEX_HOME`), the one its app uses, so it shares the app's sign-in, settings and sessions. `--best` picks the ChatGPT profile with the most room, and `default` runs it on your usual `~/.codex`. Without a `codex` on the PATH it uses the copy inside ChatGPT.app. A Claude profile is refused. |
| `lanes statusline [status \| on \| off] [<name>…]` | Shows, adds or removes Lanes' status line in Claude Code's settings, for every profile or the ones you name. See [The status line](#the-status-line). |
| `lanes memory [status \| on \| off] [<name>…]` | Shows, adds or removes the shared memory in each profile's app settings, for every profile or the ones you name. See [Shared memory](#shared-memory).  `lanes memory new-lanes [on \| off]` says whether profiles created from now on start with it. |
| `lanes list [--refs]` | Profiles, their apps, their data folders, and whether each launcher is in place. `--refs` prints only what to type for each (`Work`, or `chatgpt:Work` when the name is on two apps). |
| `lanes color <name> <color> [--provider <p>]` | Changes a profile's color. A running profile picks it up on its next launch. |
| `lanes rename <name> <new name> [--provider <p>]` | Renames a profile, its launcher and its Dock app. Its data folder stays as it is, so its sign-in, chats and history come along. Quit the profile first. |
| `lanes remove <name> [--keep-data \| --delete-data] [--provider <p>]` | Removes the launcher, and optionally the data folder. Without a flag, it asks. |
| `lanes doctor [--fix] [--tsv]` | Checks what Lanes depends on: Claude Desktop (and ChatGPT, when it has profiles), the app and its setup, the watchdog, Claude's Keychain item, each profile's launcher and sign-in, Claude profiles signed in to the same account, and how fresh usage is. Says how to fix what's off; `--fix` repairs what it can from the Terminal (setup, watchdog, missing launchers). Exits 1 when something failed. `--tsv` prints `status, id, title, detail, fix` per line, as **Settings → Status** reads it. It never asks for the Keychain password. |
| `lanes watchdog [install \| uninstall \| status]` | Manages the LaunchAgent that puts profiles back on their own data after an update relaunches them. `status` also lists any strays. |
| `lanes watch [--once]` | What the watchdog runs every three seconds. |
| `lanes update [--check]` | Installs the latest release of Lanes.app in place of the installed one, and reopens it if it was running. `--check` only reports whether there is one. The app does the same on its own unless **Settings → Updates** says otherwise. |
| `lanes setup [--if-needed]` | Points the launchers, the watchdog and the helper at this copy of `lanes`. The app runs it the first time a new version opens. |
| `lanes gui` | Builds the app from a repo checkout and installs it into `~/Applications`. Needs the Xcode Command Line Tools. |
| `lanes chooser [--force]` | Builds a dialog-based AppleScript picker instead, with no build tools needed. It won't replace the full app without `--force`. |
| `lanes whats-new [<version>]` | The release notes for this version, or the one you name. After an update, the first `lanes` command you run in a terminal mentions what's new, once. |
| `lanes version` | Prints the version. |
| `lanes help` | Prints a short summary of all of the above. |

## Usage data for scripts

`lanes usage` never calls the network. It reads the files the menu bar app
writes after every check in `~/Library/Application Support/Lanes/`, so it
needs the app running to stay fresh. When the data is more than 30 minutes
old, it says so.

### `usage.json`

What `lanes usage --json` prints:

```json
{
  "profiles" : [
    {
      "color" : "blue",
      "fiveHour" : 86,
      "fiveHourReset" : "2026-11-24T18:40:00Z",
      "fiveHourRunsOut" : "2026-11-24T18:25:00Z",
      "limits" : [
        {
          "key" : "seven_day_opus",
          "label" : "Opus",
          "reset" : "2026-11-27T05:00:00Z",
          "used" : 48
        }
      ],
      "name" : "Work",
      "running" : true,
      "sevenDay" : 63,
      "sevenDayReset" : "2026-11-27T05:00:00Z"
    },
    {
      "color" : "purple",
      "error" : "not signed in",
      "name" : "Personal",
      "running" : false
    }
  ],
  "updated" : "2026-11-24T18:01:54Z"
}
```

Percentages are the share of each limit used. A field the app doesn't know
is left out. `error` is set when a profile has no numbers: `not signed in`,
`session expired`, or a short network error.

- `provider`: `chatgpt` for a ChatGPT profile; left out for Claude's.
  `fiveHour` and `sevenDay` then hold its first and second limit, whatever
  their windows, and `fiveHourWindow` and `sevenDayWindow` say what those
  are, in seconds (a Free plan's single limit: `2592000`, 30 days).

- `fiveHourRunsOut` and `sevenDayRunsOut`: when that limit will be used up
  at its recent pace, present only when that's before it resets.
- `limits`: weekly limits for a single model family, when the account has
  any.
- `staleSince`: the last check failed, and the numbers are the ones read at
  this time. Lanes keeps them for up to an hour.

### `usage.tsv`

One line per profile, tab-separated, after a `# updated <epoch>` header:

```
name  color  running(1/0)  5h%  5h-reset-epoch  week%  week-reset-epoch  error
5h-runs-out-epoch  week-runs-out-epoch  models  stale-since-epoch
```

(one line per profile; wrapped here). Empty fields mean unknown. `models` is
a comma-separated list of `Label=percent@reset-epoch`, such as
`Opus=48@1764219600`. Three more columns follow: `provider` (`claude` or
`chatgpt`) and the windows of the two limits in seconds (`18000` and
`604800` for Claude). For a ChatGPT profile, `5h%` and `week%` hold its
first and second limit, whatever their windows. New columns are only ever
added at the end.

## Claude Code in the terminal

`lanes claude <name>` runs the terminal `claude` on the config dir of the
profile you name, which is
`~/Library/Application Support/Lanes/profiles/<Name>/claude-config`. The
profile's Code and Cowork tabs use the same dir. If you already signed in
there, the terminal is signed in too. If not, `/login` once in either
place. Your plain `claude` keeps using `~/.claude`, the Default lane.

```sh
lanes claude work                   # interactive session on Work
lanes claude --best                 # on whichever profile has the most room
lanes claude work -- -p "summarize CHANGELOG.md" > summary.txt
alias cw='lanes claude work'        # a shortcut per account
```

Lanes prints which profile it picked on stderr, so piped output stays clean.

### Codex

`lanes codex <name>` does the same for a ChatGPT profile: it runs the
terminal `codex` with `CODEX_HOME` set to
`~/Library/Application Support/Lanes/profiles/<Name>/codex-home`, the Codex
home the profile's ChatGPT app uses. Signed in there, signed in here. Your
plain `codex` keeps using `~/.codex`.

```sh
lanes codex research                # interactive session on Research
lanes codex --best                  # on the ChatGPT profile with the most room
lanes codex research exec "write the release notes" > notes.md
```

No `codex` on your PATH? Lanes runs the copy inside ChatGPT.app. To install
one of your own: `npm install -g @openai/codex`.

### The status line

`lanes usage --statusline` prints the usage of the profile a session runs
on. It takes the profile from `CLAUDE_CONFIG_DIR`, so the same setting works
in every lane:

```
Work · 5h 86% resets in 1h 10m · week 41% · out ~15:40
```

Percentages turn orange at 75% and red at 90%. *out ~15:40* means the
limit runs out before it resets, at the current pace. *(stale)* means the
numbers are old. Set `NO_COLOR` to drop the colors, and pass a name to show
a different profile. Like `lanes usage`, it reads the snapshot saved by the
app, so it never calls the network.

Turn it on for every profile with **Settings → General → Turn On**, or:

```sh
lanes statusline on          # every profile, and Default if you use the terminal claude
lanes statusline on work     # just one
lanes statusline             # where it's on
lanes statusline off         # take it out again
```

This adds a `statusLine` setting to the `settings.json` in each profile's
`claude-config` (and in `~/.claude` for Default) and leaves the rest of the
file as it was. The first change to a file keeps a copy beside it, as
`settings.json.lanes-backup`. A profile that already has a status line of
its own is left alone. To set one up by hand instead:

```json
{
  "statusLine": { "type": "command", "command": "lanes usage --statusline" }
}
```

## Shared memory

With the shared memory on, what one lane's apps remember, the other lanes of
the same color can recall. A fact saved in Claude Work's chat can be found by
ChatGPT Work, by `lanes claude work` and by `lanes codex chatgpt:work`, as long
as both Work lanes wear the same color. Nothing crosses to another color.

Turn it on for every lane with **Settings → Memory**, for
one lane with the switch in its drawer, or:

```sh
lanes memory on              # every profile
lanes memory on work         # just one
lanes memory                 # where it's on
lanes memory off             # take it out again; the memories stay
lanes memory new-lanes on    # lanes created from now on start with it
lanes memory extractor off   # stop saving facts on its own; the models still can
```

It's an MCP server, `lanes-mcp`, with three tools: `remember`, `recall` and
`forget`. Lanes installs it in `~/Library/Application Support/Lanes/bin` and
adds it to one file per lane, keeping a copy of the file beside it as
`<file>.lanes-backup` the first time:

- **Claude:** `claude_desktop_config.json` in the profile folder, read by
  the app's chat and its Code tab. `lanes claude` passes it with
  `--mcp-config`, so it isn't written to `claude-config` too, where the Code
  tab would list it twice.
- **ChatGPT:** `codex-home/config.toml`, read by Work and by `lanes codex`.
  ChatGPT's chat has no local MCP servers; it hands off to Work.

In the terminal, `recall` runs without asking, so it also works in
`lanes claude work -- -p "…"` and `lanes codex work -- exec "…"`, where
nobody can approve it. `remember` and `forget` still ask there.

Claude's chat has a memory of its own and prefers it: a plain "remember
that…" is saved there, where the other apps can't see it. Name Lanes to save
to the shared one: "Save to my Lanes shared memory: …".

The apps read these files only when they start, so a lane that's open picks
the change up the next time it launches, and Lanes doesn't touch its file
until then. A server of your own that's already named `lanes` is left
alone.

In Claude Code (the terminal and Claude's Code tab) and Codex (the terminal
and ChatGPT's Work, in chats that run on this Mac), Lanes also adds two
hooks, so the memory works without the model deciding to use it:

- **Before each message**, Lanes searches the memory with your message and
  adds what matches to the model's context.
- **After each answer**, it asks the lane's own model which facts in your
  message are worth keeping, in the background, and saves the new ones,
  tagged `auto`. A Claude lane asks Claude (Haiku) and a ChatGPT lane asks
  Codex: a conversation never goes to the other company. It uses a little
  of that lane's usage, and pauses when the lane has used 90% of a limit.
  It's told to leave out passwords, keys and other secrets, but it's a
  model: check the list if you paste some. Turn it off with
  **Settings → Memory → Save facts on their own**, or
  `lanes memory extractor off`.

Claude's chat, and ChatGPT's Work in chats that run in the cloud, don't run
the hooks. There the model looks and saves with the server's tools when it
decides to, or when you ask, and ChatGPT may ask you to allow it. A Work chat
in a ChatGPT project runs in the cloud; one in a folder of this Mac is local.

The hooks live in `claude-config/settings.json` and `codex-home/hooks.json`.
Lanes also keeps the color's newest memories in a marked section of the
lane's `CLAUDE.md` or `AGENTS.md`, which every session reads when it
starts. The facts Lanes picks out on its own (tagged `auto`) don't go
there, since nobody reviewed them: they come up only when a message
matches them. Codex runs a hook only once you trust it, and Lanes never does
that for you: run `lanes codex <name>` once and choose **Trust all and
continue**, or review them in ChatGPT's **Settings → Hooks**.

These files can be links, for example into a dotfiles folder. If another
lane, or Claude Code or Codex outside Lanes, reads the same file, Lanes
keeps the hooks and notes out of it, takes out what it had added, and
`lanes memory on` says so: they would reach the others with this lane's
memory and account. The memory server still works there.

The memories are markdown files, one per fact, in
`~/Library/Application Support/Lanes/memory/<color>/`. Read, edit or delete
them with any editor, or from the lane's drawer: **Shared memory → Show**.
Recoloring a lane moves it to the other color's memory at once.

### Example: every profile on one line

The usage of every signed-in profile on one line, for a prompt, tmux or a
Claude Code status line:

```sh
lanes usage --json | jq -r '
  [.profiles[] | select(.fiveHour != null) | "\(.name) \(.fiveHour | round)%"]
  | join(" · ")'
# Default 23% · Work 86% · Studio 7%
```
