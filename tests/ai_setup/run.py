#!/usr/bin/env python3
"""AI setup on an isolated profile: the real shell.qml offscreen, then renders.

Usage: run.py [directory-for-screenshots]
Set SPARROW_PREVIEW_PALETTE=palette.json to render with a particular palette.
Everything runs under a temporary HOME/XDG with a private D-Bus and fake tools.
It never touches the desktop, real accounts or the installed Sparrow.
"""
import json
import os
import shlex
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path
from unittest import mock

REPO = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(REPO / "tests/pill"))
from run_smoke import load_real_shell  # noqa: E402

FAILURES = []


def check(condition, message):
    print(("ok " if condition else "NOT OK ") + message)
    if not condition:
        FAILURES.append(message)


def profile(root: Path):
    env = {"PATH": f"{root / 'bin'}:/usr/bin", "LANG": "C.UTF-8", "QT_QPA_PLATFORM": "offscreen",
           "GSETTINGS_BACKEND": "memory", "DBUS_SYSTEM_BUS_ADDRESS": f"unix:path={root / 'none'}"}
    for key in ("HOME", "XDG_CONFIG_HOME", "XDG_DATA_HOME", "XDG_STATE_HOME", "XDG_CACHE_HOME",
                "XDG_RUNTIME_DIR"):
        (root / key.lower()).mkdir(mode=0o700, parents=True)
        env[key] = str(root / key.lower())
    env["XDG_DATA_DIRS"] = str(root / "xdg_data_home")
    screens = root / "screens.json"
    screens.write_text(json.dumps({"screens": [
        {"name": "TEST-1", "x": 0, "y": 0, "width": 1920, "height": 1080}]}))
    env["QT_QPA_PLATFORM"] = f"offscreen:configfile={screens}"
    (root / "bin").mkdir()
    # Every tool an accidental install, login or launch could reach is a logger.
    for name in ("sudo", "pacman", "npm", "codex", "claude", "agy", "paseo", "tailscale", "curl",
                 "xdg-open", "gtk-launch", "systemctl", "niri", "ddcutil", "brightnessctl",
                 "gsr-ui-cli", "nmcli", "wpctl", "gsettings", "nvidia-smi"):
        stub = root / "bin" / name
        body = 'case "$*" in *event-stream*) exec sleep 120 ;; esac\n' if name == "niri" else ""
        stub.write_text(f'#!/bin/sh\necho "{name} $*" >> "{root}/calls"\n{body}exit 1\n')
        stub.chmod(0o755)
    state = root / "xdg_state_home/sparrow-shell"
    state.mkdir()
    return env, state


def session(runtime: Path, env: dict, calls: str):
    """Start the shell once, run IPC calls, return the open surface after each."""
    script = f"""
      qs -p "$1" > "$2" 2>&1 & shell=$!
      sleep 5.5
      step() {{ sleep 1.6; echo "STEP $1 $(grep PROBE "$2" | tail -1)"; }}
      call() {{ qs ipc -p "$shell_qml" call pill "$@" >/dev/null; }}
      shell_qml="$1"; log="$2"
      step start "$log"
      {calls}
      kill $shell; wait $shell 2>/dev/null
      grep -E 'TypeError|ReferenceError|Unable to assign|Binding loop|is not a type|Duplicate' "$log" | sed 's/^/QMLERR /'
    """
    run = subprocess.run(["dbus-run-session", "--", "sh", "-c", script, "sh",
                          str(runtime / "shell.qml"), str(runtime / "shell.log")],
                         env=env, capture_output=True, text=True, timeout=90)
    steps = {}
    for line in run.stdout.splitlines():
        if line.startswith("STEP ") and "PROBE " in line:
            steps[line.split()[1]] = json.loads(line.split("PROBE ", 1)[1])["surface"]
        if line.startswith("QMLERR"):
            check(False, line)
    return steps


def read(path: Path) -> dict:
    return json.loads(path.read_text()) if path.exists() else {}


def shell_flows(tmp: Path, runtime: Path):
    reopen = 'call page "" ai-setup; step reopen "$log"; call hide; step closed "$log"'

    env, state = profile(tmp / "upgrade")
    (state / "flags.json").write_text(json.dumps({"musicViz": False}))
    steps = session(runtime, env, 'call hide; step dismissed "$log"')
    check(steps.get("start") == "ai-setup", f"upgrade: offered once at startup ({steps})")
    check(steps.get("dismissed") == "", "upgrade: dismissible")
    saved = read(state / "ai-setup.json")
    check(saved.get("dismissedVersion") == 1 and saved.get("seenVersion") == 1, f"dismissal persisted: {saved}")
    steps = session(runtime, env, reopen)
    check(steps.get("start") == "", "upgrade: no nag on the next start")
    check(steps.get("reopen") == "ai-setup" and steps.get("closed") == "", f"explicit reopen: {steps}")
    check(read(state / "flags.json").get("paseoEnabled") in (None, False), "badge never enabled by itself")
    log = (tmp / "upgrade/calls").read_text()
    bad = [c for c in log.splitlines() if c.split()[0] in ("sudo", "pacman", "npm", "curl", "xdg-open",
                                                           "gtk-launch", "paseo")
           or c in ("codex login", "claude auth login", "agy login", "tailscale up")]
    check(not bad, f"nothing installed, signed in or launched: {bad}")
    check("codex login status" in log, "the real check ran against the fake tools")

    env, state = profile(tmp / "fresh")
    steps = session(runtime, env, 'call hide; step closed "$log"')
    check(steps.get("start") == "getting-started", f"fresh: Getting Started comes first ({steps})")
    check(steps.get("closed") == "", "fresh: no second window right after it")
    steps = session(runtime, env, "")
    check(steps.get("start") == "ai-setup", f"fresh: AI setup offered at the next start ({steps})")


MISSING = {"npm": False, "codex": {"present": False, "login": ""}, "claude": {"present": False, "login": ""},
           "agy": {"present": False, "login": ""},
           "paseo": {"cli": False, "desktop": False, "daemon": "unknown", "shim": False},
           "tailscale": {"present": False, "state": ""}}
PARTIAL = {"npm": True, "codex": {"present": True, "login": "in"}, "claude": {"present": True, "login": "out"},
           "agy": {"present": False, "login": ""},
           "paseo": {"cli": True, "desktop": True, "daemon": "offline", "shim": False},
           "tailscale": {"present": True, "state": "signed_out"}}
FULL = {"npm": True, **{n: {"present": True, "login": "in"} for n in ("codex", "claude", "agy")},
        "paseo": {"cli": True, "desktop": True, "daemon": "running", "shim": True,
                    "command": "~/.npm-global/bin/paseo"},
        "tailscale": {"present": True, "state": "connected"}}
SHOTS = [("choose", MISSING, 0), ("paseo-missing", MISSING, 1), ("providers-missing", MISSING, 2),
         ("providers-partial", PARTIAL, 2), ("remote-partial", PARTIAL, 3), ("review-offline", PARTIAL, 4),
         ("remote-ready", FULL, 3), ("review-full", FULL, 4)]

RENDER = """import QtQuick
import QtQuick.Window
import Quickshell
import "Singletons"

ShellRoot {
    id: test
    settings.watchFiles: false
    property var shots: SHOTS
    property int index: -1
    Window {
        visible: true; width: 700; height: 800; color: "transparent"
        Rectangle {
            id: frame
            width: 440 * test.zoom; height: surface.implicitHeight + 29 * test.zoom
            radius: 22 * test.zoom; color: Theme.cardBot; border.color: Theme.hair
            AiSetupSurface { id: surface; s: test.zoom; open: true }
        }
    }
    readonly property real zoom: Number(Quickshell.env("ZOOM"))
    Timer {
        interval: 700; running: true; repeat: true
        onTriggered: {
            if (test.index >= 0) {
                const name = test.shots[test.index][0];
                if (name === "remote-ready")
                    console.log("PEER_TEMPLATE " + JSON.stringify(surface.peerCommand));
                console.log("SIZE " + name + " " + frame.width + "x" + frame.height);
                frame.grabToImage(r => r.saveToFile(Quickshell.env("SHOTS") + "/" + name + "-" + Math.round(test.zoom * 100) + ".png"));
            }
            next.start();
        }
    }
    Timer {
        id: next
        interval: 200
        onTriggered: {
            if (++test.index >= test.shots.length) { Qt.quit(); return; }
            AiSetup.report = test.shots[test.index][1];
            AiSetup.setPage(test.shots[test.index][2]);
        }
    }
}
"""


def check_peer_template(output):
    templates = [line.split("PEER_TEMPLATE ", 1)[1] for line in output.splitlines()
                 if "PEER_TEMPLATE " in line]
    check(len(templates) == 1, "ready Remote page exposes one peer template")
    if len(templates) != 1:
        return
    command = shlex.split(json.loads(templates[0]))
    check(command[:2] == ["python3", "-c"] and len(command) == 4, "peer template is one command")
    if len(command) != 4:
        return
    with mock.patch.object(sys, "argv", command[2:]), \
            mock.patch("builtins.input", side_effect=["ws://peer.invalid:6767", "Peer"]), \
            mock.patch("builtins.print"), mock.patch("getpass.getpass", return_value="fixture &?"), \
            mock.patch("subprocess.run", return_value=subprocess.CompletedProcess([], 0)) as run, \
            mock.patch.dict(os.environ, {"PASEO_HOST": "never-target-this"}):
        exec(compile(command[2], "<wizard peer template>", "exec"), {})
    args = run.call_args.args[0]
    check(args == [str(Path.home() / ".npm-global/bin/paseo"), "host", "add",
                   "ws://peer.invalid:6767?password=fixture%20%26%3F", "--label=Peer"],
          "template targets the exact CLI and encodes the hidden fixture password")
    opts = run.call_args.kwargs
    check("PASEO_HOST" not in opts["env"] and opts["stdout"] == opts["stderr"] == subprocess.DEVNULL,
          "template uses local daemon and suppresses CLI output")


def renders(tmp: Path, runtime: Path, out: Path):
    (runtime / "render.qml").write_text(RENDER.replace("SHOTS\n", json.dumps(SHOTS) + "\n", 1))
    for zoom in ("1", "1.25"):
        env, _ = profile(tmp / f"render{zoom}")
        env.update(SHOTS=str(out), ZOOM=zoom)
        palette = os.environ.get("SPARROW_PREVIEW_PALETTE")
        if palette:
            target = Path(env["XDG_CACHE_HOME"]) / "sparrow-shell/palette.json"
            target.parent.mkdir()
            shutil.copy(palette, target)
        run = subprocess.run(["dbus-run-session", "--", "qs", "-p", str(runtime / "render.qml")],
                             env=env, capture_output=True, text=True, timeout=60)
        text = run.stdout + run.stderr
        check_peer_template(text)
        errors = [line for line in text.splitlines() if "PEER_TEMPLATE " not in line
                  and ("Error" in line or "Unable to" in line)]
        check(not errors, f"render at {zoom}: no QML errors {errors[:5]}")
        sizes = [line.split("SIZE ", 1)[1] for line in text.splitlines() if "SIZE " in line]
        print("  " + ", ".join(sizes))
        check(len(list(out.glob(f"*-{round(float(zoom) * 100)}.png"))) == len(SHOTS), f"{len(SHOTS)} shots at {zoom}")


def main() -> int:
    with tempfile.TemporaryDirectory(prefix="sparrow-ai-") as name:
        tmp = Path(name)
        runtime = tmp / "rt"
        shutil.copytree(REPO / "quickshell/sparrow", runtime, ignore=shutil.ignore_patterns("__pycache__"))
        out = Path(sys.argv[1]).resolve() if len(sys.argv) > 1 else tmp / "shots"
        out.mkdir(parents=True, exist_ok=True)
        renders(tmp, runtime, out)
        load_real_shell(runtime)
        shell_flows(tmp, runtime)
    print("AI_SETUP_" + ("FAIL" if FAILURES else "PASS"))
    return 1 if FAILURES else 0


if __name__ == "__main__":
    raise SystemExit(main())
