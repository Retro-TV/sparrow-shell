#!/usr/bin/env python3
"""Read-only, counts-only local Paseo status adapter for Sparrow Shell.

Strict privacy contract:
- Runs only `paseo --no-color ls --global --json` with a hard timeout.
- Never calls send/stop/delete/run/attach/logs/clone.
- Emits ONLY integer counts (`running`, `waiting`, `idle`) and coarse error
  codes. Drops all agent names, paths, IDs, prompts, workspaces, and raw stderr.
"""

from __future__ import annotations

import argparse
import json
import shutil
import subprocess
import sys
from typing import Any, Dict, List, Optional, Tuple

RUNNING_STATES = {
    "running",
    "working",
    "active",
    "streaming",
    "busy",
    "executing",
    "in_progress",
}

WAITING_STATES = {
    "waiting",
    "needs_input",
    "needs-input",
    "needsinput",
    "awaiting_approval",
    "awaiting-approval",
    "permission",
    "pending_permission",
    "blocked",
    "input_required",
}


def classify_status(raw_status: Any) -> str:
    """Map a Paseo agent status value into running | waiting | idle."""
    token = str(raw_status or "").strip().lower()
    if token in WAITING_STATES:
        return "waiting"
    if token in RUNNING_STATES:
        return "running"
    return "idle"


def extract_json_payload(stdout_text: str) -> Optional[Any]:
    """Extract JSON array/object from stdout that may contain leading log lines."""
    if not stdout_text:
        return None
    decoder = json.JSONDecoder()
    # Try line starts that begin with '[' or '{' first (handles leading log noise).
    for idx, ch in enumerate(stdout_text):
        if ch not in "[{":
            continue
        if idx > 0 and stdout_text[idx - 1] != "\n":
            continue
        try:
            obj, _ = decoder.raw_decode(stdout_text[idx:])
            return obj
        except json.JSONDecodeError:
            continue
    return None


def summarize_agents(payload: Any) -> Tuple[int, int, int]:
    """Return (running, waiting, idle) counts, discarding all identifying fields."""
    if isinstance(payload, list):
        items = payload
    elif isinstance(payload, dict) and isinstance(payload.get("agents"), list):
        items = payload["agents"]
    else:
        raise ValueError("unexpected_json_shape")

    running = 0
    waiting = 0
    idle = 0
    for item in items:
        if not isinstance(item, dict):
            continue
        # Only inspect status-like keys; never copy or return names/paths/IDs.
        bucket = classify_status(item.get("status") or item.get("state"))
        if bucket == "running":
            running += 1
        elif bucket == "waiting":
            waiting += 1
        else:
            idle += 1
    return running, waiting, idle


def run_paseo_status(timeout_seconds: float = 5.0) -> Dict[str, Any]:
    """Query local Paseo CLI safely and return counts-only JSON data."""
    clamped = max(1.0, min(15.0, float(timeout_seconds)))
    exe = shutil.which("paseo")
    if not exe:
        return {
            "available": False,
            "ok": False,
            "running": 0,
            "waiting": 0,
            "idle": 0,
            "error": "cli_absent",
        }
    try:
        proc = subprocess.run(
            [exe, "--no-color", "ls", "--global", "--json"],
            capture_output=True,
            text=True,
            timeout=clamped,
            check=False,
        )
    except subprocess.TimeoutExpired:
        return {
            "available": True,
            "ok": False,
            "running": 0,
            "waiting": 0,
            "idle": 0,
            "error": "timeout",
        }
    except OSError:
        return {
            "available": False,
            "ok": False,
            "running": 0,
            "waiting": 0,
            "idle": 0,
            "error": "cli_absent",
        }

    if proc.returncode != 0:
        return {
            "available": True,
            "ok": False,
            "running": 0,
            "waiting": 0,
            "idle": 0,
            "error": "cli_failed",
        }

    payload = extract_json_payload(proc.stdout)
    if payload is None:
        return {
            "available": True,
            "ok": False,
            "running": 0,
            "waiting": 0,
            "idle": 0,
            "error": "invalid_output",
        }

    try:
        running, waiting, idle = summarize_agents(payload)
    except ValueError:
        return {
            "available": True,
            "ok": False,
            "running": 0,
            "waiting": 0,
            "idle": 0,
            "error": "invalid_output",
        }

    return {
        "available": True,
        "ok": True,
        "running": running,
        "waiting": waiting,
        "idle": idle,
        "error": "",
    }


def main(argv: Optional[List[str]] = None) -> int:
    parser = argparse.ArgumentParser(description="Counts-only local Paseo status adapter")
    parser.add_argument("--timeout", type=float, default=5.0, help="CLI timeout in seconds (1..15)")
    args = parser.parse_args(argv)
    result = run_paseo_status(timeout_seconds=args.timeout)
    sys.stdout.write(json.dumps(result) + "\n")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
