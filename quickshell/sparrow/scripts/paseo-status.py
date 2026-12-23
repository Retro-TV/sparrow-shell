#!/usr/bin/env python3
"""Local Paseo adapter for Sparrow Shell's agent badge and panel.

Contract:
- Talks to this machine's daemon only, through the npm Node CLI. The desktop
  AppImage shim on PATH is never run: it launches Electron and logs to stdout.
- `snapshot` is read-only: `ls` and `permit ls`; with `--detail` also the cached
  `usage ls` and `status`. Counts mode never emits names or IDs.
- `open` hands one currently listed agent to Paseo Desktop for review.
- `usage` forces one `usage ls --refresh`; only the panel opening asks for it.
- Output is bounded. Paths, prompts, account labels and raw stderr are dropped.
"""

from __future__ import annotations

import argparse
import json
import os
import re
import shutil
import subprocess
import sys
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
from typing import Any, Dict, List, Optional

MAX_OUTPUT = 4 * 1024 * 1024
MAX_AGENTS = 20
MAX_PERMISSIONS = 10
MAX_REPORTS = 6
MAX_WINDOWS = 8
MAX_DESCRIPTION = 240
ID_PATTERN = re.compile(r"[A-Za-z0-9][A-Za-z0-9._:-]{0,199}")

RUNNING_STATES = {"running", "initializing", "working", "active", "streaming", "busy",
                  "executing", "in_progress"}
WAITING_STATES = {"waiting", "needs_input", "needs-input", "needsinput", "awaiting_approval",
                  "awaiting-approval", "permission", "pending_permission", "blocked",
                  "input_required"}
INACTIVE_STATES = {"closed", "archived"}
STATE_ORDER = {"waiting": 0, "running": 1, "error": 2, "unknown": 3, "idle": 4}


class PaseoError(Exception):
    """Carries a coarse error code only."""


def classify_status(raw_status: Any) -> str:
    """Map a Paseo status into running | waiting | idle | error | unknown."""
    token = str(raw_status or "").strip().lower()
    if token in WAITING_STATES:
        return "waiting"
    if token in RUNNING_STATES:
        return "running"
    if token in ("idle", "error"):
        return token
    return "unknown"


def find_cli() -> Optional[str]:
    """Path of the Node CLI entry point, never the desktop app shim."""
    override = os.environ.get("SPARROW_PASEO_CLI")
    if override:
        return override if os.path.isfile(override) else None
    suffix = "lib/node_modules/@getpaseo/cli/bin/paseo"
    for prefix in (Path.home() / ".local", Path.home() / ".npm-global",
                   Path("/usr/local"), Path("/usr")):
        candidate = prefix / suffix
        if candidate.is_file():
            return str(candidate)
    found = shutil.which("paseo")
    if found:
        real = os.path.realpath(found)
        if real.endswith("@getpaseo/cli/bin/paseo"):
            return real
    return None


def extract_json_payload(stdout_text: str) -> Optional[Any]:
    """Extract a JSON array/object that may follow leading log lines."""
    decoder = json.JSONDecoder()
    for idx, ch in enumerate(stdout_text or ""):
        if ch not in "[{" or (idx > 0 and stdout_text[idx - 1] != "\n"):
            continue
        try:
            return decoder.raw_decode(stdout_text[idx:])[0]
        except json.JSONDecodeError:
            continue
    return None


def run_cli(cli: str, args: List[str], timeout: float) -> Any:
    env = dict(os.environ)
    # An inherited endpoint would silently show another machine as "local".
    env.pop("PASEO_HOST", None)
    try:
        proc = subprocess.run([cli, *args, "--json"], capture_output=True, text=True,
                              timeout=timeout, check=False, env=env, stdin=subprocess.DEVNULL)
    except subprocess.TimeoutExpired:
        raise PaseoError("timeout") from None
    except (OSError, UnicodeError):
        raise PaseoError("cli_failed") from None
    if proc.returncode != 0:
        raise PaseoError("cli_failed")
    if len(proc.stdout) > MAX_OUTPUT:
        raise PaseoError("invalid_output")
    payload = extract_json_payload(proc.stdout)
    if payload is None:
        raise PaseoError("invalid_output")
    return payload


def clean(value: Any, limit: int = 80) -> str:
    """One bounded line of printable text."""
    if not isinstance(value, str):
        return ""
    text = " ".join("".join(c if c.isprintable() else " " for c in value).split())
    return text if len(text) <= limit else text[: limit - 1] + "…"


def dicts(payload: Any, key: str = "") -> List[Dict[str, Any]]:
    if key and isinstance(payload, dict):
        payload = payload.get(key)
    if not isinstance(payload, list):
        raise PaseoError("invalid_output")
    return [item for item in payload if isinstance(item, dict)]


def active_agents(payload: Any) -> List[Dict[str, Any]]:
    """Agents that are neither closed nor archived."""
    return [a for a in dicts(payload, "agents" if isinstance(payload, dict) else "")
            if not a.get("archivedAt")
            and str(a.get("status") or a.get("state") or "").lower() not in INACTIVE_STATES]


def shape_permissions(payload: Any, names: Dict[str, str]) -> List[Dict[str, Any]]:
    """Pending requests belonging to listed (active) agents."""
    out = []
    for item in dicts(payload):
        agent, request = item.get("agentId"), item.get("id")
        if not isinstance(agent, str) or agent not in names or not isinstance(request, str):
            continue
        tool = clean(item.get("name"), 40)
        description = clean(item.get("description"), MAX_DESCRIPTION)
        out.append({
            "agentId": agent,
            "requestId": request,
            "agentName": names[agent],
            "tool": tool or "Request",
            "description": "" if description == "-" else description,
        })
    return out


def shape_agents(agents: List[Dict[str, Any]], waiting: set, host: str) -> List[Dict[str, Any]]:
    out = []
    for item in agents:
        ident = item.get("id")
        raw = clean(item.get("status") or item.get("state"), 24).lower()
        state = "waiting" if ident in waiting else classify_status(raw)
        provider, _, model = clean(item.get("provider"), 100).partition("/")
        out.append({
            "id": ident if isinstance(ident, str) else "",
            "name": clean(item.get("name"), 60) if item.get("name") != "-" else "",
            "provider": provider,
            "model": model,
            "host": host,
            "state": state,
            "status": raw or "unknown",
        })
    out.sort(key=lambda a: STATE_ORDER[a["state"]])
    return out


def shape_usage(payload: Any) -> List[Dict[str, Any]]:
    """Quota windows per source. Account labels and error text are dropped."""
    out = []
    for item in dicts(payload)[:MAX_REPORTS]:
        report = item.get("report") if isinstance(item.get("report"), dict) else {}
        fetched = item.get("successfulAt") or item.get("fetchedAt")
        status = clean(report.get("status"), 24) or "unknown"
        if status != "available":
            last = item.get("lastSuccessful")
            last = last if isinstance(last, dict) else {}
            fetched = last.get("fetchedAt")
            report = last.get("report") if isinstance(last.get("report"), dict) else {}
        windows = []
        for window in report.get("windows") or []:
            if not isinstance(window, dict):
                continue
            used = window.get("usedPct")
            windows.append({
                "label": clean(window.get("label"), 32),
                "usedPct": max(0, min(100, round(used))) if type(used) in (int, float) and float("-inf") < used < float("inf") else -1,
                "resetsAt": clean(window.get("resetsAt"), 40),
            })
        windows.sort(key=lambda w: -w["usedPct"])
        out.append({
            "source": clean(item.get("sourceLabel"), 32) or "Provider",
            "plan": clean(report.get("planLabel"), 24),
            "status": status,
            "fetchedAt": clean(fetched, 40),
            "windows": windows[:MAX_WINDOWS],
            "more": max(0, len(windows) - MAX_WINDOWS),
        })
    return out


def empty_snapshot(available: bool, error: str) -> Dict[str, Any]:
    return {"available": available, "ok": False, "running": 0, "waiting": 0, "idle": 0,
            "failed": 0, "unknown": 0, "error": error}


def snapshot(timeout_seconds: float = 5.0, detail: bool = False) -> Dict[str, Any]:
    timeout = max(1.0, min(15.0, float(timeout_seconds)))
    cli = find_cli()
    if not cli:
        return empty_snapshot(False, "cli_absent")

    commands = {"agents": ["ls", "--global", "--background"], "permits": ["permit", "ls"]}
    if detail:
        commands.update(usage=["usage", "ls"], status=["status"])

    def attempt(args: List[str]) -> Any:
        try:
            return run_cli(cli, args, timeout)
        except PaseoError as error:
            return error

    with ThreadPoolExecutor(max_workers=len(commands)) as pool:
        results = dict(zip(commands, pool.map(attempt, commands.values())))

    def part(key: str, shape) -> tuple:
        value = results[key]
        try:
            if isinstance(value, PaseoError):
                raise value
            return shape(value), ""
        except PaseoError as error:
            return None, str(error)

    agents, error = part("agents", active_agents)
    if agents is None:
        return empty_snapshot(True, error)

    names = {a["id"]: clean(a.get("name"), 60) or "Agent"
             for a in agents if isinstance(a.get("id"), str)}
    permissions, permits_error = part("permits", lambda v: shape_permissions(v, names))
    permissions = permissions or []
    waiting = {p["agentId"] for p in permissions}

    host = ""
    if detail:
        host = part("status", lambda v: clean(v.get("hostname") if isinstance(v, dict) else "", 40))[0] or ""
    shaped = shape_agents(agents, waiting, host)
    counts = {state: sum(a["state"] == state for a in shaped) for state in STATE_ORDER}
    result = {"available": True, "ok": True, "running": counts["running"],
              "waiting": counts["waiting"], "idle": counts["idle"], "failed": counts["error"],
              "unknown": counts["unknown"], "error": "", "permitsError": permits_error}
    if not detail:
        return result

    usage, usage_error = part("usage", shape_usage)
    result.update(
        detail=True,
        host=host,
        agents=shaped[:MAX_AGENTS],
        moreAgents=max(0, len(shaped) - MAX_AGENTS),
        permissions=permissions[:MAX_PERMISSIONS],
        morePermissions=max(0, len(permissions) - MAX_PERMISSIONS),
        usage=usage or [],
        usageError=usage_error,
    )
    return result


def refresh_usage(timeout_seconds: float = 30.0) -> Dict[str, Any]:
    """One explicit provider re-read of account quota. No model is run."""
    cli = find_cli()
    if not cli:
        return {"ok": False, "error": "cli_absent"}
    try:
        timeout = max(1.0, min(45.0, float(timeout_seconds)))
        return {"ok": True, "usage": shape_usage(run_cli(cli, ["usage", "ls", "--refresh"], timeout))}
    except PaseoError as error:
        return {"ok": False, "error": str(error)}


def open_agent(agent: str, timeout_seconds: float) -> Dict[str, Any]:
    """Pass the full, currently listed ID to the official desktop command."""
    if not ID_PATTERN.fullmatch(agent):
        return {"ok": False, "error": "invalid_target"}
    cli = find_cli()
    if not cli:
        return {"ok": False, "error": "cli_absent"}
    timeout = max(1.0, min(15.0, timeout_seconds))
    try:
        agents = active_agents(run_cli(cli, ["ls", "--global", "--background"], timeout))
    except PaseoError as error:
        return {"ok": False, "error": str(error)}
    if sum(a.get("id") == agent for a in agents) != 1:
        return {"ok": False, "error": "gone"}
    try:
        reply = run_cli(cli, ["agent", "open", agent], timeout)
    except PaseoError:
        return {"ok": False, "error": "open_failed"}
    if not isinstance(reply, dict) or reply.get("agentId") != agent or reply.get("status") != "opened":
        return {"ok": False, "error": "open_failed"}
    return {"ok": True}


def main(argv: Optional[List[str]] = None) -> int:
    parser = argparse.ArgumentParser(description="Local Paseo adapter")
    parser.add_argument("command", nargs="?", default="snapshot", choices=("snapshot", "open", "usage"))
    parser.add_argument("--agent", default="")
    parser.add_argument("--detail", action="store_true")
    parser.add_argument("--timeout", type=float, default=5.0, help="per-command timeout in seconds")
    args = parser.parse_args(argv)
    if args.command == "open":
        result = open_agent(args.agent, args.timeout)
    elif args.command == "usage":
        result = refresh_usage(args.timeout)
    else:
        result = snapshot(args.timeout, args.detail)
    sys.stdout.write(json.dumps(result) + "\n")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
