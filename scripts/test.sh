#!/bin/zsh
# Release checks: runs the unit tests (scripts/unit-tests.sh), builds the
# app (skip with --no-build), verifies the bundle,
# then installs the zip the way a download arrives (quarantined) into a
# throwaway HOME and runs the app's first-launch setup there. The real
# ~/Applications, profiles and watchdog are never touched; Claude.app is only
# read for its icon.
set -uo pipefail
cd "${0:A:h:h}"

fails=0
check() {
  local name="$1"
  shift
  if "$@" >/dev/null 2>&1; then
    print -- "ok   $name"
  else
    print -- "FAIL $name"
    fails=$((fails + 1))
  fi
}

APP="build/Lanes.app"
HELPER_REL="Contents/Resources/Lanes Helper.app/Contents/MacOS/Lanes Helper"
version=$(zsh bin/lanes version)

check "lanes parses" zsh -n bin/lanes
check "unit tests pass" scripts/unit-tests.sh

# ---- `lanes claude` and the status line, with a stand-in claude -------------

cli_home=${$(mktemp -d):A}
mkdir -p "$cli_home/Library/Application Support/Lanes/profiles/Work" "$cli_home/bin"
print -r -- '#!/bin/sh
echo "${CLAUDE_CONFIG_DIR-unset} $*"' > "$cli_home/bin/claude"
chmod +x "$cli_home/bin/claude"
printf '# updated %s\nDefault\torange\t0\t92\t\t10\t\t\t\t\t\t\nWork\tblue\t0\t20\t\t30\t\t\t\t\t\t\n' \
  "$(date +%s)" > "$cli_home/Library/Application Support/Lanes/usage.tsv"
lanes_cli() { HOME="$cli_home" PATH="$cli_home/bin:/usr/bin:/bin" NO_COLOR=1 zsh bin/lanes "$@" 2>/dev/null }
cli_says() { [[ "$(lanes_cli "${@:2}")" == "$1" ]] }
work_cfg="$cli_home/Library/Application Support/Lanes/profiles/Work/claude-config"
check "claude: runs on the profile's config" cli_says "$work_cfg -p hi" claude work -- -p hi
check "claude: passes args without --" cli_says "$work_cfg --version" claude work --version
check "claude: default clears CLAUDE_CONFIG_DIR" sh -c 'CLAUDE_CONFIG_DIR=/x HOME="$1" PATH="$1/bin:/usr/bin:/bin" zsh bin/lanes claude default 2>/dev/null | grep -qx "unset "' _ "$cli_home"
check "claude: --best picks the roomiest" cli_says "$work_cfg " claude --best
# With shared memory on, Claude Code gets the server with --mcp-config (built
# from this checkout), except before a subcommand. One word, with "=": the
# option takes several values, and would swallow a prompt after it.
print on > "$cli_home/Library/Application Support/Lanes/profiles/Work/.lanes-memory"
check "claude: memory on passes lanes-mcp" sh -c 'HOME="$1" PATH="$1/bin:/usr/bin:/bin" zsh bin/lanes claude work -- -p hi 2>/dev/null | grep -qF -- "--mcp-config={\"mcpServers\":{\"lanes\":{\"command\":\"$1/Library/Application Support/Lanes/bin/lanes-mcp\",\"args\":[\"--lane\",\"Work\"]}}} --allowedTools=mcp__lanes__recall -p hi"' _ "$cli_home"
check "claude: but not before a subcommand" cli_says "$work_cfg mcp list" claude work -- mcp list
rm "$cli_home/Library/Application Support/Lanes/profiles/Work/.lanes-memory"
check "claude: unknown profile fails" sh -c '! HOME="$1" PATH="$1/bin:/usr/bin:/bin" zsh bin/lanes claude ghost' _ "$cli_home"
# .lanes-provider: "claude" (or none) is today's behavior; a provider this
# Lanes doesn't know is never launched (as Claude or otherwise).
profiles_dir="$cli_home/Library/Application Support/Lanes/profiles"
print claude > "$profiles_dir/Work/.lanes-provider"
check "provider: an explicit claude changes nothing" cli_says "$work_cfg -p hi" claude work -- -p hi
rm "$profiles_dir/Work/.lanes-provider"
mkdir -p "$profiles_dir/Odd"
print future-app > "$profiles_dir/Odd/.lanes-provider"
check "provider: an unknown one isn't launched" sh -c '! HOME="$1" PATH="/usr/bin:/bin" zsh bin/lanes launch odd 2>"$1/err" && grep -q "runs .future-app., which this version of Lanes can.t launch" "$1/err"' _ "$cli_home"
check "provider: its profile still lists" sh -c 'HOME="$1" zsh bin/lanes list | grep -q "^  Odd	"' _ "$cli_home"
rm -rf "$profiles_dir/Odd" "$cli_home/err"
# A ChatGPT profile: never Claude Code's, never "most room" for Claude.
mkdir -p "$profiles_dir/Gpt"
print chatgpt > "$profiles_dir/Gpt/.lanes-provider"
check "provider: lanes claude refuses a ChatGPT profile" sh -c '! HOME="$1" PATH="$1/bin:/usr/bin:/bin" zsh bin/lanes claude gpt 2>"$1/err" && grep -q "runs ChatGPT, not Claude" "$1/err"' _ "$cli_home"
printf 'Gpt\tteal\t0\t1\t\t1\t\t\t\t\t\t\tchatgpt\t18000\t604800\n' >> "$cli_home/Library/Application Support/Lanes/usage.tsv"
check "provider: --best stays on Claude profiles" cli_says "$work_cfg " claude --best
check "provider: ChatGPT clones get their own data and no self-update" sh -c 'out=$(zsh -c "source <(sed -n \"/^provider_launch_env()/,/^}/p\" bin/lanes); provider_launch_env chatgpt /p/Gpt; provider_launch_env claude /p/Work"); [ "$out" = "$(printf "CODEX_ELECTRON_USER_DATA_PATH=/p/Gpt\nCODEX_SPARKLE_ENABLED=false")" ]'
# `lanes codex`: Codex on a ChatGPT profile's own Codex home, like `lanes claude`.
print -r -- '#!/bin/sh
echo "${CODEX_HOME-unset} $*"' > "$cli_home/bin/codex"
chmod +x "$cli_home/bin/codex"
gpt_home="$profiles_dir/Gpt/codex-home"
check "codex: runs on the profile's Codex home" cli_says "$gpt_home exec hi" codex gpt -- exec hi
check "codex: passes args without --" cli_says "$gpt_home --version" codex gpt --version
check "codex: --best picks the roomiest ChatGPT profile" cli_says "$gpt_home " codex --best
check "codex: default clears CODEX_HOME" sh -c 'CODEX_HOME=/x HOME="$1" PATH="$1/bin:/usr/bin:/bin" zsh bin/lanes codex default 2>/dev/null | grep -qx "unset "' _ "$cli_home"
check "codex: refuses a Claude profile" sh -c '! HOME="$1" PATH="$1/bin:/usr/bin:/bin" zsh bin/lanes codex work 2>"$1/err" && grep -q "runs Claude, not ChatGPT" "$1/err"' _ "$cli_home"
check "codex: unknown profile fails" sh -c '! HOME="$1" PATH="$1/bin:/usr/bin:/bin" zsh bin/lanes codex ghost' _ "$cli_home"
check "codex: no profile prints its usage" sh -c '! HOME="$1" PATH="$1/bin:/usr/bin:/bin" zsh bin/lanes codex 2>"$1/err" && grep -q "Usage: lanes codex <name>" "$1/err"' _ "$cli_home"
rm "$cli_home/bin/codex"
# Without one on PATH: ChatGPT.app's own copy, else how to get it.
bundled=""
for a in /Applications/ChatGPT.app "$HOME/Applications/ChatGPT.app"; do
  [[ -x "$a/Contents/Resources/codex-cli/bin/codex" ]] && { bundled="$a/Contents/Resources/codex-cli/bin/codex"; break }
done
if [[ -n "$bundled" ]]; then
  check "codex: falls back to ChatGPT.app's copy" sh -c '[ "$(HOME="$1" PATH=/usr/bin:/bin zsh -c "source <(sed -n \"/^provider_value()/,/^}/p;/^find_codex_cli()/,/^}/p\" bin/lanes); find_codex_cli")" = "$2" ]' _ "$cli_home" "$bundled"
else
  check "codex: says how to install it" sh -c '! HOME="$1" PATH=/usr/bin:/bin zsh bin/lanes codex gpt 2>"$1/err" && grep -q "npm install -g @openai/codex" "$1/err"' _ "$cli_home"
fi
# The same name on two apps: "Work" on Claude and on ChatGPT. The second
# one's folder is "Work (ChatGPT)", named in .lanes-name. A command that
# isn't about one app doesn't guess; lanes claude and lanes codex know.
gw_dir="$profiles_dir/Work (ChatGPT)"
mkdir -p "$gw_dir"
print chatgpt > "$gw_dir/.lanes-provider"
print Work > "$gw_dir/.lanes-name"
cp "$cli_home/Library/Application Support/Lanes/usage.tsv" "$cli_home/usage.tsv.saved"
printf 'Work\tblue\t0\t70\t\t5\t\t\t\t\t\t\tchatgpt\t18000\t604800\n' >> "$cli_home/Library/Application Support/Lanes/usage.tsv"
print -r -- '#!/bin/sh
echo "${CODEX_HOME-unset} $*"' > "$cli_home/bin/codex"
chmod +x "$cli_home/bin/codex"
lanes_two() { HOME="$cli_home" PATH="$cli_home/bin:/usr/bin:/bin" NO_COLOR=1 LANES_FROM_CHOOSER=1 zsh bin/lanes "$@" }
check "same name: lanes claude takes Claude's Work" cli_says "$work_cfg -p hi" claude work -- -p hi
check "same name: lanes codex takes ChatGPT's Work" cli_says "$gw_dir/codex-home hi" codex work -- hi
check "same name: launch doesn't guess" sh -c '! HOME="$1" PATH="$1/bin:/usr/bin:/bin" zsh bin/lanes launch work 2>"$1/err" && grep -q "more than one app" "$1/err" && grep -q "lanes launch claude:work" "$1/err" && grep -q "lanes launch chatgpt:work" "$1/err"' _ "$cli_home"
check "same name: color doesn't guess" sh -c '! HOME="$1" zsh bin/lanes color work teal 2>/dev/null' _ "$cli_home"
check "same name: chatgpt:work picks one" sh -c 'HOME="$1" zsh bin/lanes color chatgpt:work teal >/dev/null 2>&1 && grep -qx teal "$2/.lanes-color" && [ ! -f "$1/Library/Application Support/Lanes/profiles/Work/.lanes-color" ]' _ "$cli_home" "$gw_dir"
check "same name: so does --provider" sh -c 'HOME="$1" zsh bin/lanes color work --provider chatgpt pink >/dev/null 2>&1 && grep -qx pink "$2/.lanes-color"' _ "$cli_home" "$gw_dir"
check "same name: a prefix that contradicts the command fails" sh -c '! HOME="$1" PATH="$1/bin:/usr/bin:/bin" zsh bin/lanes codex claude:work 2>/dev/null' _ "$cli_home"
check "same name: list shows each with its app" sh -c 'out=$(HOME="$1" zsh bin/lanes list); printf "%s\n" "$out" | grep -q "^  Work	Claude	" && printf "%s\n" "$out" | grep -q "^  Work	ChatGPT	.*Work (ChatGPT)"' _ "$cli_home"
check "same name: refs name the app" sh -c '[ "$(HOME="$1" zsh bin/lanes list --refs | LC_ALL=C sort | tr "\n" " ")" = "Gpt chatgpt:Work claude:Work " ]' _ "$cli_home"
check "same name: usage says which" sh -c 'out=$(HOME="$1" NO_COLOR=1 zsh bin/lanes usage 2>/dev/null); printf "%s\n" "$out" | grep -q "Work · Claude .*20%" && printf "%s\n" "$out" | grep -q "Work · ChatGPT .*70%" && printf "%s\n" "$out" | grep -q "  Gpt "' _ "$cli_home"
check "same name: Claude Code's status line is Claude's Work" cli_says "Work · 5h 20% · week 30%" usage --statusline work
print -r -- "{\"Work\":[{\"t\":$(date +%s),\"h\":12.5,\"w\":3}],\"Work (ChatGPT)\":[{\"t\":$(date +%s),\"h\":40,\"w\":2}]}" > "$cli_home/Library/Application Support/Lanes/usage-history.json"
check "same name: history labels both" sh -c 'out=$(HOME="$1" zsh bin/lanes history); printf "%s\n" "$out" | grep -q "^Work · Claude,.*,12.5,3$" && printf "%s\n" "$out" | grep -q "^Work · ChatGPT,.*,40,2$"' _ "$cli_home"
check "same name: history of one" sh -c 'out=$(HOME="$1" zsh bin/lanes history chatgpt:work); [ "$(printf "%s\n" "$out" | wc -l | tr -d " ")" = 2 ] && printf "%s\n" "$out" | grep -q "^Work · ChatGPT,"' _ "$cli_home"
check "same name: history doesn't guess either" sh -c '! HOME="$1" zsh bin/lanes history work 2>/dev/null' _ "$cli_home"
rm -f "$cli_home/Library/Application Support/Lanes/usage-history.json"
# Renaming rewrites the name only: the folder (data, sign-ins, history) stays.
check "rename: out of the shared name" lanes_two rename chatgpt:work office
check "rename: the folder stays, the name changes" sh -c '[ -d "$1" ] && grep -qx Office "$1/.lanes-name"' _ "$gw_dir"
check "rename: no longer ambiguous" cli_says "$gw_dir/codex-home " codex office
check "rename: refs follow" sh -c '[ "$(HOME="$1" zsh bin/lanes list --refs | LC_ALL=C sort | tr "\n" " ")" = "Gpt Office Work " ]' _ "$cli_home"
check "rename: not onto another profile of that app" sh -c '! HOME="$1" LANES_FROM_CHOOSER=1 zsh bin/lanes rename office gpt 2>"$1/err" && grep -q "already have a ChatGPT profile called .Gpt." "$1/err"' _ "$cli_home"
check "rename: back into the shared name" lanes_two rename office work
check "rename: shared again" sh -c '[ "$(HOME="$1" zsh bin/lanes list --refs | LC_ALL=C sort | tr "\n" " ")" = "Gpt chatgpt:Work claude:Work " ]' _ "$cli_home"
check "rename: onto its folder's name drops .lanes-name" sh -c 'HOME="$1" LANES_FROM_CHOOSER=1 zsh bin/lanes rename gpt solo >/dev/null 2>&1 && grep -qx Solo "$2/Gpt/.lanes-name" && HOME="$1" LANES_FROM_CHOOSER=1 zsh bin/lanes rename solo gpt >/dev/null 2>&1 && [ ! -e "$2/Gpt/.lanes-name" ]' _ "$cli_home" "$profiles_dir"
# A clone that can't move (here: something in the way that can't be
# deleted) leaves the profile under its old name, with its clone.
apps_dir="$cli_home/Library/Application Support/Lanes/apps"
mkdir -p "$profiles_dir/Stuck" "$apps_dir/Claude Stuck.app" "$apps_dir/Claude Moved.app/x"
chmod 555 "$apps_dir/Claude Moved.app"
check "rename: a clone that can't move keeps the old name" sh -c '! HOME="$1" LANES_FROM_CHOOSER=1 zsh bin/lanes rename stuck moved 2>"$1/err" && grep -q "keeps its name" "$1/err" && [ ! -e "$2/Stuck/.lanes-name" ] && [ -d "$3/Claude Stuck.app" ]' _ "$cli_home" "$profiles_dir" "$apps_dir"
chmod 755 "$apps_dir/Claude Moved.app"
rm -rf "$profiles_dir/Stuck" "$apps_dir/Claude Stuck.app" "$apps_dir/Claude Moved.app"
check "remove: doesn't guess" sh -c '! HOME="$1" zsh bin/lanes remove work --delete-data 2>/dev/null && [ -d "$2/Work" ] && [ -d "$3" ]' _ "$cli_home" "$profiles_dir" "$gw_dir"
# ChatGPT keeps read-only folders in its profile; a link out of it is only unlinked.
mkdir -p "$gw_dir/ro/sub" "$cli_home/outside" && touch "$gw_dir/ro/sub/f" "$cli_home/outside/f"
ln -s "$cli_home/outside" "$gw_dir/ro/link"
chmod 555 "$gw_dir/ro/sub" "$gw_dir/ro" "$cli_home/outside"
check "remove: one Work leaves the other" sh -c 'HOME="$1" LANES_FROM_CHOOSER=1 zsh bin/lanes remove chatgpt:work --delete-data >/dev/null 2>&1 && [ ! -e "$3" ] && [ -d "$2/Work/claude-config" ]' _ "$cli_home" "$profiles_dir" "$gw_dir"
check "remove: what a link points to is untouched" sh -c '[ -f "$1/f" ] && [ "$(stat -f %Lp "$1")" = 555 ]' _ "$cli_home/outside"
chmod 755 "$cli_home/outside"
check "remove: the other resolves alone again" cli_says "$work_cfg -p hi" claude work -- -p hi
cp "$cli_home/usage.tsv.saved" "$cli_home/Library/Application Support/Lanes/usage.tsv"
rm -f "$cli_home/bin/codex" "$cli_home/usage.tsv.saved"
rm -rf "$profiles_dir/Gpt" "$cli_home/err"
# Other windows than Claude's are labeled by their window, in the status
# line, run-out notes and history; Claude's output stays as it was.
usage_tsv="$cli_home/Library/Application Support/Lanes/usage.tsv"
cp "$usage_tsv" "$cli_home/usage.tsv.saved"
far=$(( $(date +%s) + 10 * 86400 ))
printf 'Free\tpink\t0\t40\t\t\t\t\t%s\t\t\t\tchatgpt\t2592000\t\nPlus\tteal\t0\t18\t\t33\t\t\t\t\t\t\tchatgpt\t18000\t604800\n' "$far" >> "$usage_tsv"
check "statusline: a 30-day limit is labeled 30d" sh -c '[ "$(HOME="$1" NO_COLOR=1 zsh bin/lanes usage --statusline free)" = "Free · 30d 40% · out ~$(date -r "$2" "+%b %d %H:%M")" ]' _ "$cli_home" "$far"
check "statusline: Plus reads like Claude's" cli_says "Plus · 5h 18% · week 33%" usage --statusline plus
check "usage: a run-out over a week away shows its date" sh -c 'HOME="$1" NO_COLOR=1 zsh bin/lanes usage 2>&1 | grep -q "30-day limit is used up around $(date -r "$2" "+%b %d %H:%M")"' _ "$cli_home" "$far"
cp "$cli_home/usage.tsv.saved" "$usage_tsv"
hist="$cli_home/Library/Application Support/Lanes/usage-history.json"
now=$(date +%s)
print -r -- "{\"Work\":[{\"t\":$now,\"h\":12.5,\"w\":3}]}" > "$hist"
check "history: Claude's columns unchanged" sh -c '[ "$(HOME="$1" zsh bin/lanes history | head -1)" = "profile,time,five_hour,weekly" ] && HOME="$1" zsh bin/lanes history | grep -q "^Work,.*,12.5,3$"' _ "$cli_home"
print -r -- "{\"Work\":[{\"t\":$now,\"h\":12.5,\"w\":3}],\"Free\":[{\"t\":$now,\"h\":40,\"hw\":2592000}]}" > "$hist"
check "history: other windows are named" sh -c 'out=$(HOME="$1" zsh bin/lanes history); [ "$(printf "%s\n" "$out" | head -1)" = "profile,time,limit1,window1,limit2,window2" ] && printf "%s\n" "$out" | grep -q "^Free,.*,40,30d,,$" && printf "%s\n" "$out" | grep -q "^Work,.*,12.5,5h,3,7d$"' _ "$cli_home"
rm -f "$hist" "$cli_home/usage.tsv.saved"
check "statusline: profile from CLAUDE_CONFIG_DIR" sh -c '[ "$(CLAUDE_CONFIG_DIR="$2" HOME="$1" NO_COLOR=1 zsh bin/lanes usage --statusline)" = "Work · 5h 20% · week 30%" ]' _ "$cli_home" "$work_cfg"
check "statusline: Default without it" cli_says "Default · 5h 92% · week 10%" usage --statusline
check "statusline: red at 90%" sh -c 'HOME="$1" zsh bin/lanes usage --statusline default | grep -q "$(printf "\033\\[31m92%%")"' _ "$cli_home"

# `lanes statusline` edits settings.json: adds, keeps the rest, leaves others alone.
mkdir -p "$cli_home/Library/Application Support/Lanes/profiles/Own/claude-config" "$work_cfg"
print -r -- '{"model":"opus"}' > "$work_cfg/settings.json"
print -r -- '{"statusLine":{"type":"command","command":"mine.sh"}}' > "$cli_home/Library/Application Support/Lanes/profiles/Own/claude-config/settings.json"
sl_state() { lanes_cli statusline --tsv | awk -F'\t' -v p="$1" '$1 == p { print $2 }' }
check "statusline: starts off" test "$(sl_state Work)" = off
check "statusline on: succeeds" lanes_cli statusline on
check "statusline on: adds it" test "$(sl_state Work)" = on
check "statusline on: keeps other settings" grep -q '"model": "opus"' "$work_cfg/settings.json"
check "statusline on: keeps a backup" grep -q '"model":"opus"' "$work_cfg/settings.json.lanes-backup"
check "statusline on: leaves a custom one alone" test "$(sl_state Own)" = other
check "statusline off: removes it" sh -c 'HOME="$1" zsh bin/lanes statusline off work >/dev/null && ! grep -q statusLine "$2/settings.json"' _ "$cli_home" "$work_cfg"
check "whats-new: prints this version" sh -c 'zsh bin/lanes whats-new | head -1 | grep -qF "Lanes $1:"' _ "$version"
check "whats-new: hides try comments" sh -c '! zsh bin/lanes whats-new | grep -q "<!--"'
rm -rf "$cli_home"

# with_lock, on its own: a killed holder's lock doesn't block, and a live
# holder's lock does (here after 1s, not 2 min).
lock_dir=${$(mktemp -d):A}
lock_fn() { print -r -- 'warn() { print -u2 -- "$*" }'; sed -n '/^with_lock() {/,/^}/p' bin/lanes | sed 's/{1\.\.600}/{1..5}/' }
print -r -- "$(lock_fn)" > "$lock_dir/fn.zsh"
hold_lock() { zsh -c 'zmodload -F zsh/system b:zsystem; zmodload zsh/zselect; : >> "$1"; zsystem flock "$1"; touch "$1.held"; zselect -t 3000' _ "$1" & }
wait_held() { local i; for i in {1..50}; do [[ -e "$1.held" ]] && return 0; sleep 0.1; done; return 1 }
hold_lock "$lock_dir/a.lock"; lock_holder=$!
wait_held "$lock_dir/a.lock"; kill -9 $lock_holder 2>/dev/null; wait $lock_holder 2>/dev/null || true
check "lock: a killed holder's lock doesn't block" zsh -c 'source "$1/fn.zsh"; with_lock "$1/a.lock" touch "$1/ran-a" && [ -e "$1/ran-a" ]' _ "$lock_dir"
hold_lock "$lock_dir/b.lock"; lock_holder=$!
wait_held "$lock_dir/b.lock"
check "lock: a live holder's lock isn't, and nothing runs" zsh -c 'source "$1/fn.zsh"; ! with_lock "$1/b.lock" touch "$1/ran-b" 2>/dev/null && [ ! -e "$1/ran-b" ]' _ "$lock_dir"
kill $lock_holder 2>/dev/null
rm -rf "$lock_dir"
if [[ "${1:-}" != "--no-build" ]]; then
  scripts/build.sh >/dev/null 2>&1 || { print -- "FAIL build"; exit 1 }
fi

universal() { [[ "$(lipo -archs "$1")" == *arm64* && "$(lipo -archs "$1")" == *x86_64* ]] }
check "app binary is universal" universal "$APP/Contents/MacOS/Lanes"
check "helper binary is universal" universal "$APP/$HELPER_REL"
WIDGET="$APP/Contents/PlugIns/LanesWidget.appex"
check "widget binary is universal" universal "$WIDGET/Contents/MacOS/LanesWidget"
check "widget is a WidgetKit extension" test "$(/usr/libexec/PlistBuddy -c 'Print :NSExtension:NSExtensionPointIdentifier' "$WIDGET/Contents/Info.plist")" = com.apple.widgetkit-extension
check "widget enters at NSExtensionMain" sh -c '"$1" 2>&1 | grep -q "XPC Service cannot be run directly"' _ "$WIDGET/Contents/MacOS/LanesWidget"
check "widget is sandboxed" sh -c 'codesign -d --entitlements - "$1" 2>/dev/null | grep -q com.apple.security.app-sandbox' _ "$WIDGET"
check "signature verifies" codesign --verify --deep --strict "$APP"
check "Info.plist claims claude:// and codex://" sh -c '/usr/libexec/PlistBuddy -c "Print :CFBundleURLTypes" "$1/Contents/Info.plist" | grep -q "claude" && /usr/libexec/PlistBuddy -c "Print :CFBundleURLTypes" "$1/Contents/Info.plist" | grep -q "codex"' _ "$APP"
check "Info.plist version is $version" test "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Contents/Info.plist")" = "$version"
check "bundled lanes is bin/lanes" cmp bin/lanes "$APP/Contents/Resources/lanes"
check "app has its icon" cmp app/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
check "app bundles the changelog" cmp CHANGELOG.md "$APP/Contents/Resources/CHANGELOG.md"
check "changelog has an entry for $version" python3 scripts/changelog.py title "$version"
check "website changelog builds" sh -c 'python3 scripts/changelog.py html site/changelog.html "$(mktemp)"'

# ---- first launch of a downloaded copy, in a sandbox HOME -------------------

sandbox=${$(mktemp -d):A}
label="io.github.pego.lanes.test-$$"
trap 'launchctl bootout "gui/$(id -u)/$label" 2>/dev/null; rm -rf "$sandbox"' EXIT
mkdir -p "$sandbox/Applications" "$sandbox/Library/Application Support/Lanes/profiles/Test" "$sandbox/Applications/Claude Test.app"
cp build/Lanes.zip "$sandbox/"
xattr -w com.apple.quarantine "0083;$(printf %x "$(date +%s)");Safari;$(uuidgen)" "$sandbox/Lanes.zip"
ditto -x -k "$sandbox/Lanes.zip" "$sandbox/Applications"
installed="$sandbox/Applications/Lanes.app"
cached="$sandbox/Library/Caches/Lanes/Lanes Helper.app"
launcher="$sandbox/Applications/Claude Test.app"

quarantined() { xattr -p com.apple.quarantine "$1" }
not_quarantined() { ! xattr -rl "$1" | grep -q com.apple.quarantine }
# Exit 3 = no app with that pid; a quarantined helper is SIGKILLed instead.
helper_runs() { "$1" focus 999999; [[ $? == 3 ]] }
setup() { HOME="$sandbox" LANES_WATCH_LABEL="$label" zsh "$installed/Contents/Resources/lanes" setup "$@" }

check "download is quarantined" quarantined "$installed/$HELPER_REL"
check "setup succeeds" setup --if-needed
check "setup records version and location" grep -qxF "$version $installed/Contents/Resources/lanes" "$sandbox/Library/Caches/Lanes/setup"
check "cached helper is not quarantined" not_quarantined "$cached"
check "cached helper runs" helper_runs "$cached/Contents/MacOS/Lanes Helper"
check "launcher rebuilt as an applet" test -x "$launcher/Contents/MacOS/applet"
check "launcher bundles this lanes" cmp bin/lanes "$launcher/Contents/Resources/lanes"
check "launcher lanes is not quarantined" not_quarantined "$launcher/Contents/Resources/lanes"
check "launcher signature verifies" codesign --verify "$launcher"
check "watchdog points at the app's lanes" grep -qF "$installed/Contents/Resources/lanes" "$sandbox/Library/LaunchAgents/$label.plist"
check "launcher has a Lanes bundle id" test "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$launcher/Contents/Info.plist")" = io.github.pego.lanes.profile.test
check "setup leaves the app's signature intact" codesign --verify --deep --strict "$installed"
doctor() { HOME="$sandbox" LANES_WATCH_LABEL="$label" zsh "$installed/Contents/Resources/lanes" doctor "$@" }
# doctor exits 1 when a check fails, and grep -q quitting early SIGPIPEs it;
# the report is what's tested here.
doctor_says() { { doctor --tsv || true } | grep -q "^$1	$2	" }
check "doctor: launcher in place" doctor_says ok "launcher:Test"
check "doctor: setup is current" doctor_says ok setup
check "doctor: TSV rows have five fields" sh -c 'HOME="$1" LANES_WATCH_LABEL="$2" zsh "$3" doctor --tsv | awk -F"\t" "NF != 5 { bad = 1 } END { exit bad }"' _ "$sandbox" "$label" "$installed/Contents/Resources/lanes"
mkdir -p "$sandbox/Library/Application Support/Lanes/profiles/Orphan"
check "doctor: a missing launcher fails" sh -c '! HOME="$1" LANES_WATCH_LABEL="$2" zsh "$3" doctor >/dev/null 2>&1' _ "$sandbox" "$label" "$installed/Contents/Resources/lanes"
check "doctor: flags it with a fix" doctor_says fail "launcher:Orphan"
rmdir "$sandbox/Library/Application Support/Lanes/profiles/Orphan"
# Two Claude profiles on one account: a warning naming both, never the account.
acct_dir="$sandbox/Library/Application Support/Lanes/profiles"
mkdir -p "$acct_dir/Twin"
for d in Test Twin; do print '{"lastKnownAccountUuid":"00000000-test"}' > "$acct_dir/$d/config.json"; done
check "doctor: two profiles on one account warn" doctor_says warn "account:Test,Twin"
check "doctor: the warning doesn't show the account" sh -c '! HOME="$1" LANES_WATCH_LABEL="$2" zsh "$3" doctor --tsv | grep -q 00000000-test' _ "$sandbox" "$label" "$installed/Contents/Resources/lanes"
print '{"lastKnownAccountUuid":"11111111-test"}' > "$acct_dir/Twin/config.json"
check "doctor: different accounts don't" sh -c '! HOME="$1" LANES_WATCH_LABEL="$2" zsh "$3" doctor --tsv | grep -q "	account:"' _ "$sandbox" "$label" "$installed/Contents/Resources/lanes"
rm -rf "$acct_dir/Twin" "$acct_dir/Test/config.json"
# Shared memory: the app's lanes-mcp, registered in a lane, shared by its color.
lanes_mem() { HOME="$sandbox" LANES_WATCH_LABEL="$label" LANES_FROM_CHOOSER=1 zsh "$installed/Contents/Resources/lanes" memory "$@" }
mem_tool="$sandbox/Library/Application Support/Lanes/bin/lanes-mcp"
desktop_cfg="$acct_dir/Test/claude_desktop_config.json"
check "memory: the app ships lanes-mcp" test -x "$installed/Contents/Resources/lanes-mcp"
check "memory: on succeeds" lanes_mem on test
check "memory: lanes-mcp installed beside the profiles" test -x "$mem_tool"
check "memory: lanes-mcp is not quarantined" not_quarantined "$mem_tool"
check "memory: registered in Claude Desktop's config" sh -c 'grep -qF "\"--lane\"" "$1" && grep -qF "$2" "$1"' _ "$desktop_cfg" "$mem_tool"
check "memory: status says on" sh -c 'HOME="$1" LANES_FROM_CHOOSER=1 zsh "$2" memory --tsv | grep -q "^Test	claude	on	"' _ "$sandbox" "$installed/Contents/Resources/lanes"
# Two lanes of one color share; another color sees nothing.
mkdir -p "$acct_dir/Twin" "$acct_dir/Other"
cp "$acct_dir/Test/.lanes-color" "$acct_dir/Twin/.lanes-color" 2>/dev/null || true
print red > "$acct_dir/Other/.lanes-color"
[[ "$(cat "$acct_dir/Test/.lanes-color" 2>/dev/null)" == red ]] && print blue > "$acct_dir/Other/.lanes-color"
mcp_call() {
  printf '%s\n' '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18"}}' \
    "{\"jsonrpc\":\"2.0\",\"id\":2,\"method\":\"tools/call\",\"params\":{\"name\":\"$2\",\"arguments\":$3}}" |
    HOME="$sandbox" "$mem_tool" --lane "$1"
}
check "memory: remember saves a file" sh -c '[ -n "$(printf "%s" "$1" | grep "Saved as")" ]' _ "$(mcp_call Test remember '{"text":"Bianchi pays at 60 days."}')"
check "memory: the same color recalls it" sh -c 'printf "%s" "$1" | grep -q "Bianchi pays at 60 days"' _ "$(mcp_call Twin recall '{"query":"bianchi"}')"
check "memory: another color doesn't" sh -c '! printf "%s" "$1" | grep -q "Bianchi"' _ "$(mcp_call Other recall '{"query":"bianchi"}')"
check "memory: a lane that isn't a profile gets an error" sh -c 'printf "%s" "$1" | grep -q "isError"' _ "$(mcp_call ../x recall '{}')"
# The hooks: in Claude Code's settings.json, and they add the matches to a
# message's context; the Stop hook's extractor saves what the lane's own
# model (here a stand-in lanes) picks out. The snapshot lists what was saved
# on purpose, never the extractor's facts: nobody reviewed them.
hooks_cfg="$acct_dir/Test/claude-config/settings.json"
check "memory: hooks registered in Claude Code's settings" sh -c 'grep -q "lanes-mcp'"'"' hook prompt" "$1" && grep -q "lanes-mcp'"'"' hook stop" "$1"' _ "$hooks_cfg"
check "memory: the prompt hook adds matching memories" sh -c 'printf "%s" "{\"prompt\":\"what about bianchi\",\"session_id\":\"t1\"}" | HOME="$1" "$2" hook prompt --lane Test | grep -q "additionalContext.*Bianchi pays at 60 days"' _ "$sandbox" "$mem_tool"
print -r -- '#!/bin/sh
printf "%s\n" "$@" > "$0.args"
cat > "$0.stdin"
out="" prev=""
for a in "$@"; do [ "$prev" = "-o" ] && out="$a"; prev="$a"; done
answer="[\"Rossi wants estimates in person-days.\"]"
if [ -n "$out" ]; then echo "$answer" > "$out"; else echo "$answer"; fi' > "$sandbox/fake-lanes"
chmod +x "$sandbox/fake-lanes"
printf '%s' '{"prompt":"Rossi wants estimates in person-days","session_id":"t2"}' | HOME="$sandbox" "$mem_tool" hook prompt --lane Test >/dev/null
printf '%s' '{"session_id":"t2"}' | HOME="$sandbox" "$mem_tool" hook stop --lane Test --lanes "$sandbox/fake-lanes"
# Only the color folders: the message itself waits in memory/.pending.
saved_by_extractor() { grep -l "Rossi wants estimates" "$sandbox/Library/Application Support/Lanes/memory/"*/*.md 2>/dev/null | head -1 }
for i in {1..50}; do [[ -n "$(saved_by_extractor)" ]] && break; sleep 0.1; done
check "memory: the extractor saves what the model picked out" sh -c 'grep -q "tags: auto" "$1"' _ "$(saved_by_extractor)"
check "memory: the extractor's model gets no tools" grep -qx -- "--tools=" "$sandbox/fake-lanes.args"
check "memory: the message goes on stdin, not in the arguments" sh -c 'grep -q "Rossi wants" "$1.stdin" && ! grep -q "Rossi" "$1.args"' _ "$sandbox/fake-lanes"
# ChatGPT's extractor: the same, without the lane's MCP servers or hooks.
mkdir -p "$acct_dir/Gpt"
print chatgpt > "$acct_dir/Gpt/.lanes-provider"
cp "$acct_dir/Test/.lanes-color" "$acct_dir/Gpt/.lanes-color" 2>/dev/null || true
rm -f "$sandbox/fake-lanes.args"
printf '%s' '{"prompt":"Neri wants invoices by email","session_id":"g1"}' | HOME="$sandbox" "$mem_tool" hook prompt --lane Gpt >/dev/null
printf '%s' '{"session_id":"g1"}' | HOME="$sandbox" "$mem_tool" hook stop --lane Gpt --lanes "$sandbox/fake-lanes"
for i in {1..50}; do grep -q "Neri" "$sandbox/fake-lanes.stdin" 2>/dev/null && break; sleep 0.1; done
check "memory: ChatGPT's extractor skips the lane's config and hooks" sh -c 'grep -qx -- --ignore-user-config "$1.args" && grep -qx -- features.codex_hooks=false "$1.args" && grep -q "Neri wants" "$1.stdin" && ! grep -q "Neri" "$1.args"' _ "$sandbox/fake-lanes"
rm -rf "$acct_dir/Gpt"
check "memory: the snapshot lists what was saved in CLAUDE.md" grep -q "Bianchi pays at 60 days" "$acct_dir/Test/claude-config/CLAUDE.md"
check "memory: but not the extractor's facts" sh -c '! grep -q "Rossi" "$1"' _ "$acct_dir/Test/claude-config/CLAUDE.md"
lanes_sb_color() { HOME="$sandbox" LANES_WATCH_LABEL="$label" LANES_FROM_CHOOSER=1 zsh "$installed/Contents/Resources/lanes" color test "$1" >/dev/null 2>&1 }
mem_color=$(cat "$acct_dir/Test/.lanes-color" 2>/dev/null || echo orange)
lanes_sb_color pink
check "memory: another color's memories leave CLAUDE.md with the color" sh -c '[ "$(cat "$1")" = pink ] && ! grep -q "Bianchi" "$2"' _ "$acct_dir/Test/.lanes-color" "$acct_dir/Test/claude-config/CLAUDE.md"
lanes_sb_color "$mem_color"
check "memory: and come back with it" grep -q "Bianchi pays at 60 days" "$acct_dir/Test/claude-config/CLAUDE.md"
check "memory: no extraction with the extractor off" sh -c 'HOME="$1" LANES_FROM_CHOOSER=1 zsh "$2" memory extractor off >/dev/null && printf "%s" "{\"prompt\":\"Verdi pays cash\",\"session_id\":\"t3\"}" | HOME="$1" "$3" hook prompt --lane Test >/dev/null && printf "%s" "{\"session_id\":\"t3\"}" | HOME="$1" "$3" hook stop --lane Test --lanes "$1/fake-lanes"; sleep 1; ! grep -rqs "Verdi" "$1/Library/Application Support/Lanes/memory/"*/; HOME="$1" LANES_FROM_CHOOSER=1 zsh "$2" memory extractor on >/dev/null' _ "$sandbox" "$installed/Contents/Resources/lanes" "$mem_tool"
check "memory: hooks do nothing in the extractor's own session" sh -c '[ -z "$(printf "%s" "{\"prompt\":\"bianchi\"}" | LANES_MEMORY_EXTRACTOR=1 HOME="$1" "$2" hook prompt --lane Test)" ]' _ "$sandbox" "$mem_tool"
check "memory: off removes it" lanes_mem off test
check "memory: and its hooks" sh -c '! grep -q lanes-mcp "$1"' _ "$hooks_cfg"
check "memory: and the snapshot" sh -c '! grep -q lanes-memory "$1"' _ "$acct_dir/Test/claude-config/CLAUDE.md"
rm -f "$sandbox/fake-lanes" "$sandbox/fake-lanes.args" "$sandbox/fake-lanes.stdin"
# Settings and notes that are links into a dotfiles folder stay links, with
# their permissions; notes that aren't UTF-8 are left as they are.
mem_dots="$sandbox/dots"
mkdir -p "$mem_dots"
rm -f "$hooks_cfg" "$hooks_cfg.lanes-backup" "$acct_dir/Test/claude-config/CLAUDE.md"
print -r -- '{"model":"x"}' > "$mem_dots/settings.json"
print -r -- '# Mine' > "$mem_dots/CLAUDE.md"
chmod 600 "$mem_dots/settings.json" "$mem_dots/CLAUDE.md"
ln -s "$mem_dots/settings.json" "$hooks_cfg"
ln -s "$mem_dots/CLAUDE.md" "$acct_dir/Test/claude-config/CLAUDE.md"
lanes_mem on test >/dev/null 2>&1
check "memory: linked settings and notes stay links" sh -c '[ -L "$1" ] && [ -L "$2" ] && grep -q lanes-mcp "$3/settings.json" && grep -q lanes-memory:start "$3/CLAUDE.md"' _ "$hooks_cfg" "$acct_dir/Test/claude-config/CLAUDE.md" "$mem_dots"
check "memory: and private files stay private" sh -c '[ "$(stat -f %Lp "$1/settings.json" "$1/CLAUDE.md" "$2" | sort -u)" = 600 ]' _ "$mem_dots" "$hooks_cfg.lanes-backup"
lanes_mem off test >/dev/null 2>&1
check "memory: off leaves linked files as they were" sh -c '[ "$(cat "$1/CLAUDE.md")" = "# Mine" ] && ! grep -q lanes-mcp "$1/settings.json" && grep -q "\"model\"" "$1/settings.json"' _ "$mem_dots"
# A linked file that another lane, or Claude Code outside Lanes, reads too
# gets nothing from Lanes, and loses what it had: one lane's memory and
# hooks would reach the others, in another color or account.
lanes_mem on test >/dev/null 2>&1
mkdir -p "$acct_dir/Twin/claude-config" "$sandbox/.claude"
ln -s "$mem_dots/settings.json" "$acct_dir/Twin/claude-config/settings.json"
ln -s "$mem_dots/CLAUDE.md" "$sandbox/.claude/CLAUDE.md"
mem_out=$(lanes_mem on test 2>&1)
check "memory: a file another lane or Claude Code reads too is reported" sh -c 'printf "%s" "$1" | grep -q "out of .*/settings.json" && printf "%s" "$1" | grep -q "out of .*/CLAUDE.md"' _ "$mem_out"
check "memory: and Lanes takes its hooks and notes out of it" sh -c '! grep -q lanes-mcp "$1/settings.json" && grep -q "\"model\"" "$1/settings.json" && [ "$(cat "$1/CLAUDE.md")" = "# Mine" ]' _ "$mem_dots"
check "memory: hooks left in a shared file do nothing" sh -c 'out=$(printf "%s" "{\"prompt\":\"what about bianchi\",\"session_id\":\"t4\"}" | HOME="$1" "$2" hook prompt --lane Test); [ -z "$out" ]' _ "$sandbox" "$mem_tool"
lanes_mem off test >/dev/null 2>&1
rm -rf "$acct_dir/Twin/claude-config" "$sandbox/.claude"
rm -f "$hooks_cfg" "$hooks_cfg.lanes-backup" "$acct_dir/Test/claude-config/CLAUDE.md"
# A folder linked as a whole counts before its files exist.
check "memory: a lane's own files aren't shared" sh -c '[ -z "$(HOME="$1" "$2" shared --lane Test "$3")" ]' _ "$sandbox" "$mem_tool" "$acct_dir/Test/claude-config/CLAUDE.md"
ln -s "$acct_dir/Test/claude-config" "$sandbox/.claude"
check "memory: a linked folder is shared before its files exist" sh -c '[ ! -e "$3" ] && [ "$(HOME="$1" "$2" shared --lane Test "$3")" = shared ]' _ "$sandbox" "$mem_tool" "$acct_dir/Test/claude-config/CLAUDE.md"
rm -f "$sandbox/.claude"
rm -rf "$mem_dots"
printf '# caff\350\n' > "$acct_dir/Test/claude-config/CLAUDE.md"
lanes_mem on test >/dev/null 2>&1
check "memory: notes that aren't UTF-8 are left alone" sh -c '[ "$(cat "$1" | xxd -p)" = "$(printf "# caff\350\n" | xxd -p)" ]' _ "$acct_dir/Test/claude-config/CLAUDE.md"
lanes_mem off test >/dev/null 2>&1
rm -f "$hooks_cfg" "$hooks_cfg.lanes-backup" "$acct_dir/Test/claude-config/CLAUDE.md"
check "memory: and leaves no entry" sh -c '! grep -q lanes-mcp "$1"' _ "$desktop_cfg"
check "memory: a server named lanes of the user's own is left alone" sh -c 'printf "%s\n" "{\"mcpServers\":{\"lanes\":{\"command\":\"/x/mine\"}}}" > "$1" && HOME="$2" LANES_FROM_CHOOSER=1 zsh "$3" memory on test >/dev/null 2>&1; grep -q /x/mine "$1" && ! grep -q lanes-mcp "$1"' _ "$desktop_cfg" "$sandbox" "$installed/Contents/Resources/lanes"
check "memory: invalid JSON is left alone and reported" sh -c 'printf "{nope" > "$1" && ! HOME="$2" LANES_FROM_CHOOSER=1 zsh "$3" memory on test >/dev/null 2>&1; [ "$(cat "$1")" = "{nope" ]' _ "$desktop_cfg" "$sandbox" "$installed/Contents/Resources/lanes"
rm -rf "$acct_dir/Twin" "$acct_dir/Other" "$desktop_cfg" "$desktop_cfg.lanes-backup" "$acct_dir/Test/.lanes-memory" "$sandbox/Library/Application Support/Lanes/memory" "$hooks_cfg.lanes-backup"
# A ChatGPT profile, where ChatGPT is installed (its app is only read).
if [[ -d /Applications/ChatGPT.app ]]; then
  lanes_sb() { HOME="$sandbox" LANES_WATCH_LABEL="$label" LANES_FROM_CHOOSER=1 zsh "$installed/Contents/Resources/lanes" "$@" }
  gpt_dir="$sandbox/Library/Application Support/Lanes/profiles/Gpt"
  check "memory: new-lanes on" lanes_sb memory new-lanes on
  check "chatgpt: add --provider succeeds" lanes_sb add gpt --provider chatgpt --color blue
  check "memory: a new lane starts with it on" test -f "$gpt_dir/.lanes-memory"
  check "memory: new-lanes off" lanes_sb memory new-lanes off
  rm -f "$gpt_dir/.lanes-memory"
  check "chatgpt: it records its provider" grep -qx chatgpt "$gpt_dir/.lanes-provider"
  check "chatgpt: launcher is named after ChatGPT" test -x "$sandbox/Applications/ChatGPT Gpt.app/Contents/MacOS/applet"
  check "chatgpt: launcher signature verifies" codesign --verify "$sandbox/Applications/ChatGPT Gpt.app"
  check "chatgpt: without --provider, a ChatGPT name isn't guessed" sh -c '! HOME="$1" LANES_FROM_CHOOSER=1 zsh "$2" add gpt 2>"$1/err" && grep -q "add gpt --provider chatgpt" "$1/err" && grep -q "add gpt --provider claude" "$1/err"' _ "$sandbox" "$installed/Contents/Resources/lanes"
  check "chatgpt: a Claude profile writes no provider file" test ! -e "$sandbox/Library/Application Support/Lanes/profiles/Test/.lanes-provider"
  check "chatgpt: doctor checks ChatGPT is installed" doctor_says ok chatgpt
  gpt_toml="$gpt_dir/codex-home/config.toml"
  check "chatgpt: memory on works before its first launch, with no codex-home" sh -c '[ ! -e "${3%/*}" ] && HOME="$1" LANES_FROM_CHOOSER=1 zsh "$2" memory on chatgpt:gpt && grep -qx "\[mcp_servers.lanes\]" "$3"' _ "$sandbox" "$installed/Contents/Resources/lanes" "$gpt_toml"
  rm -f "$gpt_dir/.lanes-memory"
  mkdir -p "${gpt_toml:h}"
  printf 'model = "x"' > "$gpt_toml"
  check "chatgpt: memory on adds an [mcp_servers.lanes] table" sh -c 'HOME="$1" LANES_FROM_CHOOSER=1 zsh "$2" memory on chatgpt:gpt && grep -qx "\[mcp_servers.lanes\]" "$3" && grep -qx "model = \"x\"" "$3"' _ "$sandbox" "$installed/Contents/Resources/lanes" "$gpt_toml"
  check "chatgpt: recall needs no approval, the other tools do" sh -c '[ "$(grep -A1 -x "\[mcp_servers.lanes.tools.recall\]" "$1" | tail -1)" = "approval_mode = \"approve\"" ] && [ "$(grep -c approval_mode "$1")" = 1 ]' _ "$gpt_toml"
  check "chatgpt: memory on adds Codex hooks" sh -c 'grep -q "lanes-mcp'"'"' hook prompt" "$1"' _ "$gpt_dir/codex-home/hooks.json"
  check "chatgpt: memory off takes it out again" sh -c 'HOME="$1" LANES_FROM_CHOOSER=1 zsh "$2" memory off chatgpt:gpt && ! grep -q lanes "$3" && grep -qx "model = \"x\"" "$3"' _ "$sandbox" "$installed/Contents/Resources/lanes" "$gpt_toml"
  # ChatGPT rewrites the file as it starts: its own settings end up around and
  # between Lanes' tables, and the last newline goes.
  printf '%s\n' '# top' 'notify = ["x"]' '' '[mcp_servers.lanes]' '# Lanes' 'command = "/L/bin/lanes-mcp"' 'args = ["--lane", "Gpt"]' '' \
    '[mcp_servers.lanes.tools.recall]' 'approval_mode = "approve"' '' '# mine' '[mcp_servers.lanes_other]' 'command = "y"' '' \
    '[plugins."a@b"]' > "$gpt_toml"
  printf 'enabled = true' >> "$gpt_toml"
  chmod 600 "$gpt_toml"
  printf '%s\n' '# top' 'notify = ["x"]' '' '' '# mine' '[mcp_servers.lanes_other]' 'command = "y"' '' '[plugins."a@b"]' 'enabled = true' > "$sandbox/want.toml"
  check "chatgpt: memory off keeps the settings ChatGPT wrote around it" sh -c 'HOME="$1" LANES_FROM_CHOOSER=1 zsh "$2" memory off chatgpt:gpt && cmp "$3" "$1/want.toml"' _ "$sandbox" "$installed/Contents/Resources/lanes" "$gpt_toml"
  check "chatgpt: and the file's permissions" sh -c '[ "$(stat -f %Lp "$1")" = 600 ]' _ "$gpt_toml"
  printf '[mcp_servers.lanes]\ncommand = "/x/mine"\n' > "$gpt_toml"
  check "chatgpt: a server named lanes of the user's own is left alone" sh -c 'HOME="$1" LANES_FROM_CHOOSER=1 zsh "$2" memory on chatgpt:gpt; HOME="$1" LANES_FROM_CHOOSER=1 zsh "$2" memory off chatgpt:gpt; [ "$(cat "$3")" = "$(printf "[mcp_servers.lanes]\ncommand = \"/x/mine\"")" ]' _ "$sandbox" "$installed/Contents/Resources/lanes" "$gpt_toml"
  check "chatgpt: doctor finds its launcher" doctor_says ok "launcher:Gpt"
  check "chatgpt: statusline leaves it out" sh -c '! HOME="$1" zsh "$2" statusline --tsv | grep -q "^Gpt"' _ "$sandbox" "$installed/Contents/Resources/lanes"
  # "Test" on ChatGPT next to the Claude "Test": its own folder, launcher
  # and bundle id; each launcher opens its own.
  tg_dir="$sandbox/Library/Application Support/Lanes/profiles/Test (ChatGPT)"
  check "same name: add Test on ChatGPT too" lanes_sb add test --provider chatgpt --color green
  check "same name: its folder names the app" sh -c 'grep -qx chatgpt "$1/.lanes-provider" && grep -qx Test "$1/.lanes-name"' _ "$tg_dir"
  check "same name: two launchers, each its app's" sh -c 'test -x "$1/Applications/ChatGPT Test.app/Contents/MacOS/applet" && test -x "$1/Applications/Claude Test.app/Contents/MacOS/applet"' _ "$sandbox"
  check "same name: their bundle ids differ" sh -c '[ "$(/usr/libexec/PlistBuddy -c "Print :CFBundleIdentifier" "$1/Applications/ChatGPT Test.app/Contents/Info.plist")" = io.github.pego.lanes.profile.test-chatgpt ] && [ "$(/usr/libexec/PlistBuddy -c "Print :CFBundleIdentifier" "$1/Applications/Claude Test.app/Contents/Info.plist")" = io.github.pego.lanes.profile.test ]' _ "$sandbox"
  check "same name: each launcher opens its own" sh -c 'osadecompile "$1/Applications/ChatGPT Test.app/Contents/Resources/Scripts/main.scpt" | grep -q "chatgpt:test" && osadecompile "$1/Applications/Claude Test.app/Contents/Resources/Scripts/main.scpt" | grep -q "claude:test"' _ "$sandbox"
  check "same name: doctor checks both launchers" sh -c '{ HOME="$1" LANES_WATCH_LABEL="$2" zsh "$3" doctor --tsv; true; } | grep -q "^ok	launcher:Test (ChatGPT)	Test · ChatGPT: launcher in place"' _ "$sandbox" "$label" "$installed/Contents/Resources/lanes"
  check "same name: a rename rebuilds its launcher" sh -c 'HOME="$1" LANES_WATCH_LABEL="$2" LANES_FROM_CHOOSER=1 zsh "$3" rename chatgpt:test trial >/dev/null 2>&1 && test -x "$1/Applications/ChatGPT Trial.app/Contents/MacOS/applet" && test ! -e "$1/Applications/ChatGPT Test.app" && [ "$(/usr/libexec/PlistBuddy -c "Print :CFBundleIdentifier" "$1/Applications/ChatGPT Trial.app/Contents/Info.plist")" = io.github.pego.lanes.profile.test-chatgpt ]' _ "$sandbox" "$label" "$installed/Contents/Resources/lanes"
  check "same name: removing one leaves the other" sh -c 'HOME="$1" LANES_WATCH_LABEL="$2" LANES_FROM_CHOOSER=1 zsh "$3" remove trial --delete-data >/dev/null 2>&1 && test ! -e "$4" && test ! -e "$1/Applications/ChatGPT Trial.app" && test -x "$1/Applications/Claude Test.app/Contents/MacOS/applet" && test -d "$1/Library/Application Support/Lanes/profiles/Test"' _ "$sandbox" "$label" "$installed/Contents/Resources/lanes" "$tg_dir"
  lanes_sb remove gpt --delete-data >/dev/null 2>&1
fi
# Lane colors: the palette's names map to the stored ones, and the helper
# draws an icon with its plate in the lane color.
lanes_pal() { HOME="$sandbox" LANES_WATCH_LABEL="$label" LANES_FROM_CHOOSER=1 zsh "$installed/Contents/Resources/lanes" "$@" }
pal_dir="$sandbox/Library/Application Support/Lanes/profiles/Pal"
check "colors: add takes a palette name" lanes_pal add pal --color coral
check "colors: stored under its old name" grep -qx orange "$pal_dir/.lanes-color"
check "colors: lime is new" lanes_pal color pal lime
check "colors: lime is stored" grep -qx lime "$pal_dir/.lanes-color"
check "colors: azure is blue" sh -c 'HOME="$1" LANES_FROM_CHOOSER=1 zsh "$2" color pal Azure >/dev/null && grep -qx blue "$3/.lanes-color"' _ "$sandbox" "$installed/Contents/Resources/lanes" "$pal_dir"
check "colors: an unknown one lists the palette" sh -c 'HOME="$1" zsh "$2" color pal mauve 2>&1 | grep -qF "orange yellow lime green teal blue purple pink red"' _ "$sandbox" "$installed/Contents/Resources/lanes"
lanes_pal remove pal --delete-data >/dev/null 2>&1
recolored="$sandbox/recolored.icns"
check "helper recolors an icon" "$cached/Contents/MacOS/Lanes Helper" recolor "$launcher" "$recolored" 0.31 0.66 0.94 0.9 0.4 0.25 0.975 0.975 0.975
check "the recolored icon is a full icns" sh -c 'iconutil -c iconset "$1" -o "$2" && test -f "$2/icon_512x512@2x.png"' _ "$recolored" "$sandbox/recolored.iconset"

touch -t 200001010000 "$launcher"
setup --if-needed >/dev/null 2>&1
check "setup --if-needed skips when current" test "$(stat -f %Sm -t %Y "$launcher")" = 2000

# ---- profile names ----------------------------------------------------------

profiles="$sandbox/Library/Application Support/Lanes/profiles"
lanes() { HOME="$sandbox" LANES_WATCH_LABEL="$label" LANES_FROM_CHOOSER=1 zsh bin/lanes "$@" }
fails_with() { local msg="$1" out; shift; out=$(lanes "$@" 2>&1) && return 1; [[ "$out" == *"$msg"* ]] }
says() { local msg="$1"; shift; [[ "$(lanes "$@" 2>&1)" == *"$msg"* ]] }
color_is() { test "$(cat "$profiles/$1/.lanes-color")" = "$2" }

check "add refuses Default" fails_with "is your main Claude" add DEFAULT
check "add joins an unquoted name" lanes add client acme --color blue
check "  into one profile, with its color" color_is "Client Acme" blue
check "add takes a dash name after --" lanes add --color green -- -work
check "  as a profile" color_is Work green
check "add refuses an unknown option" fails_with "Unknown option '--colour'" add work --colour blue
check "remove refuses an unquoted name" fails_with "quote a name" remove client acme
check "  and keeps the profile" test -d "$profiles/Client Acme"
check "launch suggests quoting a name" fails_with 'lanes launch "client acme"' launch client acme
check "launch --best with extras is a usage error" fails_with "Usage: lanes launch" launch --best now
check "color takes an unquoted name" lanes color client acme teal
check "  and sets it" color_is "Client Acme" teal
mkdir -p "$profiles/Default"
check "an old Default profile is told to rename" says "<New Name>" color default red
rm -rf "$profiles/Default"

# ---- clone icons -------------------------------------------------------------
# A stand-in Claude.app that exits as soon as it opens, so profiles really
# launch (the clone, its icon) without running anything. It isn't protected
# by App Management (unsigned, never launched by LaunchServices), so these
# checks can't see a refused write: they check that a clone is never
# written to in place, but replaced by a fresh bundle (a new inode).
icons=${$(mktemp -d):A}
icon_lanes="$installed/Contents/Resources/lanes"
mkdir -p "$icons/Apps/Claude.app/Contents/MacOS" "$icons/Apps/Claude.app/Contents/Resources"
print -r -- '<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>Claude</string>
<key>CFBundleIdentifier</key><string>io.github.pego.lanes.test-standin</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>1.0</string>
</dict></plist>' > "$icons/Apps/Claude.app/Contents/Info.plist"
print -r -- '#!/bin/sh
[ "$1" = --hold ] && sleep 30
exit 0' > "$icons/Apps/Claude.app/Contents/MacOS/Claude"
chmod +x "$icons/Apps/Claude.app/Contents/MacOS/Claude"
cp app/AppIcon.icns "$icons/Apps/Claude.app/Contents/Resources/electron.icns"
icon_profiles="$icons/Library/Application Support/Lanes/profiles"
icon_clones="$icons/Library/Application Support/Lanes/apps"
# Waits for every stand-in it started to exit: a clone is only replaced
# while nothing runs from it, so a launch right after one would skip it.
lanes_icons() {
  HOME="$icons" LANES_APP_DIRS="$icons/Apps" LANES_WATCH_LABEL="$label-icons" LANES_FROM_CHOOSER=1 zsh "$icon_lanes" "$@"
  local rc=$? i
  for i in {1..50}; do pgrep -f "$icons/Library/Application Support/Lanes/apps/" >/dev/null || break; sleep 0.1; done
  return $rc
}
flag_byte() { xattr -px com.apple.FinderInfo "$1" 2>/dev/null | tr -d ' \n' | cut -c17-18 }
has_icon() { [[ -f "$1/Icon"$'\r' && "$(flag_byte "$1")" == 04 ]] }
inode() { stat -f %i "$1" }
no_leftovers() { [[ -z "$(ls -A "$icon_clones" | grep -E '\.(new|old)-[0-9]+\.app$')" ]] }
mkdir -p "$icon_profiles/Ico"
print teal > "$icon_profiles/Ico/.lanes-color"
ico="$icon_clones/Claude Ico.app"
lanes_icons launch ico >/dev/null 2>&1
check "icons: a first launch colors the clone" sh -c 'test -f "$1/Icon"$(printf "\r") && grep -qx "2 teal" "$2/.Claude Ico.app.icon"' _ "$ico" "$icon_clones"
# What a lost icon leaves: the custom-icon flag and no Icon file, which
# Finder and the Dock draw as a generic folder.
rm -f "$ico/Icon"$'\r'
check "icons: (a flag with no Icon file)" test "$(flag_byte "$ico")" = 04
before=$(inode "$ico")
lanes_icons launch ico >/dev/null 2>&1
check "icons: launch gives it its icon back" has_icon "$ico"
check "  on a fresh bundle, not written in place" test "$(inode "$ico")" != "$before"
check "  and stamps it" grep -qx "2 teal" "$icon_clones/.Claude Ico.app.icon"
check "  leaving nothing beside it" no_leftovers
# A clone that updated itself past the installed app: its new icon comes on
# a copy of itself, never on the older installed app.
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString 2.0" "$ico/Contents/Info.plist"
touch "$ico/Contents/own-update"
print -- "1 teal" > "$icon_clones/.Claude Ico.app.icon"
before=$(inode "$ico")
lanes_icons launch ico >/dev/null 2>&1
check "icons: a clone ahead of the app keeps its version" sh -c '[ "$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$1/Contents/Info.plist")" = 2.0 ] && test -e "$1/Contents/own-update"' _ "$ico"
check "  on a fresh bundle with its icon" sh -c 'test "$(stat -f %i "$1")" != "$2" && test -f "$1/Icon"$(printf "\r") && grep -qx "2 teal" "$3/.Claude Ico.app.icon"' _ "$ico" "$before" "$icon_clones"
# A running clone is left as it is; the new color comes on its next launch.
"$ico/Contents/MacOS/Claude" --hold &
held=$!
before=$(inode "$ico")
check "icons: color on a running clone waits" sh -c 'HOME="$1" LANES_APP_DIRS="$1/Apps" LANES_FROM_CHOOSER=1 zsh "$2" color ico pink 2>&1 | grep -q "changes the next time it starts"' _ "$icons" "$icon_lanes"
check "  and leaves its bundle alone" sh -c 'test "$(stat -f %i "$1")" = "$2" && grep -qx "2 teal" "$3/.Claude Ico.app.icon"' _ "$ico" "$before" "$icon_clones"
kill $held 2>/dev/null; wait $held 2>/dev/null
lanes_icons launch ico >/dev/null 2>&1
check "  until it launches again" grep -qx "2 pink" "$icon_clones/.Claude Ico.app.icon"
check "color: a stopped clone gets it at once" sh -c 'HOME="$1" LANES_APP_DIRS="$1/Apps" LANES_FROM_CHOOSER=1 zsh "$2" color ico teal >/dev/null 2>&1 && grep -qx "2 teal" "$3/.Claude Ico.app.icon" && test -f "$4/Icon"$(printf "\r")' _ "$icons" "$icon_lanes" "$icon_clones" "$ico"
# A helper that can't set icons: the flag must not stay without its file,
# and no stamp, so the next launch tries again.
cached_icons="$icons/Library/Caches/Lanes/Lanes Helper.app"
mv "$cached_icons" "$icons/helper-real.app"
mkdir -p "$cached_icons/Contents/MacOS" "$cached_icons/Contents/Resources"
cp app/AppIcon.icns "$cached_icons/Contents/Resources/AppIcon.icns"
print -r -- '#!/bin/sh
exit 3' > "$cached_icons/Contents/MacOS/Lanes Helper"
chmod +x "$cached_icons/Contents/MacOS/Lanes Helper"
rm -f "$ico/Icon"$'\r'
check "icons: a failed icon is reported" sh -c 'HOME="$1" LANES_APP_DIRS="$1/Apps" LANES_WATCH_LABEL="$2" LANES_FROM_CHOOSER=1 zsh "$3" launch ico 2>&1 >/dev/null | grep -q "Couldn.t color the icon of Claude Ico"' _ "$icons" "$label-icons" "$icon_lanes"
lanes_icons version >/dev/null 2>&1
check "  and clears the flag" sh -c '[ "$(xattr -px com.apple.FinderInfo "$1" 2>/dev/null | tr -d " \n" | cut -c17-18)" != 04 ]' _ "$ico"
check "  and leaves no stamp" test ! -e "$icon_clones/.Claude Ico.app.icon"
check "  nor anything beside it" no_leftovers
rm -rf "$cached_icons"
mv "$icons/helper-real.app" "$cached_icons"
lanes_icons launch ico >/dev/null 2>&1
check "  and the next launch colors it" has_icon "$ico"
# First launches after an update: every clone is re-iconed (old stamps) and
# the cached helper is replaced (older than the script), all at once.
for n in 1 2 3 4 5 6; do
  mkdir -p "$icon_profiles/Up$n"
  lanes_icons launch up$n >/dev/null 2>&1
  print -- "1 orange" > "$icon_clones/.Claude Up$n.app.icon"
done
touch -t 200001010000 "$cached_icons/Contents/MacOS/Lanes Helper"
for n in 1 2 3 4 5 6; do lanes_icons launch up$n >"$icons/up$n.log" 2>&1 & done
wait
check "icons: concurrent first launches after an update all get their icon" sh -c 'for n in 1 2 3 4 5 6; do c="$1/Claude Up$n.app"; test -f "$c/Icon"$(printf "\r") && grep -qx "2 orange" "$1/.Claude Up$n.app.icon" || exit 1; done' _ "$icon_clones"
check "  all colored, none plain" sh -c '! cat "$1"/up*.log | grep -q "Could not color\|Couldn.t color"' _ "$icons"
check "  and the helper was replaced" sh -c 'test "$(stat -f %Sm -t %Y "$1/Contents/MacOS/Lanes Helper")" != 2000 && "$1/Contents/MacOS/Lanes Helper" focus 999999; [ $? = 3 ]' _ "$cached_icons"
check "  with nothing left beside it" sh -c '[ "$(ls -A "$1" | grep -vx locks)" = "Lanes Helper.app" ]' _ "$icons/Library/Caches/Lanes"
check "  and no half-swapped clone" no_leftovers
launchctl bootout "gui/$(id -u)/$label-icons" 2>/dev/null
rm -rf "$icons"

# ---- setup with ChatGPT and no Claude Desktop --------------------------------
# Apps are only needed for their launchers: ChatGPT's are refreshed, Claude's
# wait for Claude.app, and setup says it's waiting for it.
gpt_only=${$(mktemp -d):A}
mkdir -p "$gpt_only/Apps/ChatGPT.app/Contents" "$gpt_only/Applications/ChatGPT Solo.app" "$gpt_only/Applications/Claude Old.app" \
  "$gpt_only/Library/Application Support/Lanes/profiles/Solo" "$gpt_only/Library/Application Support/Lanes/profiles/Old"
print chatgpt > "$gpt_only/Library/Application Support/Lanes/profiles/Solo/.lanes-provider"
setup_gpt() { HOME="$gpt_only" LANES_APP_DIRS="$gpt_only/Apps" LANES_WATCH_LABEL="$label-gpt" zsh "$installed/Contents/Resources/lanes" setup "$@" }
check "ChatGPT only: setup succeeds without Claude.app" setup_gpt
check "ChatGPT only: its launcher is refreshed" test -x "$gpt_only/Applications/ChatGPT Solo.app/Contents/MacOS/applet"
check "ChatGPT only: Claude's waits" test ! -e "$gpt_only/Applications/Claude Old.app/Contents"
check "ChatGPT only: setup waits for Claude.app" sh -c 'grep -q " launchers-pending claude$" "$1/Library/Caches/Lanes/setup"' _ "$gpt_only"
touch -t 200001010000 "$gpt_only/Applications/ChatGPT Solo.app"
setup_gpt --if-needed >/dev/null 2>&1
check "ChatGPT only: --if-needed skips while Claude is missing" test "$(stat -f %Sm -t %Y "$gpt_only/Applications/ChatGPT Solo.app")" = 2000
launchctl bootout "gui/$(id -u)/$label-gpt" 2>/dev/null
rm -rf "$gpt_only"

# ---- the DMG, the curl installer and `lanes update` -------------------------

check "dmg verifies" hdiutil verify -quiet build/Lanes.dmg
check "installer parses" sh -n site/install
# A bare PATH so the installer's CLI symlink never lands in a real bin dir.
fresh="$sandbox/Fresh"
check "curl installer installs" env HOME="$sandbox" PATH=/usr/bin:/bin:/usr/sbin:/sbin \
  LANES_RELEASE_ZIP=build/Lanes.zip LANES_INSTALL_DIR="$fresh" LANES_NO_OPEN=1 sh site/install
check "installed app is this build" cmp bin/lanes "$fresh/Lanes.app/Contents/Resources/lanes"
check "installed app is not quarantined" not_quarantined "$fresh/Lanes.app"
check "installed app's signature verifies" codesign --verify --deep --strict "$fresh/Lanes.app"

update() { HOME="$sandbox" LANES_WATCH_LABEL="$label" LANES_LATEST="$version" LANES_RELEASE_ZIP=build/Lanes.zip zsh "$installed/Contents/Resources/lanes" update "$@" }
update_says() { update --check | grep -qF "$1" }
check "update --check: up to date" update_says "up to date"
check "update: nothing to do when current" update
# Pretend the installed copy is old, then update it to this build.
sed -i '' 's/^LANES_VERSION=.*/LANES_VERSION="0.0.1"/' "$installed/Contents/Resources/lanes"
check "update --check: sees the new version" update_says "$version is available"
check "update installs" update
check "updated app is this build" cmp bin/lanes "$installed/Contents/Resources/lanes"
check "updated app's signature verifies" codesign --verify --deep --strict "$installed"
check "updated app is not quarantined" not_quarantined "$installed"
check "update re-ran setup" grep -qxF "$version $installed/Contents/Resources/lanes" "$sandbox/Library/Caches/Lanes/setup"

# The app runs `lanes update` as its own child, and must still be quit: macOS
# pkill skips its ancestors unless told otherwise. A script stands in for the
# app's binary (its command line holds the same path) and outlives the update
# unless the update kills it.
parent="$sandbox/Parent/Lanes.app"
mkdir -p "$sandbox/Parent"
ditto -x -k build/Lanes.zip "$sandbox/Parent"
sed -i '' 's/^LANES_VERSION=.*/LANES_VERSION="0.0.1"/' "$parent/Contents/Resources/lanes"
cat > "$parent/Contents/MacOS/Lanes" <<EOF
#!/bin/zsh
HOME=${(q)sandbox} LANES_WATCH_LABEL=${(q)label} LANES_LATEST=${(q)version} LANES_RELEASE_ZIP=${(q)PWD}/build/Lanes.zip \\
  LANES_NO_OPEN=1 zsh ${(q)parent}/Contents/Resources/lanes update --relaunch >/dev/null 2>&1 &
wait
sleep 60
EOF
chmod +x "$parent/Contents/MacOS/Lanes"
"$parent/Contents/MacOS/Lanes" &
fake=$!
for i in {1..150}; do kill -0 $fake 2>/dev/null || break; sleep 0.2; done
check "update quits the app that runs it" sh -c '! kill -0 "$1" 2>/dev/null' _ $fake
kill $fake 2>/dev/null
# Let the orphaned update (and its setup) finish before the sandbox goes.
for i in {1..300}; do pgrep -f "$parent/Contents/Resources/lanes" >/dev/null || break; sleep 0.2; done
check "update still replaces it" cmp bin/lanes "$parent/Contents/Resources/lanes"

(( fails == 0 )) && print -- "all passed" || { print -- "$fails failed"; exit 1 }
