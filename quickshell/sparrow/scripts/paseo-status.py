#!/usr/bin/env python3
"""Local Paseo adapter for Sparrow Shell's agent badge and panel.

Contract:
- Reads local details via the npm CLI and remote activity via the local
  daemon's authenticated host routes. The desktop AppImage shim is never run.
- `snapshot` is read-only. Detail adds safe job rows and exact targets.
  Counts mode never emits names or IDs.
- `open` hands a revalidated agent to Paseo Desktop. `review` fetches one
  pending request on demand. `respond` rejects unsupported direct decisions.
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
MAX_SDK_AGENTS_PER_HOST = 100
MAX_ACTIVITY_JOBS = 12
ACTIVITY_ROLES = {"", "build", "review", "design", "test", "research", "plan", "debug"}
ACTIVITY_MODEL = re.compile(r"[A-Za-z0-9?][A-Za-z0-9. ?-]{0,23}(?: \(set\))?")
ID_PATTERN = re.compile(r"[A-Za-z0-9][A-Za-z0-9._:-]{0,199}")

FINGERPRINT = re.compile(r"[0-9a-f]{64}")
TARGET_ERRORS = {"invalid_target", "identity_mismatch", "host_unavailable", "gone",
                 "no_pending_request", "request_unavailable", "stale_request",
                 "review_in_paseo", "unconfirmed"}


def valid_id(value: Any) -> bool:
    return isinstance(value, str) and ID_PATTERN.fullmatch(value) is not None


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


def shape_permissions(payload: Any, agent_ids: set[str]) -> List[Dict[str, str]]:
    """Keep only pending identities. Request content is fetched on demand."""
    return [
        {"agentId": item["agentId"], "requestId": item["id"]}
        for item in dicts(payload)
        if isinstance(item.get("agentId"), str) and item["agentId"] in agent_ids
        and isinstance(item.get("id"), str)
    ]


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
            if used is None:
                remaining = window.get("remainingPct")
                if type(remaining) in (int, float) and 0 <= remaining <= 100:
                    used = 100 - remaining
            windows.append({
                "label": clean(window.get("label"), 32),
                "usedPct": max(0, min(100, round(used))) if type(used) in (int, float) and float("-inf") < used < float("inf") else -1,
                "resetsAt": clean(window.get("resetsAt"), 40),
                "paceUsedPct": used if type(used) in (int, float) and 0 <= used <= 100 else None,
                "durationSeconds": (window["durationSeconds"]
                                    if type(window.get("durationSeconds")) in (int, float)
                                    and 0 < window["durationSeconds"] < float("inf") else None),
                "runsOutAt": clean(window.get("runsOutAt"), 40),
            })
        windows.sort(key=lambda w: -w["usedPct"])
        out.append({
            "source": clean(item.get("sourceLabel"), 32) or "Provider",
            "plan": clean(report.get("planLabel"), 24),
            "status": status,
            "fetchedAt": clean(fetched, 40),
            "forecastAt": (clean(report.get("observedAt") or fetched, 40)
                           if status == "available" and not item.get("forecastStale") else ""),
            "windows": windows[:MAX_WINDOWS],
            "more": max(0, len(windows) - MAX_WINDOWS),
        })
    return out


def empty_snapshot(available: bool, error: str) -> Dict[str, Any]:
    return {"available": available, "ok": False, "running": 0, "waiting": 0, "idle": 0,
            "failed": 0, "unknown": 0, "error": error}


def activity_details(payload: Any) -> Dict[str, Any]:
    """Accept only the bounded display projection from the SDK helper."""
    fallback = {"activityJobs": [], "activityJobsOmitted": 0, "activityDetailsPartial": True}
    jobs = payload.get("activityJobs")
    omitted = payload.get("activityJobsOmitted")
    partial = payload.get("activityDetailsPartial")
    if (not isinstance(jobs, list) or len(jobs) > MAX_ACTIVITY_JOBS
            or type(omitted) is not int or not 0 <= omitted <= 500 - len(jobs)
            or (omitted > 0 and len(jobs) != MAX_ACTIVITY_JOBS) or type(partial) is not bool):
        return fallback
    safe = []
    for job in jobs:
        if not isinstance(job, dict):
            return fallback
        model, role = job.get("model"), job.get("role")
        origin, state = job.get("origin"), job.get("state")
        target = job.get("target")
        if (not isinstance(model, str) or not ACTIVITY_MODEL.fullmatch(model)
                or not isinstance(role, str) or role not in ACTIVITY_ROLES
                or origin not in ("local", "remote") or state not in ("running", "waiting")
                or not isinstance(target, dict) or not valid_id(target.get("agentId"))
                or not valid_id(target.get("serverId"))):
            return fallback
        safe.append({"model": model, "role": role, "origin": origin, "state": state,
                     "target": {"serverId": target["serverId"], "agentId": target["agentId"]}})
    return {"activityJobs": safe, "activityJobsOmitted": omitted, "activityDetailsPartial": partial}


def run_sdk(node: str, cli: str, request: Dict[str, Any]) -> Any:
    helper = Path(__file__).with_name("paseo-host-activity.mjs")
    try:
        proc = subprocess.run(
            [node, str(helper), cli], input=json.dumps(request),
            capture_output=True, text=True, timeout=4, check=False, env={},
        )
        return json.loads(proc.stdout) if proc.returncode == 0 else None
    except (OSError, ValueError, UnicodeError, subprocess.TimeoutExpired):
        return None


def remote_activity(cli: str, status: Any, *, diagnostic: bool = False,
                    local_jobs: Optional[List[tuple[str, str]]] = None,
                    local_only: bool = False) -> Dict[str, Any]:
    """Read counts through the CLI's bundled SDK, using only local owner IPC."""
    fallback = {"running": 0, "waiting": 0, "remoteHosts": 0, "partial": True}
    if local_jobs is not None:
        fallback.update(activity_details({}))
    if diagnostic:
        fallback["diagnostic"] = "helper_unavailable"
    node = shutil.which("node")
    if not node or not isinstance(status, dict):
        return fallback
    socket = status.get("ownerEndpoint")
    server = status.get("serverId")
    if (status.get("connectedDaemon") != "reachable" or not isinstance(socket, str)
            or not socket.startswith("/") or not isinstance(server, str) or not server):
        if diagnostic:
            fallback["diagnostic"] = "owner_endpoint_unavailable"
        return fallback
    request = {"socket": socket, "serverId": server}
    if local_jobs is not None:
        request["localJobs"] = local_jobs[:MAX_SDK_AGENTS_PER_HOST]
        request["localOnly"] = local_only
    result = run_sdk(node, cli, request)
    if not isinstance(result, dict) or type(result.get("partial")) is not bool:
        return fallback
    for key, limit in (("running", 400), ("waiting", 400), ("remoteHosts", 4)):
        if type(result.get(key)) is not int or not 0 <= result[key] <= limit:
            return fallback
    if diagnostic and result.get("diagnostic") in (
        "invalid_input", "owner_endpoint_unavailable", "owner_socket_unavailable",
        "sdk_unavailable", "sdk_construct_failed", "sdk_connect_failed",
        "sdk_directory_failed", "identity_mismatch", "sdk_ready",
    ):
        fallback["diagnostic"] = result["diagnostic"]
    fallback.update({key: result[key] for key in ("running", "waiting", "remoteHosts", "partial")})
    if local_jobs is not None:
        fallback.update(activity_details(result))
    return fallback


def snapshot(timeout_seconds: float = 5.0, detail: bool = False) -> Dict[str, Any]:
    timeout = max(1.0, min(15.0, float(timeout_seconds)))
    cli = find_cli()
    if not cli:
        return empty_snapshot(False, "cli_absent")

    commands = {"agents": ["ls", "--global", "--background"], "permits": ["permit", "ls"],
                "hosts": ["host", "ls"], "status": ["status"]}
    if detail:
        commands["usage"] = ["usage", "ls"]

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

    agent_ids = {a["id"] for a in agents if isinstance(a.get("id"), str)}
    permissions, permits_error = part("permits", lambda v: shape_permissions(v, agent_ids))
    permissions = permissions or []
    waiting = {p["agentId"] for p in permissions}

    status = results["status"]
    host = clean(status.get("hostname"), 40) if detail and isinstance(status, dict) else ""
    shaped = shape_agents(agents, waiting, host)
    counts = {state: sum(a["state"] == state for a in shaped) for state in STATE_ORDER}
    empty_registry = results["hosts"] == []
    remote = {"running": 0, "waiting": 0, "remoteHosts": 0, "partial": False}
    if detail and (counts["running"] or counts["waiting"] or not empty_registry):
        local_jobs = list({a["id"]: a["state"] for a in shaped
                           if a["id"] and a["state"] in ("running", "waiting")}.items())
        sdk = remote_activity(cli, status, local_jobs=local_jobs, local_only=empty_registry)
        if not empty_registry:
            remote = sdk
        metadata = activity_details(sdk)
    else:
        if not empty_registry:
            remote = remote_activity(cli, status)
        metadata = {"activityJobs": [], "activityJobsOmitted": 0, "activityDetailsPartial": False}
    result = {"available": True, "ok": True, "running": counts["running"] + remote["running"],
              "waiting": counts["waiting"] + remote["waiting"], "idle": counts["idle"], "failed": counts["error"],
              "unknown": counts["unknown"], "error": "", "permitsError": permits_error,
              "localRunning": counts["running"], "remoteRunning": remote["running"],
              "remoteHosts": remote["remoteHosts"], "remotePartial": remote["partial"],
              "partial": remote["partial"] or bool(permits_error)}
    if not detail:
        return result

    represented = len(metadata["activityJobs"]) + metadata["activityJobsOmitted"]
    metadata["activityDetailsPartial"] |= result["partial"] or represented != result["running"] + result["waiting"]
    result.update(metadata)
    usage, usage_error = part("usage", shape_usage)
    result.update(
        detail=True,
        host=host,
        agents=shaped[:MAX_AGENTS],
        moreAgents=max(0, len(shaped) - MAX_AGENTS),
        permissions=[p for p in permissions[:MAX_PERMISSIONS]
                     if valid_id(p["agentId"]) and valid_id(p["requestId"])],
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


def target_action(operation: str, agent: str, timeout_seconds: float, *,
                  server: str = "", request: str = "", fingerprint: str = "",
                  decision: str = "") -> Dict[str, Any]:
    """Use the authenticated owner socket to check a single exact target."""
    if (not valid_id(agent) or (server and not valid_id(server))
            or (operation != "open" and not server)
            or (request and not valid_id(request))
            or (operation == "respond" and (not request
                or not FINGERPRINT.fullmatch(fingerprint) or decision not in ("accept", "deny")))):
        return {"ok": False, "error": "invalid_target"}
    cli = find_cli()
    node = shutil.which("node")
    if not cli:
        return {"ok": False, "error": "cli_absent"}
    if not node:
        return {"ok": False, "error": "sdk_unavailable"}
    timeout = max(1.0, min(5.0, timeout_seconds))
    try:
        status = run_cli(cli, ["status"], timeout)
    except PaseoError as error:
        return {"ok": False, "error": str(error)}
    if not isinstance(status, dict) or status.get("connectedDaemon") != "reachable":
        return {"ok": False, "error": "owner_endpoint_unavailable"}
    owner_server, socket = status.get("serverId"), status.get("ownerEndpoint")
    if not valid_id(owner_server) or not isinstance(socket, str) or not socket.startswith("/"):
        return {"ok": False, "error": "owner_endpoint_unavailable"}
    server = server or owner_server
    action = {"operation": operation, "serverId": server, "agentId": agent}
    if request:
        action["requestId"] = request
    if operation == "respond":
        action.update(fingerprint=fingerprint, decision=decision)
    result = run_sdk(node, cli, {"socket": socket, "serverId": owner_server, "action": action})
    if not isinstance(result, dict):
        return {"ok": False, "error": "unconfirmed"}
    if result.get("ok") is not True:
        error = result.get("error")
        return {"ok": False, "error": error if isinstance(error, str) and error in TARGET_ERRORS
                else "unconfirmed"}
    if operation == "open":
        try:
            handoff = run_cli(cli, ["agent", "open", agent, "--server", server], timeout)
        except PaseoError:
            return {"ok": False, "error": "open_failed"}
        if (not isinstance(handoff, dict) or handoff.get("agentId") != agent
                or handoff.get("serverId") != server or handoff.get("status") != "opened"):
            return {"ok": False, "error": "open_failed"}
        return {"ok": True, "handoff": True, "guiConfirmed": False}
    if operation == "respond":
        return {"ok": False, "error": "unconfirmed"}
    token, digest = result.get("requestId"), result.get("fingerprint")
    tool, more = result.get("tool"), result.get("moreRequests")
    if (not valid_id(token) or (request and token != request) or not isinstance(digest, str)
            or not FINGERPRINT.fullmatch(digest) or type(more) is not int or more < 0):
        return {"ok": False, "error": "unconfirmed"}
    safe_tools = {"Bash", "Read", "Write", "Edit", "Glob", "Grep", "shell", "read", "write",
                  "edit", "AskUserQuestion", "ExitPlanMode"}
    review = {"ok": True, "requestId": token, "fingerprint": digest,
              "tool": tool if isinstance(tool, str) and tool in safe_tools else "Permission request",
              "detail": "", "canAccept": False, "canDeny": False,
              "reason": "review_in_paseo", "moreRequests": more}
    next_id = result.get("nextRequestId")
    if more and valid_id(next_id) and next_id != token:
        review["nextRequestId"] = next_id
    return review


def main(argv: Optional[List[str]] = None) -> int:
    parser = argparse.ArgumentParser(description="Local Paseo adapter")
    parser.add_argument("command", nargs="?", default="snapshot", choices=("snapshot", "open", "review", "respond", "usage", "probe-hosts"))
    parser.add_argument("--agent", default="")
    parser.add_argument("--server", default="")
    parser.add_argument("--request", default="")
    parser.add_argument("--fingerprint", default="")
    parser.add_argument("--decision", choices=("accept", "deny"), default="")
    parser.add_argument("--detail", action="store_true")
    parser.add_argument("--timeout", type=float, default=5.0, help="per-command timeout in seconds")
    args = parser.parse_args(argv)
    if args.command in ("open", "review", "respond"):
        result = target_action(args.command, args.agent, args.timeout, server=args.server,
                               request=args.request, fingerprint=args.fingerprint, decision=args.decision)
    elif args.command == "usage":
        result = refresh_usage(args.timeout)
    elif args.command == "probe-hosts":
        cli = find_cli()
        try:
            status = run_cli(cli, ["status"], max(1.0, min(5.0, args.timeout))) if cli else None
        except PaseoError:
            status = None
        result = remote_activity(cli, status, diagnostic=True) if cli else {"diagnostic": "cli_absent"}
    else:
        result = snapshot(args.timeout, args.detail)
    sys.stdout.write(json.dumps(result) + "\n")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
