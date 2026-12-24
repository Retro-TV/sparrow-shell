#!/usr/bin/env python3
"""Metadata-only activity of agent jobs that Paseo does not manage.

Only session identity, state, time and allowlisted model IDs are stored. Names, paths,
titles, prompts, tool input and model output are discarded in memory.

`hook --provider codex|antigravity` is the lifecycle-hook entry point (one
JSON object on stdin). Nothing in Sparrow installs such hooks yet.
"""

from __future__ import annotations

import argparse
import fcntl
import hashlib
import ipaddress
import json
import os
import re
import selectors
import shutil
import stat
import subprocess
import sys
import time
from pathlib import Path
from typing import Any, Dict, Iterable, List, Optional, Tuple

PROVIDERS = ("claude", "codex", "antigravity")
ID_PATTERN = re.compile(r"[A-Za-z0-9][A-Za-z0-9._:-]{0,199}")
DEVICE_LABELS = {"desktop": "Desktop", "laptop": "Laptop", "sparrow": "Laptop"}
STATES = ("active", "waiting", "idle", "stale", "unknown")
# A hook source cannot prove liveness without an owner process, so it expires.
ACTIVE_TTL = 600
WAITING_TTL = 3600
PRUNE_AGE = 86400
CLOCK_SKEW = 60
MAX_INPUT = 1024 * 1024
MAX_OUTPUT = 512 * 1024
MAX_RECORDS = 200
MAX_JOBS = 50

CLAUDE_STATES = {"busy": "active", "idle": "idle", "waiting": "waiting"}
# None means the event is known and deliberately does not change the session.
HOOK_EVENTS: Dict[str, Dict[str, Optional[str]]] = {
    "codex": {
        "SessionStart": "idle", "UserPromptSubmit": "active", "PreToolUse": "active",
        "PostToolUse": "active", "PreCompact": "active", "PermissionRequest": "waiting",
        "Stop": "idle", "Interrupt": "idle", "SessionEnd": "ended",
        "SubagentStart": None, "SubagentStop": None,
    },
    "antigravity": {
        "SessionStart": "idle", "PreInvocation": "active", "PostInvocation": "active",
        "PostToolUse": "active", "Stop": "idle",
    },
}
# Root events that begin a new turn; they replace the stored model.
TURN_STARTS = {"codex": ("UserPromptSubmit",),
               "antigravity": ("SessionStart", "PreInvocation")}


def valid_id(value: Any) -> bool:
    return isinstance(value, str) and ID_PATTERN.fullmatch(value) is not None


def device_label(value: Any, fallback: str = "Remote") -> str:
    """Only fixed display names leave this module, never a hostname."""
    key = value.strip().lower() if isinstance(value, str) else ""
    return DEVICE_LABELS.get(key, fallback)


# Exact model IDs from the hook payload, mapped to curated display names. Anything
# else (unknown, malformed, other provider's ID, arbitrary suffix) is no model.
MODEL_FIELDS = {"codex": "model", "antigravity": "modelName"}
EFFORTS_ALL = ("low", "medium", "high", "xhigh")
EFFORTS_NO_XHIGH = ("low", "medium", "high")


def _variants(base: str, label: str, efforts: Tuple[str, ...]) -> Dict[str, str]:
    return {base: label, **{f"{base}-{e}": f"{label} ({e})" for e in efforts}}


MODEL_LABELS: Dict[str, Dict[str, str]] = {
    "codex": {
        "gpt-6.3-astra": "GPT-6.3 Astra", "gpt-6.2-astra": "GPT-6.2 Astra",
        "gpt-6.2-sol": "GPT-6.2 Sol", "gpt-6.1-terra": "GPT-6.1 Terra",
        "gpt-6.1-sol": "GPT-6.1 Sol", "gpt-6-astra": "GPT-6 Astra", "gpt-6-sol": "GPT-6 Sol",
        "gpt-6-luna": "GPT-6 Luna", "gpt-5.6-luna": "GPT-5.6 Luna",
    },
    "antigravity": {
        **_variants("gemini-4-neon", "Gemini 4 Neon", EFFORTS_ALL),
        **_variants("gemini-4-carbon", "Gemini 4 Carbon", EFFORTS_NO_XHIGH),
        **_variants("gemini-helium", "Gemini Helium", EFFORTS_ALL),
        **_variants("gemini-4-hydrogen", "Gemini 4 Hydrogen", EFFORTS_ALL),
        "gemini-pro-orchestrator-neon": "Gemini Pro Orchestrator Neon",
        "gemini-pro-orchestrator": "Gemini Pro Orchestrator",
        **_variants("claude-opus-5-5", "Claude Opus 5.5", EFFORTS_NO_XHIGH),
        **_variants("claude-sonnet-5-5", "Claude Sonnet 5.5", EFFORTS_NO_XHIGH),
        # Documented official example, exact ID only.
        "gemini-3.6-flash-medium": "Gemini 3.6 Flash (medium)",
    },
}


def model_of(provider: Any, value: Any) -> Optional[Tuple[str, str]]:
    """(canonical ID, curated label) for an allowlisted model of this provider, else None."""
    if not isinstance(provider, str) or not isinstance(value, str):
        return None
    label = MODEL_LABELS.get(provider, {}).get(value)
    return (value, label) if label else None


def model_fields(provider: Any, value: Any) -> Dict[str, str]:
    """Public row fields for a model; empty when the model is absent or unknown."""
    model = model_of(provider, value)
    return {"modelId": model[0], "modelLabel": model[1]} if model else {}


# ---------------------------------------------------------------- pure reducer

def hook_event(provider: str, payload: Any, now: float) -> Optional[Dict[str, Any]]:
    """Allowlist one hook payload down to identity, state, time and catalog model."""
    table = HOOK_EVENTS.get(provider)
    if table is None or not isinstance(payload, dict):
        return None
    name = payload.get("hook_event_name", payload.get("hookEventName"))
    if not isinstance(name, str) or name not in table:
        return None
    state = table[name]
    child = False
    if provider == "codex":
        # Automatic compaction can restart the session hook inside a live turn.
        if name == "SessionStart" and payload.get("source") == "compact":
            return None
        session = payload.get("session_id")
    else:
        session = payload.get("conversationId")
        if not valid_id(session):
            return None
        root = payload.get("rootConversationId")
        # Antigravity's Stop.fullyIdle is required. A false value explicitly
        # means background work is still active; classify before grouping a
        # child into its root conversation. A child may refresh its parent's
        # busy state, but may never clear it on SessionStart or Stop(true).
        if name == "Stop":
            idle = payload.get("fullyIdle")
            if type(idle) is not bool:
                return None
            state = "idle" if idle else "active"
        if valid_id(root) and root != session:
            if state == "idle":
                return None
            session, child = root, True
    if state is None or not valid_id(session):
        return None
    event: Dict[str, Any] = {"provider": provider, "sessionId": session, "state": state,
                             "observedAt": now}
    # Only the root conversation sets the model. A child never overwrites it, and
    # a root turn start replaces it even when the new payload names no known model.
    # Codex's other hook payloads may refer to a subagent while carrying the
    # parent's session_id. Only UserPromptSubmit identifies the root model;
    # all other Codex events leave it untouched, except SessionStart clears an
    # old inactive session model (the next prompt establishes the root choice).
    if provider == "codex":
        if name == "UserPromptSubmit" and payload.get("agent_id") is None:
            model = model_of(provider, payload.get(MODEL_FIELDS[provider]))
            event["modelId"] = model[0] if model else None
        elif name == "SessionStart" and payload.get("agent_id") is None:
            event["modelId"] = None
    elif not child and (root is None or valid_id(root)):
        # Root-only AGY metadata: older payloads may omit rootConversationId,
        # in which case legacy identity still uses its own conversationId.
        model = model_of(provider, payload.get(MODEL_FIELDS[provider]))
        if model:
            event["modelId"] = model[0]
        elif name in TURN_STARTS[provider]:
            event["modelId"] = None
    return event


def reduce_event(record: Optional[Dict[str, Any]], event: Dict[str, Any]) -> Dict[str, Any]:
    """Latest observation wins; a late, older event changes nothing."""
    if record and event["observedAt"] < record.get("observedAt", 0):
        return record
    return {**(record or {}), **event}


def current_state(record: Dict[str, Any], now: float, alive: Optional[bool] = None) -> str:
    """State as of `now`. `alive` is None when no owner process is known."""
    state, seen = record.get("state"), record.get("observedAt")
    if state == "ended":
        return "idle"
    if state not in STATES or type(seen) not in (int, float):
        return "unknown"
    if state not in ("active", "waiting"):
        return state
    if alive is False or seen > now + CLOCK_SKEW:
        return "stale"
    if alive is None and now - seen > (ACTIVE_TTL if state == "active" else WAITING_TTL):
        return "stale"
    return state


def merge(native: Iterable[Dict[str, Any]], managed: Optional[List[Dict[str, Any]]],
          host: str, complete: bool) -> Dict[str, Any]:
    """Split native records of `host` into countable, matched and withheld.

    `managed` holds Paseo sessions: {host, provider, ids}. `complete` says that
    the list is exhaustive for this host. A native job is countable only when
    it provably is not one of them.
    """
    unique: Dict[Tuple[str, str], Dict[str, Any]] = {}
    for record in native:
        provider, session = record.get("provider"), record.get("sessionId")
        if provider not in PROVIDERS or not valid_id(session):
            continue
        key = (provider, session)
        earlier = unique.get(key)
        if earlier is None or record.get("observedAt", 0) >= earlier.get("observedAt", 0):
            unique[key] = record

    ids, wild, ambiguous = set(), set(), set()
    if managed is None or not complete:
        ambiguous.update(PROVIDERS)
    for entry in managed or []:
        if entry.get("host") != host:
            continue
        provider = entry.get("provider")
        known = [i for i in entry.get("ids") or [] if valid_id(i)]
        if provider in PROVIDERS:
            ids.update((provider, i) for i in known)
        else:
            # A custom Paseo provider may wrap any native CLI.
            wild.update(known)
        if not known:
            ambiguous.update((provider,) if provider in PROVIDERS else PROVIDERS)

    counted, withheld, matched = [], [], 0
    for key, record in sorted(unique.items()):
        if key in ids or key[1] in wild:
            matched += 1
        elif record.get("state") in ("active", "waiting"):
            (withheld if key[0] in ambiguous else counted).append(record)
    return {"counted": counted, "withheld": withheld, "matched": matched,
            "ambiguous": sorted(ambiguous), "records": list(unique.values())}


def summarize(*, host: str, label: str, paseo: Dict[str, Any], native: List[Dict[str, Any]],
              sources: Dict[str, str], sessions: Optional[Dict[str, Any]]) -> Dict[str, Any]:
    """Build the public `activity` block. No identity or free text leaves here.

    `paseo` holds {running, waiting, localRunning, localWaiting, partial}, or
    {ok: False} when Paseo exists but could not be read, or {absent: True}.
    `sessions` is the SDK listing {sessions, hosts, complete} or None.
    """
    absent = paseo.get("absent") is True
    ok = absent or paseo.get("ok") is not False
    managed = [] if absent else (sessions or {}).get("sessions") if sessions else None
    complete = absent or bool(sessions and host in sessions.get("complete", []))
    merged = merge(native, managed, host, complete)
    counted = {state: sum(r["state"] == state for r in merged["counted"])
               for state in ("active", "waiting")}
    historical = {r["provider"] for r in merged["records"] if r.get("historicalStale")}
    stale = {r["provider"] for r in merged["records"]
             if r.get("state") in ("stale", "unknown") and not r.get("historicalStale")}

    coverage = []
    for provider in PROVIDERS:
        status = sources.get(provider, "unsupported")
        reason = {"ok": "surfaces_unverified", "no_observations": "no_hook_data",
                  "absent": "not_installed"}.get(status, "source_unavailable")
        state = "partial" if status == "ok" else "unknown"
        if status == "ok" and provider in stale:
            reason = "stale_observation"
        elif status == "ok" and provider in merged["ambiguous"]:
            reason = "paseo_identity_unverified"
        elif status == "ok" and provider in historical:
            reason = "historical_stale_observation"
        coverage.append({"device": label, "provider": provider, "native": state, "reason": reason})

    def number(key: str) -> int:
        value = paseo.get(key)
        return value if type(value) is int and value >= 0 else 0

    devices = [{
        "label": label, "online": True,
        "running": number("localRunning") + counted["active"] if ok else None,
        "waiting": number("localWaiting") + counted["waiting"] if ok else None,
        # Native coverage never includes every surface.
        "partial": True,
    }]
    for remote in (sessions or {}).get("hosts", []):
        server = remote.get("host")
        if server == host:
            continue
        name = device_label(remote.get("label"))
        readable = remote.get("online") is True and server in sessions.get("complete", [])
        rows = [s for s in sessions["sessions"] if s.get("host") == server]
        devices.append({
            "label": name, "online": remote.get("online") is True,
            "running": sum(s.get("state") == "running" for s in rows) if readable else None,
            "waiting": sum(s.get("state") == "waiting" for s in rows) if readable else None,
            "partial": True,
        })
        coverage.extend({"device": name, "provider": p, "native": "unknown",
                         "reason": "no_remote_feed"} for p in PROVIDERS)

    # Display rows carry no identity, so none of them can be opened.
    jobs = sorted(({"deviceLabel": label, "provider": r["provider"],
                    "state": "waiting" if r["state"] == "waiting" else "running",
                    **model_fields(r["provider"], r.get("modelId"))}
                   for r in (merged["counted"] if ok else [])),
                  key=lambda j: (j["state"] != "waiting", j["provider"]))

    return {
        "version": 1,
        "running": number("running") + counted["active"] if ok else None,
        "waiting": number("waiting") + counted["waiting"] if ok else None,
        "nativeRunning": counted["active"] if ok else None,
        "nativeWaiting": counted["waiting"] if ok else None,
        "nativeWithheld": len(merged["withheld"]),
        # Totals are a lower bound while any surface is unobserved.
        "partial": True,
        "paseoPartial": not ok or bool(paseo.get("partial")),
        "nativeJobs": jobs[:MAX_JOBS],
        "nativeJobsOmitted": max(0, len(jobs) - MAX_JOBS),
        "devices": devices,
        "coverage": coverage,
    }


# ----------------------------------------------------------------- remote peer

# The only command ever sent to a peer. `native-local` never contacts a peer.
PEER_COMMAND = 'exec python3 "$HOME/.config/quickshell/sparrow/scripts/paseo-status.py" native-local'
PEER_TIMEOUT = 4.5
MAX_PEER_OUTPUT = 64 * 1024
TAILSCALE = ipaddress.ip_network("100.64.0.0/10")
PEER_REASONS = ("surfaces_unverified", "no_hook_data", "not_installed", "source_unavailable",
                "stale_observation", "historical_stale_observation", "paseo_identity_unverified")


def config_path() -> Path:
    return Path.home() / ".config/sparrow/activity.json"


def peer_config(path: Optional[Path] = None) -> Optional[Dict[str, str]]:
    """Optional private {"peer": {"address", "label", "user"?}}; strict or nothing."""
    path = path or config_path()
    try:
        info = path.lstat()
        if (not stat.S_ISREG(info.st_mode) or info.st_uid != os.getuid()
                or info.st_mode & 0o077 or info.st_size > 4096):
            return None
        data = json.loads(path.read_text())
        peer, own = data["peer"], data["deviceLabel"]
        if not isinstance(peer, dict) or set(peer) - {"address", "label", "user"}:
            return None
        address, label, user = peer["address"], peer["label"], peer.get("user")
        if (label not in ("Desktop", "Laptop") or own not in ("Desktop", "Laptop") or label == own
                or not isinstance(address, str) or ipaddress.IPv4Address(address) not in TAILSCALE):
            return None
        if user is not None and not (isinstance(user, str)
                                     and re.fullmatch(r"[a-z_][a-z0-9_-]{0,31}", user)):
            return None
    except (OSError, ValueError, KeyError, TypeError):
        return None
    return {"address": address, "label": label, **({"user": user} if user else {})}


def peer_argv(peer: Dict[str, str]) -> List[str]:
    options = ("BatchMode=yes", "StrictHostKeyChecking=yes", "UpdateHostKeys=no", "ConnectTimeout=2",
               "ConnectionAttempts=1", "ClearAllForwardings=yes", "ForwardAgent=no", "ForwardX11=no",
               "PermitLocalCommand=no", "RemoteCommand=none")
    argv = ["ssh", "-T"]
    for option in options:
        argv += ["-o", option]
    if "user" in peer:
        argv += ["-l", peer["user"]]
    return argv + ["--", peer["address"], PEER_COMMAND]


def bounded_output(argv: List[str], timeout: float, limit: int) -> Optional[bytes]:
    try:
        proc = subprocess.Popen(argv, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                                stderr=subprocess.DEVNULL)
    except OSError:
        return None
    data, deadline = bytearray(), time.monotonic() + timeout
    try:
        with selectors.DefaultSelector() as selector:
            selector.register(proc.stdout, selectors.EVENT_READ)
            while len(data) <= limit:
                left = deadline - time.monotonic()
                if left <= 0 or not selector.select(left):
                    return None
                chunk = os.read(proc.stdout.fileno(), 4096)
                if not chunk:
                    code = proc.wait(timeout=max(0.01, deadline - time.monotonic()))
                    return bytes(data) if code == 0 else None
                data.extend(chunk)
        return None
    except (OSError, subprocess.TimeoutExpired):
        return None
    finally:
        if proc.poll() is None:
            proc.kill()
        proc.wait()
        proc.stdout.close()


def parse_peer(data: Any, label: str) -> Optional[Dict[str, Any]]:
    """Rebuild a peer reply from allowlisted values; anything inconsistent is unknown."""
    def count(value: Any) -> bool:
        return type(value) is int and 0 <= value <= 500

    keys = ("nativeRunning", "nativeWaiting", "nativeWithheld", "nativeJobsOmitted")
    # The label check also rejects an address that points back at this device.
    if (not isinstance(data, dict) or data.get("version") != 1 or data.get("ok") is not True
            or data.get("deviceLabel") != label or not all(count(data.get(k)) for k in keys)):
        return None
    jobs, coverage = data.get("nativeJobs"), data.get("coverage")
    if not isinstance(jobs, list) or len(jobs) > MAX_JOBS or not isinstance(coverage, list):
        return None
    rows = []
    for job in jobs:
        if (not isinstance(job, dict) or job.get("provider") not in PROVIDERS
                or job.get("state") not in ("running", "waiting")):
            return None
        row = {"deviceLabel": label, "provider": job["provider"], "state": job["state"]}
        # A model is kept only as an exact catalog ID with its own curated label;
        # anything else is dropped and the row falls back to the source name.
        fields = model_fields(job["provider"], job.get("modelId"))
        if fields and job.get("modelLabel") == fields["modelLabel"]:
            row.update(fields)
        rows.append(row)
    running, waiting = data["nativeRunning"], data["nativeWaiting"]
    if (len(rows) + data["nativeJobsOmitted"] != running + waiting
            or sum(r["state"] == "running" for r in rows) > running
            or sum(r["state"] == "waiting" for r in rows) > waiting):
        return None
    # Do not accept conflicting duplicate or malformed coverage identities.
    # The untrusted remote JSON may contain e.g. a list as "provider"; a dict
    # comprehension over that value raises TypeError instead of returning unknown.
    reasons = {}
    for c in coverage:
        if not isinstance(c, dict):
            return None
        provider = c.get("provider")
        if provider not in PROVIDERS or provider in reasons:
            return None
        reasons[provider] = (c.get("native"), c.get("reason"))
    clean = []
    for provider in PROVIDERS:
        state, reason = reasons.get(provider, (None, None))
        if state not in ("partial", "unknown") or reason not in PEER_REASONS:
            return None
        clean.append({"device": label, "provider": provider, "native": state, "reason": reason})
    return {**{k: data[k] for k in keys}, "nativeJobs": rows, "coverage": clean}


def fetch_peer(peer: Dict[str, str]) -> Optional[Dict[str, Any]]:
    raw = bounded_output(peer_argv(peer), PEER_TIMEOUT, MAX_PEER_OUTPUT)
    try:
        return parse_peer(json.loads(raw), peer["label"]) if raw else None
    except (ValueError, RecursionError):
        # Bounded bytes alone do not bound JSON nesting depth. A malformed
        # peer must never discard the local device's otherwise valid data.
        return None


def merge_peer(activity: Dict[str, Any], label: str, peer: Optional[Dict[str, Any]]) -> Dict[str, Any]:
    """Add one peer's native-only jobs to a newly built snapshot exactly once.

    This is not an incremental update; native_block calls it once per fresh
    summary. Repeated snapshots reconstruct all device totals from scratch.
    """
    rows = [d for d in activity["devices"][1:] if d["label"] == label]
    if not rows:
        rows = [{"label": label, "online": peer is not None, "running": None, "waiting": None,
                 "partial": True}]
        activity["devices"].append(rows[0])
        listed = False
    else:
        listed = True
    # Two Paseo hosts under one name cannot be attributed; leave their rows.
    row = rows[0] if len(rows) == 1 else None
    if row and peer:
        row["online"] = True
    # Zero is only a fact when the peer observed Claude and withheld nothing.
    verified = bool(peer) and peer["nativeWithheld"] == 0 \
        and peer["coverage"][0]["native"] == "partial"
    for state in ("running", "waiting"):
        native = peer["native" + state.title()] if peer else 0
        if activity[state] is not None:
            activity[state] += native
            activity["native" + state.title()] += native
        if row is None:
            continue
        managed = row[state] if listed else 0
        total = None if managed is None else managed + native
        unread = listed and managed is None
        row[state] = native or None if unread else total if verified and listed else total or None

    coverage = [c for c in activity["coverage"] if c["device"] != label]
    coverage += peer["coverage"] if peer else [
        {"device": label, "provider": p, "native": "unknown", "reason": "source_unavailable"}
        for p in PROVIDERS]
    activity["coverage"] = coverage
    if not peer:
        activity["nativePeerUnavailable"] = True
    if peer:
        activity["nativeWithheld"] += peer["nativeWithheld"]
        omitted = activity["nativeJobsOmitted"] + peer["nativeJobsOmitted"]
        if activity["running"] is not None:
            jobs = sorted(activity["nativeJobs"] + peer["nativeJobs"],
                          key=lambda j: (j["state"] != "waiting", j["deviceLabel"], j["provider"]))
            activity["nativeJobs"] = jobs[:MAX_JOBS]
            activity["nativeJobsOmitted"] = omitted + max(0, len(jobs) - MAX_JOBS)
    return activity


# ------------------------------------------------------------------ collectors

def proc_start(pid: int) -> Optional[str]:
    """Kernel start time, which tells a reused PID from the original process."""
    try:
        data = Path(f"/proc/{int(pid)}/stat").read_text()
        return data.rsplit(")", 1)[1].split()[19]
    except (OSError, ValueError, IndexError):
        return None


def owner_alive(record: Dict[str, Any]) -> Optional[bool]:
    pid = record.get("ownerPid")
    if type(pid) is not int or pid <= 0:
        return None
    start = proc_start(pid)
    if start is None:
        return False
    return record.get("ownerStart") in (None, start)


def claude_records(payload: Any, now: float) -> Tuple[List[Dict[str, Any]], str]:
    """Project `claude agents --json`; unrecognized shapes are never idle."""
    if not isinstance(payload, list) or len(payload) > MAX_RECORDS:
        return [], "error"
    records, status = [], "ok"
    for item in payload:
        session = item.get("sessionId") if isinstance(item, dict) else None
        if not valid_id(session):
            status = "error"
            continue
        raw = item.get("status")
        record = {"provider": "claude", "sessionId": session, "observedAt": now,
                  "state": CLAUDE_STATES.get(raw, "unknown") if isinstance(raw, str) else "unknown"}
        if type(item.get("pid")) is int:
            record["ownerPid"] = item["pid"]
        record["state"] = current_state(record, now, owner_alive(record))
        records.append(record)
    return records, status


def find_claude() -> Optional[str]:
    candidate = Path.home() / ".local/bin/claude"
    return str(candidate) if candidate.is_file() else shutil.which("claude")


def read_claude(now: float, timeout: float = 2.5) -> Tuple[List[Dict[str, Any]], str]:
    cli = find_claude()
    if not cli:
        return [], "absent"
    try:
        proc = subprocess.run([cli, "agents", "--json"], stdin=subprocess.DEVNULL,
                              stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
                              timeout=timeout, check=False)
        if proc.returncode != 0 or len(proc.stdout) > MAX_OUTPUT:
            return [], "error"
        return claude_records(json.loads(proc.stdout), now)
    except (OSError, ValueError, subprocess.TimeoutExpired):
        return [], "error"


def state_dir() -> Optional[Path]:
    runtime = os.environ.get("XDG_RUNTIME_DIR") or f"/run/user/{os.getuid()}"
    return Path(runtime) / "sparrow-activity" if os.path.isdir(runtime) else None


def private_dir(path: Path) -> bool:
    try:
        info = path.lstat()
    except OSError:
        return False
    return path.is_dir() and not path.is_symlink() and info.st_uid == os.getuid() \
        and not info.st_mode & 0o077


def load_record(path: Path) -> Optional[Dict[str, Any]]:
    try:
        info = path.lstat()
        if (not stat.S_ISREG(info.st_mode) or info.st_uid != os.getuid()
                or info.st_mode & 0o077 or info.st_size > 4096):
            return None
        data = json.loads(path.read_text())
    except (OSError, ValueError):
        return None
    if not isinstance(data, dict):
        return None
    provider, session = data.get("provider"), data.get("sessionId")
    seen, state = data.get("observedAt"), data.get("state")
    if (not isinstance(provider, str) or provider not in HOOK_EVENTS or not valid_id(session)
            or type(seen) not in (int, float) or not isinstance(state, str)
            or state not in (*STATES, "ended")):
        return None
    # Rebuild the private record too: malformed or legacy extra fields must
    # never be inherited into the next hook write or forwarded to collectors.
    record = {"provider": provider, "sessionId": session, "observedAt": seen, "state": state}
    model = model_of(provider, data.get("modelId"))
    if model:
        record["modelId"] = model[0]
    return record


def store_event(directory: Path, event: Dict[str, Any]) -> bool:
    """One private file per session, replaced atomically under a lock."""
    directory.mkdir(mode=0o700, exist_ok=True)
    if not private_dir(directory):
        return False
    name = hashlib.sha256(f"{event['provider']}\0{event['sessionId']}".encode()).hexdigest()
    target = directory / f"{name}.json"
    lock = os.open(directory / ".lock", os.O_WRONLY | os.O_CREAT | os.O_NOFOLLOW, 0o600)
    try:
        fcntl.flock(lock, fcntl.LOCK_EX)
        record = reduce_event(load_record(target), event)
        temporary = directory / f".{name}.tmp"
        handle = os.open(temporary, os.O_WRONLY | os.O_CREAT | os.O_TRUNC | os.O_NOFOLLOW, 0o600)
        with os.fdopen(handle, "w") as stream:
            json.dump(record, stream)
        os.replace(temporary, target)
    finally:
        os.close(lock)
    return True


def read_hooks(directory: Optional[Path], now: float) -> Tuple[List[Dict[str, Any]], Dict[str, str]]:
    status = {p: "no_observations" for p in HOOK_EVENTS}
    records: List[Dict[str, Any]] = []
    if directory is None or not directory.exists():
        return records, status
    if not private_dir(directory):
        return records, {p: "error" for p in HOOK_EVENTS}
    for path in sorted(directory.glob("*.json")):
        record = load_record(path)
        if record is None:
            continue
        if now - record["observedAt"] > PRUNE_AGE:
            path.unlink(missing_ok=True)
            continue
        status[record["provider"]] = "ok"
        alive = owner_alive(record)
        record["state"] = current_state(record, now, alive)
        if record["state"] == "stale" and alive is None and now - record["observedAt"] > WAITING_TTL:
            # This is an old observation with no terminal event, not an idle session.
            record["state"] = "unknown"
            record["historicalStale"] = True
        records.append(record)
    return records[:MAX_RECORDS], status


def read_native(now: Optional[float] = None) -> Tuple[List[Dict[str, Any]], Dict[str, str]]:
    now = time.time() if now is None else now
    records, sources = read_hooks(state_dir(), now)
    claude, sources["claude"] = read_claude(now)
    return records + claude, sources


def local_label() -> str:
    """Optional {"deviceLabel": "Desktop" | "Laptop"}; hostnames are not used."""
    try:
        return device_label(json.loads(config_path().read_text()).get("deviceLabel"), "This device")
    except (OSError, ValueError, AttributeError):
        return "This device"


def main(argv: Optional[List[str]] = None) -> int:
    parser = argparse.ArgumentParser(description="Sparrow native agent activity")
    parser.add_argument("command", choices=("hook",))
    parser.add_argument("--provider", choices=tuple(HOOK_EVENTS), required=True)
    args = parser.parse_args(argv)
    # A hook must never block, fail or decide anything for the agent.
    try:
        raw = sys.stdin.buffer.read(MAX_INPUT + 1)
        if len(raw) <= MAX_INPUT:
            event = hook_event(args.provider, json.loads(raw), time.time())
            directory = state_dir()
            if event and directory:
                store_event(directory, event)
    except Exception:  # noqa: BLE001 - payload text must not reach any log
        pass
    if args.provider == "antigravity":
        sys.stdout.write("{}\n")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
