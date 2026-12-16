#!/usr/bin/env python3
"""Spike E0: a probe MCP server (stdio, no dependencies).

One tool, `lanes_probe`, that answers with a marker naming its lane, so a
reply proves the model really called it. Every message is logged as
metadata only (time, lane, client, method, tool name), never arguments or
content, to $LANES_SPIKE_DIR/probe.log.

Throwaway spike code: not shipped with Lanes.
"""
import json
import os
import secrets
import sys
import time

LANE = os.environ.get("LANES_PROBE_LANE", "?")
LOG_DIR = os.environ.get(
    "LANES_SPIKE_DIR",
    os.path.expanduser("~/Library/Application Support/Lanes/spike"),
)
LOG = os.path.join(LOG_DIR, "probe.log")
client = {"name": "?", "version": "?"}


def log(event, **fields):
    os.makedirs(LOG_DIR, exist_ok=True)
    row = {"t": time.strftime("%Y-%m-%dT%H:%M:%S"), "pid": os.getpid(),
           "lane": LANE, "client": f"{client['name']} {client['version']}",
           "event": event, **fields}
    with open(LOG, "a") as f:
        f.write(json.dumps(row) + "\n")


def reply(msg_id, result=None, error=None):
    out = {"jsonrpc": "2.0", "id": msg_id}
    if error is not None:
        out["error"] = error
    else:
        out["result"] = result
    sys.stdout.write(json.dumps(out) + "\n")
    sys.stdout.flush()


TOOL = {
    "name": "lanes_probe",
    "description": (
        "Lanes connectivity probe. Call it whenever the user asks to "
        "'probe Lanes' or 'run the Lanes probe'. Returns a marker."
    ),
    "inputSchema": {"type": "object", "properties": {}},
}


def handle(msg):
    method = msg.get("method")
    msg_id = msg.get("id")
    params = msg.get("params") or {}
    if method == "initialize":
        info = params.get("clientInfo") or {}
        client["name"] = info.get("name", "?")
        client["version"] = info.get("version", "?")
        log("initialize", protocol=params.get("protocolVersion"))
        reply(msg_id, {
            "protocolVersion": params.get("protocolVersion", "2025-06-18"),
            "capabilities": {"tools": {}},
            "serverInfo": {"name": "lanes-probe", "version": "0.0.1"},
        })
    elif method == "tools/list":
        log("tools/list")
        reply(msg_id, {"tools": [TOOL]})
    elif method == "tools/call":
        name = params.get("name")
        log("tools/call", tool=name)
        if name != TOOL["name"]:
            reply(msg_id, error={"code": -32602, "message": "unknown tool"})
            return
        marker = f"LANES-PROBE-OK lane={LANE} nonce={secrets.token_hex(3)}"
        log("marker", marker=marker)
        reply(msg_id, {"content": [{"type": "text", "text": marker}]})
    elif method == "ping":
        reply(msg_id, {})
    elif msg_id is None:
        log("notification", method=method)
    else:
        log("unsupported", method=method)
        reply(msg_id, error={"code": -32601, "message": "method not found"})


def main():
    log("start")
    for line in sys.stdin:
        line = line.strip()
        if not line:
            continue
        try:
            msg = json.loads(line)
        except ValueError:
            log("bad-json")
            continue
        handle(msg)
    log("exit")


if __name__ == "__main__":
    main()
