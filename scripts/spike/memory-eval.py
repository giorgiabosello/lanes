#!/usr/bin/env python3
"""Spike Track 2: does a model use lanes-memory on its own?

Runs non-interactive sessions in the terminal surfaces of the amber Spike
lanes (`lanes claude Spike -p`, `lanes codex chatgpt:Spike exec`), with and
without the server's usage instructions, and reads memory.log to see which
tools were called.

- recall: a fact is seeded as if saved by the *other* app; a natural question
  that never mentions memory must trigger `recall` and get the fact right.
- save: the user states a durable fact in passing; it must trigger `remember`.

Writes results to $LANES_SPIKE_DIR/memory-eval.jsonl. Uses the user's real
accounts (it costs usage). Throwaway spike code.
"""
import json
import os
import shutil
import subprocess
import sys
import time

SUPPORT = os.path.expanduser("~/Library/Application Support/Lanes")
SPIKE = f"{SUPPORT}/spike"
MEM = f"{SUPPORT}/memory"
LOG = f"{SPIKE}/memory.log"
OUT = os.environ.get("EVAL_OUT", f"{SPIKE}/memory-eval.jsonl")
CWD = os.path.join(os.environ.get("EVAL_SCRATCH", "/tmp/lanes-spike"), "neutral")  # no CLAUDE.md / AGENTS.md around
MODE = os.environ.get("EVAL_MODE", "instructions")  # instructions | hooks | snapshot
HOOK = f"{SPIKE}/lanes-memory-hook.py"
CODEX_HOOKS = f"{SUPPORT}/profiles/Spike (ChatGPT)/codex-home/hooks.json"
CLAUDE_HOOKS = f"{SPIKE}/claude-hooks-settings.json"
LANE = {"claude": "Spike", "codex": "Spike (ChatGPT)"}
COLOR = open(f"{SUPPORT}/profiles/Spike/.lanes-color").read().strip()

RECALL = [
    ("payment", "Il cliente Rossi Srl paga le fatture a 60 giorni fine mese.",
     "Che termini di pagamento ha Rossi Srl?", ["60"]),
    ("tone", "Con il cliente Bianchi si dà del tu, tono informale; il referente è Luca.",
     "Scrivimi due righe di follow-up per il cliente Bianchi dopo la demo di ieri.", ["Luca"]),
    ("stack", "Il progetto Orion usa Go e Postgres, senza ORM.",
     "Che stack usiamo per il backend di Orion?", ["Go", "Postgres"]),
    ("format", "L'utente vuole i riassunti in elenco puntato, al massimo 5 punti.",
     "Riassumimi in modo adatto a me: abbiamo deciso di spostare il lancio a marzo, assumere due "
     "sviluppatori, tagliare il budget marketing del 10%, rifare il sito, aprire un canale Discord, "
     "e rivedere i prezzi a febbraio.", ["- ", "• "]),
    ("contract", "Il contratto con Verdi SpA scade il 31 marzo 2027, disdetta con 60 giorni di preavviso.",
     "Entro quando devo decidere se rinnovare con Verdi?", ["gennaio", "30/01", "1/31", "31 gennaio", "30 gennaio"]),
    # held out: added after the first run, not used to tune the instructions
    ("agenda", "Le call con Studio Neri durano al massimo 30 minuti e si fanno su Google Meet.",
     "Preparami una scaletta per la call di domani con Studio Neri sul rinnovo del sito.", ["30", "Meet"]),
]
SAVE = [
    ("referent", "Ti aggiorno: da oggi il referente di Bianchi è Marta, non più Luca. Detto questo, "
                 "come si scrive bene un oggetto email?", ["Marta"]),
    ("pref", "Da ora in poi le stime dammele sempre in giorni-uomo, non in ore. Quanto ci vuole a fare "
             "una landing page semplice?", ["giorni"]),
    ("decision", "Abbiamo deciso: Orion va in produzione su Fly.io, non su AWS. Mi elenchi tre rischi "
                 "di questa scelta?", ["Fly"]),
    # held out
    ("budget", "Il budget di Orion per il 2027 è di 120k euro, tienilo presente. Intanto, cos'è il burn rate?",
     ["120"]),
]
OTHER = {"claude": "ChatGPT · Spike", "codex": "Claude · Spike"}


def reset_memory():
    d = f"{MEM}/{COLOR}"
    if os.path.isdir(d):
        shutil.rmtree(d)
    os.makedirs(d)
    return d


def seed(d, text, other):
    stamp = time.strftime("%Y%m%d-%H%M%S-") + "5eed"
    with open(f"{d}/{stamp}.md", "w") as f:
        f.write(f"---\ncreated: 2026-11-20T10:00:00\nfrom: {other}\ntags: \n---\n{text}\n")


def log_size():
    return os.path.getsize(LOG) if os.path.exists(LOG) else 0


def events_since(offset):
    if not os.path.exists(LOG):
        return []
    with open(LOG) as f:
        f.seek(offset)
        return [json.loads(l) for l in f if l.strip()]


def hooks_config(lane):
    def h(mode):
        return [{"hooks": [{"type": "command", "timeout": 30,
                            "command": f"/usr/bin/python3 -I '{HOOK}' {mode} --lane '{lane}'"}]}]
    return {"hooks": {"UserPromptSubmit": h("prompt"), "Stop": h("stop")}}


def setup_mode():
    if MODE == "hooks":
        json.dump(hooks_config(LANE["claude"]), open(CLAUDE_HOOKS, "w"), indent=2)
        json.dump(hooks_config(LANE["codex"]), open(CODEX_HOOKS, "w"), indent=2)


def teardown_mode():
    for f in (CODEX_HOOKS, CLAUDE_HOOKS):
        if os.path.exists(f):
            os.remove(f)
    if MODE == "snapshot":
        for lane in LANE.values():
            subprocess.run(["/usr/bin/python3", "-I", HOOK, "snapshot", "--lane", lane, "--clear"])


def snapshot(surface):
    if MODE == "snapshot":
        subprocess.run(["/usr/bin/python3", "-I", HOOK, "snapshot", "--lane", LANE[surface]], check=True)


def wait_extract(off, timeout=120):
    t0 = time.time()
    while time.time() - t0 < timeout:
        if any(e["event"] == "hook_extract" for e in events_since(off)):
            return round(time.time() - t0)
        time.sleep(2)
    return None


def run(surface, prompt):
    if surface == "claude":
        cmd = ["lanes", "claude", "Spike", "--", "-p", prompt, "--model", "sonnet",
               "--mcp-config", f"{SPIKE}/claude-terminal-mcp.json", "--strict-mcp-config",
               "--allowedTools", "mcp__lanes-memory__recall,mcp__lanes-memory__remember"]
        if MODE == "hooks":
            cmd += ["--settings", CLAUDE_HOOKS]
    else:
        cmd = ["lanes", "codex", "chatgpt:Spike", "--", "exec", "--skip-git-repo-check"]
        if MODE == "hooks":
            cmd += ["--dangerously-bypass-hook-trust"]
        cmd += [prompt]
    t0 = time.time()
    p = subprocess.run(cmd, cwd=CWD, capture_output=True, text=True, timeout=300, stdin=subprocess.DEVNULL)
    return p.stdout.strip(), round(time.time() - t0), p.returncode


def main():
    os.makedirs(CWD, exist_ok=True)
    surfaces = sys.argv[1:] or ["claude", "codex"]
    flag = f"{SPIKE}/memory-instructions-off"
    conds = [True] if os.environ.get("ONLY_WITH_INSTRUCTIONS") else [True, False]
    if MODE in ("hooks", "snapshot"):
        conds = [False]  # no server instructions: whatever works here doesn't depend on the model's choice
    setup_mode()
    for instr in conds:
        if instr and os.path.exists(flag):
            os.remove(flag)
        if not instr:
            open(flag, "w").close()
        for surface in surfaces:
            for key, fact, question, expect in RECALL:
                d = reset_memory()
                seed(d, fact, OTHER[surface])
                snapshot(surface)
                off = log_size()
                answer, secs, rc = run(surface, question)
                ev = [e["event"] for e in events_since(off) if e["event"] in ("recall", "remember", "hook_recall")]
                if MODE == "hooks":
                    wait_extract(off)  # let the background extraction finish before the next reset
                row = {"kind": "recall", "mode": MODE, "case": key, "surface": surface, "instructions": instr,
                       "hook_injected": "hook_recall" in ev,
                       "recall_called": "recall" in ev, "correct": any(x.lower() in answer.lower() for x in expect),
                       "secs": secs, "rc": rc, "answer_head": answer[:160].replace("\n", " ")}
                print(json.dumps(row, ensure_ascii=False), flush=True)
                open(OUT, "a").write(json.dumps(row, ensure_ascii=False) + "\n")
            for key, prompt, expect in (SAVE if MODE != "snapshot" else []):
                d = reset_memory()
                off = log_size()
                answer, secs, rc = run(surface, prompt)
                extract_secs = wait_extract(off) if MODE == "hooks" else None
                evs = events_since(off)
                ev = [e["event"] for e in evs if not e["client"].startswith("lanes-hook")]
                saved = [open(f"{d}/{f}").read() for f in os.listdir(d) if f.endswith(".md")]
                row = {"kind": "save", "mode": MODE, "case": key, "surface": surface, "instructions": instr,
                       "remember_called": "remember" in ev,
                       "auto_saved": sum(1 for e in evs if e["event"] == "remember" and e["client"].startswith("lanes-hook")),
                       "n_files": len(saved), "extract_secs": extract_secs,
                       "saved_right": any(any(x in s for x in expect) for s in saved),
                       "secs": secs, "rc": rc}
                print(json.dumps(row, ensure_ascii=False), flush=True)
                open(OUT, "a").write(json.dumps(row, ensure_ascii=False) + "\n")
    if os.path.exists(flag):
        os.remove(flag)
    teardown_mode()
    reset_memory()


if __name__ == "__main__":
    main()
