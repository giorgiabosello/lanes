#!/usr/bin/env python3
"""Spike E0: summarize probe.log per lane tag and client.

For each (lane, client): did it start the server, list the tools, call the
probe, and when last. Throwaway spike code.
"""
import json
import os
import sys

log = sys.argv[1] if len(sys.argv) > 1 else os.path.expanduser(
    "~/Library/Application Support/Lanes/spike/probe.log")
rows = {}
clients_by_pid = {}
for line in open(log):
    r = json.loads(line)
    if r["client"] != "? ?":
        clients_by_pid[r["pid"]] = r["client"]
for line in open(log):
    r = json.loads(line)
    client = clients_by_pid.get(r["pid"], "(no initialize)")
    key = (r["lane"], client)
    s = rows.setdefault(key, {"starts": set(), "listed": 0, "calls": 0, "last": ""})
    s["starts"].add(r["pid"])
    s["listed"] += r["event"] == "tools/list"
    s["calls"] += r["event"] == "tools/call"
    s["last"] = max(s["last"], r["t"])

print(f"{'lane':<20} {'client':<28} {'starts':>6} {'listed':>6} {'calls':>5}  last")
for (lane, client), s in sorted(rows.items()):
    print(f"{lane:<20} {client:<28} {len(s['starts']):>6} {s['listed']:>6} "
          f"{s['calls']:>5}  {s['last']}")
