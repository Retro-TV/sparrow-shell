#!/usr/bin/env python3
"""Read-only readiness check for Sparrow's optional AI setup wizard.

Looks for the optional tools and asks each one's own status command whether it
is signed in. It installs nothing, starts no login, runs no model and never
opens a credential file. Only presence flags and coarse states are printed:
command output (which can contain account emails or masked keys) is discarded.
"""

from __future__ import annotations

import importlib.util
import json
import os
import shutil
import subprocess
import sys
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
from typing import List, Optional, Tuple

TIMEOUT = 10.0
API_KEY_VARIABLES = {"codex": ("OPENAI_API_KEY", "CODEX_API_KEY"),
                     "claude": ("ANTHROPIC_API_KEY",),
                     "agy": ("GEMINI_API_KEY",)}


def paseo_adapter():
    spec = importlib.util.spec_from_file_location(
        "sparrow_paseo_status", Path(__file__).with_name("paseo-status.py"))
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def user_bins() -> List[str]:
    home = Path.home()
    return [str(home / ".local/bin"), str(home / ".npm-global/bin")]


def find(name: str) -> Optional[str]:
    """A graphical session often lacks the user prefix that a terminal has."""
    path = os.pathsep.join([os.environ.get("PATH", os.defpath), *user_bins()])
    return shutil.which(name, path=path)


def run(args: List[str]) -> Tuple[Optional[int], str]:
    env = dict(os.environ)
    env.pop("PASEO_HOST", None)
    env["PATH"] = os.pathsep.join([env.get("PATH", os.defpath), *user_bins()])
    try:
        proc = subprocess.run(args, capture_output=True, text=True, errors="replace",
                              timeout=TIMEOUT, check=False, env=env,
                              stdin=subprocess.DEVNULL, start_new_session=True)
    except (OSError, subprocess.TimeoutExpired):
        return None, ""
    return proc.returncode, (proc.stdout + "\n" + proc.stderr)[:65536]


def codex_login(exe: str) -> str:
    code, text = run([exe, "login", "status"])
    lowered = text.lower()
    if "not logged in" in lowered:
        return "out"
    if code == 0 and "api key" in lowered:
        return "apikey"
    return "in" if code == 0 and "chatgpt" in lowered else "unknown"


def claude_login(exe: str) -> str:
    _, text = run([exe, "auth", "status", "--json"])
    try:
        data = json.JSONDecoder().raw_decode(text[text.index("{"):])[0]
    except ValueError:
        return "unknown"
    if data.get("loggedIn") is False:
        return "out"
    if data.get("loggedIn") is not True:
        return "unknown"
    return "apikey" if "api" in str(data.get("authMethod", "")).lower() else "in"


def agy_login(exe: str) -> str:
    # Without --status support, `agy login` would start a sign-in instead.
    if "--status" not in run([exe, "login", "--help"])[1]:
        return "unknown"
    code, _ = run([exe, "login", "--status"])
    return {0: "in", 1: "out"}.get(code, "unknown")


def provider(name: str, login) -> dict:
    exe = find(name)
    return {"present": bool(exe), "login": login(exe) if exe else "",
            "apiKeyEnv": any(os.environ.get(v) for v in API_KEY_VARIABLES[name])}


def desktop_app_present() -> bool:
    data_home = os.environ.get("XDG_DATA_HOME") or str(Path.home() / ".local/share")
    data_dirs = os.environ.get("XDG_DATA_DIRS") or "/usr/local/share:/usr/share"
    for base in [data_home, *data_dirs.split(os.pathsep)]:
        try:
            if any("paseo" in entry.name.lower() and entry.suffix == ".desktop"
                   for entry in (Path(base) / "applications").iterdir()):
                return True
        except OSError:
            continue
    return False


def direct_command(cli: str) -> str:
    """How to run exactly this CLI, without exposing the home directory."""
    home = str(Path.home()) + os.sep
    return "~/" + cli[len(home):] if cli.startswith(home) else cli


def paseo() -> dict:
    cli = paseo_adapter().find_cli()
    state = {"cli": bool(cli), "desktop": desktop_app_present(), "daemon": "unknown",
             # An unrelated `paseo` (such as the desktop app) that npm must not replace.
             "shim": not cli and bool(find("paseo"))}
    if cli:
        state["command"] = direct_command(cli)
        code, text = run([cli, "status", "--json"])
        try:
            data = json.JSONDecoder().raw_decode(text[text.index("{"):])[0]
            state["daemon"] = "running" if code == 0 and data.get("localDaemon") == "running" \
                and data.get("connectedDaemon") == "reachable" else "offline"
        except ValueError:
            state["daemon"] = "offline"
    return state


def tailscale() -> dict:
    exe = find("tailscale")
    if not exe:
        return {"present": False, "state": ""}
    _, text = run([exe, "status", "--json"])
    try:
        backend = json.JSONDecoder().raw_decode(text[text.index("{"):])[0].get("BackendState")
    except ValueError:
        return {"present": True, "state": "stopped"}
    return {"present": True, "state": {"Running": "connected", "NeedsLogin": "signed_out",
                                       "Stopped": "stopped"}.get(backend, "unknown")}


def detect() -> dict:
    with ThreadPoolExecutor(max_workers=5) as pool:
        jobs = {"codex": pool.submit(provider, "codex", codex_login),
                "claude": pool.submit(provider, "claude", claude_login),
                "agy": pool.submit(provider, "agy", agy_login),
                "paseo": pool.submit(paseo), "tailscale": pool.submit(tailscale)}
        results = {key: job.result() for key, job in jobs.items()}
    return {"npm": bool(find("npm")), **results}


if __name__ == "__main__":
    sys.stdout.write(json.dumps(detect()) + "\n")
