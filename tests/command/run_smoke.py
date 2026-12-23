#!/usr/bin/env python3
"""Offscreen launcher/timer/parking/clipboard check. Fake Niri socket and fake
wl-clipboard; never touches the real compositor or clipboard.

Usage: run_smoke.py [directory-for-screenshots]
"""
import json
import os
from pathlib import Path
import shutil
import socket
import subprocess
import sys
import tempfile
import threading

REPO = Path(__file__).resolve().parents[2]

# Emits what `wl-paste --watch` would: one child per copy, with its state.
WL_PASTE = """#!/bin/sh
case "$*" in
  --list-types) echo text/plain; exit 0 ;;
esac
while [ "$1" != "--watch" ]; do shift; done; shift
printf 'secret' | CLIPBOARD_STATE=sensitive "$@"
printf 'unknown' | env -u CLIPBOARD_STATE "$@"
head -c 70000 /dev/zero | tr '\\0' a | CLIPBOARD_STATE=data "$@"
printf 'plain copy' | CLIPBOARD_STATE=data "$@"
# A later copy: emitted by whichever watcher is alive to see it.
while :; do
  if [ -e "$HOME/late" ]; then
    rm "$HOME/late"; echo emit >> "$HOME/order"
    printf 'late copy' | CLIPBOARD_STATE=data "$@"
  fi
  sleep 0.1
done
"""


def serve(path: Path, seen: list) -> None:
    server = socket.socket(socket.AF_UNIX)
    server.bind(str(path))
    server.listen()

    def loop():
        while True:
            peer, _ = server.accept()
            with peer, peer.makefile("rw") as stream:
                line = stream.readline()
                if line:
                    seen.append(json.loads(line))
                    stream.write('{"Ok":"Handled"}\n')
                    stream.flush()

    threading.Thread(target=loop, daemon=True).start()


def main() -> int:
    with tempfile.TemporaryDirectory() as name:
        root = Path(name)
        runtime = root / "runtime"
        shutil.copytree(REPO / "quickshell/sparrow", runtime,
                        ignore=shutil.ignore_patterns("__pycache__"))
        shutil.copy(REPO / "tests/command/smoke.qml", runtime / "smoke.qml")
        # Stand in for the integrator's registrations when not yet present.
        qmldir = runtime / "Singletons/qmldir"
        text = qmldir.read_text()
        for singleton in ("Timers", "Parking", "ClipboardHistory"):
            if f" {singleton} " not in text:
                text += f"singleton {singleton} 1.0 {singleton}.qml\n"
        qmldir.write_text(text)
        flags = runtime / "Singletons/Flags.qml"
        text = flags.read_text()
        if "clipboardHistory" not in text:
            text = text.replace("property alias reduceMotion: adapter.reduceMotion",
                                "property alias reduceMotion: adapter.reduceMotion\n"
                                "    property alias clipboardHistory: adapter.clipboardHistory")
            text = text.replace("property bool reduceMotion: false",
                                "property bool reduceMotion: false\n"
                                "            property bool clipboardHistory: false")
            flags.write_text(text)
        (runtime / "scripts/wallpaper.sh").write_text("#!/bin/sh\nexit 0\n")
        (runtime / "scripts/removable-media.py").write_text(
            "print('{\"ok\": true, \"drives\": []}')\n")
        # ext-session-lock does not exist offscreen; only the flag is simulated.
        lock = runtime / "Singletons/ScreenLock.qml"
        text = lock.read_text()
        patched = text.replace("readonly property bool locked: sessionLock.locked",
                               "property bool locked: false")
        assert patched != text
        lock.write_text(patched)
        stubs = root / "bin"
        stubs.mkdir()
        scripts = {c: "#!/bin/sh\nexit 1\n" for c in
                   ("systemctl", "ddcutil", "brightnessctl", "niri", "curl", "nmcli", "wpctl")}
        scripts["niri"] = '#!/bin/sh\ncase "$*" in *event-stream*) exec sleep 120 ;; esac\nexit 1\n'
        scripts["wl-paste"] = WL_PASTE
        scripts["wl-copy"] = "#!/bin/sh\ncat >/dev/null\n"
        scripts["notify-send"] = "#!/bin/sh\nexit 0\n"
        for command, body in scripts.items():
            (stubs / command).write_text(body)
            (stubs / command).chmod(0o755)
        actions: list = []
        serve(root / "niri.sock", actions)
        env = {"PATH": f"{stubs}:/usr/bin", "LANG": "C.UTF-8", "QT_QPA_PLATFORM": "offscreen",
               "GSETTINGS_BACKEND": "memory", "NIRI_SOCKET": str(root / "niri.sock"),
               "PYTHONDONTWRITEBYTECODE": "1",
               "DBUS_SYSTEM_BUS_ADDRESS": f"unix:path={root / 'no-system-bus'}"}
        for key in ("HOME", "XDG_CONFIG_HOME", "XDG_DATA_HOME", "XDG_STATE_HOME",
                    "XDG_CACHE_HOME", "XDG_RUNTIME_DIR"):
            (root / key.lower()).mkdir(mode=0o700)
            env[key] = str(root / key.lower())
        (Path(env["XDG_STATE_HOME"]) / "sparrow-shell").mkdir()
        env["XDG_DATA_DIRS"] = str(root / "xdg_data_home")
        apps = Path(env["XDG_DATA_HOME"]) / "applications"
        apps.mkdir()
        for app, generic in (("Files", "Files"), ("Chatter", "Messenger")):
            (apps / f"{app.lower()}.desktop").write_text(
                f"[Desktop Entry]\nType=Application\nName={app}\nGenericName={generic}\nExec=true\n")
        if sys.argv[1:]:
            shots = Path(sys.argv[1]).resolve()
            shots.mkdir(parents=True, exist_ok=True)
            env["SPARROW_SHOTS"] = str(shots)
        run = subprocess.run(["dbus-run-session", "--", "qs", "-p", str(runtime / "smoke.qml")],
                             env=env, capture_output=True, text=True, timeout=120)
        log = run.stdout + run.stderr
        print(log)
        kinds = [next(iter(a["Action"])) for a in actions]
        print("NIRI_ACTIONS", json.dumps(actions))
        wanted = ["MoveWindowToWorkspace", "SetWorkspaceName", "MoveWindowToWorkspace",
                  "UnsetWorkspaceName"]
        saved = (Path(env["XDG_STATE_HOME"]) / "sparrow-shell")
        leaked = [p.name for p in saved.iterdir() if "plain copy" in p.read_text(errors="replace")]
        order = Path(env["HOME"]) / "order"
        order = order.read_text().split() if order.exists() else []
        print("clipboard watcher order", order)
        ok = "COMMAND_SMOKE_PASS" in log and order == ["unlock", "emit"] and kinds == wanted and not leaked
        print("actions", kinds, "leaked", leaked, "=>", "PASS" if ok else "FAIL")
        return 0 if ok else 1


if __name__ == "__main__":
    raise SystemExit(main())
