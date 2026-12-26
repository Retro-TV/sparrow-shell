#!/usr/bin/env python3
"""Offscreen Pill/notification integration on a private D-Bus; never touches the desktop.

Usage: run_smoke.py [directory-for-screenshots]
       run_smoke.py --shell   (load the real shell.qml and drive its IPC)
       run_smoke.py --shell-storm   (rapid IPC switching through the real shell.qml)
       run_smoke.py --motion [directory]   (step the real Pill's morph by hand)
       run_smoke.py --media-osd  (media metadata must never flash the OSD)
"""
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile

REPO = Path(__file__).resolve().parents[2]


def load_real_shell(runtime: Path) -> None:
    """Make shell.qml loadable offscreen; only window plumbing is removed."""
    source = (runtime / "shell.qml").read_text()
    source = source.replace("PanelWindow {", "StubWindow {")
    source = re.sub(r"\n +WlrLayershell\.[^\n]*(\n +&&[^\n]*)?", "", source)
    source = re.sub(r"\n +anchors \{ (top|left)[^\n]*\}", "", source)
    source = re.sub(r"\n +IdleInhibitor \{[^\n]*\}", "", source)
    source = source.replace("    id: root\n", "    id: root\n" + PROBE, 1)
    source = source.replace("ShellRoot {", "ShellRoot {\n    settings.watchFiles: false", 1)
    (runtime / "shell.qml").write_text(source)
    shutil.copy(REPO / "tests/pill/StubWindow.qml", runtime / "StubWindow.qml")


PROBE = """    Timer {
        interval: 700; running: true; repeat: true
        onTriggered: console.log("PROBE " + JSON.stringify({
            surface: root.openSurface, inbox: Notifs.inboxOpen, outputs: Notifs.outputs.length,
            popups: Notifs.popups.length, routed: Notifs.popups.filter(p => p.output !== "").length,
            missed: Notifs.missedCount, unread: Notifs.unread }))
    }
"""


def shell_entry(runtime: Path, env: dict) -> int:
    """Drive the real shell through its public IPC and real notifications."""
    load_real_shell(runtime)
    script = """
      qs -p "$1" > "$2" 2>&1 & shell=$!
      sleep 4
      step() { sleep 1.6; echo "STEP $1 $(grep PROBE "$2" | tail -1)"; }
      call() { qs ipc -p "$shell_qml" call pill "$@"; }
      shell_qml="$1"; log="$2"
      notify-send -a Chat -t 0 One "toast"; sleep 1.6; echo "STEP toast $(grep PROBE "$log" | tail -1)"
      echo "STEP ipc-dnd $(call setDnd true) $(call getDnd) $(call setDnd false)"
      call link ""; sleep 1.6; echo "STEP inbox $(grep PROBE "$log" | tail -1)"
      call page "" diagnostics; sleep 1.6; echo "STEP diagnostics $(grep PROBE "$log" | tail -1)"
      call hide; call agents ""; sleep 1.6; echo "STEP agents-off $(grep PROBE "$log" | tail -1)"
      call park
      call hide; sleep 1.6; echo "STEP closed $(grep PROBE "$log" | tail -1)"
      kill $shell; wait $shell 2>/dev/null
      grep -E 'Error|TypeError|ReferenceError|Unable to assign|Binding loop' "$log" | grep -v pipewire
    """
    run = subprocess.run(["dbus-run-session", "--", "sh", "-c", script, "sh",
                          str(runtime / "shell.qml"), str(runtime / "shell.log")],
                         env=env, capture_output=True, text=True, timeout=90)
    print(run.stdout + run.stderr)
    steps = {}
    for line in run.stdout.splitlines():
        if line.startswith("STEP ") and "PROBE " in line:
            steps[line.split()[1]] = json.loads(line.split("PROBE ", 1)[1])
    expected = {
        "toast": {"outputs": 1, "popups": 1, "routed": 1, "unread": 1, "missed": 0},
        "inbox": {"surface": "link", "inbox": True, "popups": 0, "unread": 0},
        "diagnostics": {"surface": "diagnostics"},
        "agents-off": {"surface": ""},
        "closed": {"surface": "", "inbox": False, "missed": 0},
    }
    bad = [f"{name}.{key}={steps.get(name, {}).get(key)!r}" for name, want in expected.items()
           for key, value in want.items() if steps.get(name, {}).get(key) != value]
    if "STEP ipc-dnd true true true" not in run.stdout:
        bad.append("ipc-dnd")
    print("SHELL_ENTRY_" + ("FAIL " + ", ".join(bad) if bad else "PASS"))
    return 1 if bad else 0


CRASH = r".*(?:pure virtual|FATAL|has crashed|has been restarted).*"


def shell_storm(runtime: Path, env: dict) -> int:
    """Open, switch and close real surfaces faster than a morph can finish."""
    load_real_shell(runtime)
    script = '''
      qs -p "$1" > "$2" 2>&1 & shell=$!
      sleep 3
      call() { out=$(qs ipc -p "$@" 2>&1) && [ -z "$out" ] || echo "IPC-FAIL $* $out"; }
      n=0
      for round in 1 2 3 4 5 6 7 8; do
        for page in launcher settings launcher calendar mixer launcher link diagnostics cast \\
                    appearance launcher display keybinds launcher sysmon wallpaper recorder; do
          call "$1" call pill page "" $page; n=$((n+1))
          [ $((n % 4)) = 0 ] && sleep 0.15
        done
        notify-send -a Chat -t 300 Storm "round $round"
        call "$1" call pill hide
        sleep 0.2
      done
      sleep 1.2
      kill -0 $shell && echo "ALIVE $n switches"
      echo "LAST $(grep PROBE "$2" | tail -1)"
      kill $shell; wait $shell 2>/dev/null
      cat "$2"
    '''
    run = subprocess.run(["dbus-run-session", "--", "sh", "-c", script, "sh",
                          str(runtime / "shell.qml"), str(runtime / "shell.log")],
                         env=env, capture_output=True, text=True, timeout=80)
    log = run.stdout + run.stderr
    bad = re.findall(CRASH, log) + re.findall(r"IPC-FAIL.*", log) + re.findall(
        r".*(?:TypeError|ReferenceError|Binding loop|Unable to assign).*", log)
    alive = re.search(r"ALIVE.*", log)
    closed = re.search(r'LAST .*"surface":"",', log)
    for line in bad[:20]:
        print("BROKEN " + line)
    print(alive.group(0) if alive else "DEAD")
    print("\n".join(re.findall(r"^LAST.*", log, re.M)))
    ok = bool(alive and closed) and not bad
    print("SHELL_STORM_" + ("PASS" if ok else "FAIL"))
    return 0 if ok else 1


def main() -> int:
    with tempfile.TemporaryDirectory() as name:
        root = Path(name)
        runtime = root / "runtime"
        shutil.copytree(REPO / "quickshell/sparrow", runtime,
                        ignore=shutil.ignore_patterns("__pycache__"))
        entry = ("media_osd.qml" if "--media-osd" in sys.argv else
                 "motion.qml" if "--motion" in sys.argv else "smoke.qml")
        shutil.copy(REPO / "tests/pill" / entry, runtime / entry)
        # The offscreen platform has no layer-shell; the tray menu needs one.
        (runtime / "Tray.qml").write_text(
            """import QtQuick
Item {
    property real s: 1
    property Item popupLayer
    property Item pillBody
    property bool menuOpen: false
    property bool allowed: true
    signal requestMenu()
    signal dismissMenu()
}
""")
        shots_dir = next((a for a in sys.argv[1:] if not a.startswith("--")), None)
        # Do not execute wallpaper/theme writers from a copied test runtime.
        (runtime / "scripts/wallpaper.sh").write_text("#!/bin/sh\nexit 0\n")
        # Peripheral fixtures: the harness feeds the device list instead of UPower.
        peripherals = runtime / "Singletons/Peripherals.qml"
        source = peripherals.read_text()
        patched = re.sub(r"readonly property var devices: [^\n]*",
                         "property var devices: []", source)
        assert patched != source
        peripherals.write_text(patched)
        # Never enumerate the host's drives; the harness feeds its own list.
        (runtime / "scripts/removable-media.py").write_text(
            "print('{\"ok\": true, \"drives\": []}')\n")
        (runtime / "scripts/paseo-status.py").write_text(
            "print('{\"available\": true, \"ok\": true, \"running\": 2, \"waiting\": 1, \"idle\": 3}')\n")
        stubs = root / "bin"
        stubs.mkdir()
        for command in ("systemctl", "ddcutil", "brightnessctl", "niri", "curl",
                        "gsr-ui-cli", "nmcli", "wpctl", "gsettings", "nvidia-smi"):
            (stubs / command).write_text("#!/bin/sh\nexit 1\n")
            (stubs / command).chmod(0o755)
        # An idle event stream; a failing one resets Niri state on every retry.
        (stubs / "niri").write_text(
            '#!/bin/sh\ncase "$*" in *event-stream*) exec sleep 120 ;; esac\nexit 1\n')
        env = {"PATH": f"{stubs}:/usr/bin", "LANG": "C.UTF-8", "QT_QPA_PLATFORM": "offscreen",
               "GSETTINGS_BACKEND": "memory",
               "DBUS_SYSTEM_BUS_ADDRESS": f"unix:path={root / 'no-system-bus'}"}
        for key in ("HOME", "XDG_CONFIG_HOME", "XDG_DATA_HOME", "XDG_STATE_HOME",
                    "XDG_CACHE_HOME", "XDG_RUNTIME_DIR"):
            (root / key.lower()).mkdir(mode=0o700)
            env[key] = str(root / key.lower())
        state = Path(env["XDG_STATE_HOME"]) / "sparrow-shell"
        state.mkdir()
        (state / "flags.json").write_text(json.dumps({"dnd": False, "musicViz": False}))
        # The one-time AI setup offer has its own test (tests/ai_setup/run.py).
        (state / "ai-setup.json").write_text(json.dumps({"seenVersion": 999}))
        if "--shell" in sys.argv or "--shell-storm" in sys.argv:
            # Real outputs are always named; offscreen's default screen is not.
            screens = root / "screens.json"
            screens.write_text(json.dumps({"screens": [
                {"name": "TEST-1", "x": 0, "y": 0, "width": 1920, "height": 1080}]}))
            env["QT_QPA_PLATFORM"] = f"offscreen:configfile={screens}"
            return (shell_storm if "--shell-storm" in sys.argv else shell_entry)(runtime, env)
        if shots_dir:
            shots = Path(shots_dir).resolve()
            shots.mkdir(parents=True, exist_ok=True)
            env["SPARROW_SHOTS"] = str(shots)
        # A file, not a pipe: after a crash the relauncher can hold a pipe open.
        with open(root / "log", "w+") as sink:
            try:
                subprocess.run(["dbus-run-session", "--", "qs", "-p", str(runtime / entry)],
                               env=env, stdout=sink, stderr=subprocess.STDOUT, timeout=75)
            except subprocess.TimeoutExpired:
                print("BROKEN timed out")
        log = (root / "log").read_text(errors="replace")
        print(log)
        broken = re.findall(r".*(?:TypeError|ReferenceError|Binding loop|Unable to assign).*", log)
        broken += re.findall(CRASH, log)
        for line in broken:
            print("BROKEN " + line)
        return 0 if re.search(r"PILL_(SMOKE|MOTION|MEDIA_OSD)_PASS", log) and not broken else 1


if __name__ == "__main__":
    raise SystemExit(main())
