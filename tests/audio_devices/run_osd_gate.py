#!/usr/bin/env python3
"""Exercise the actual audio OSD gate with simulated PipeWire lifecycle events.

Uses a private offscreen Quickshell process; never changes the real audio graph.
"""

import os
from pathlib import Path
import shutil
import subprocess
import tempfile

HERE = Path(__file__).resolve().parent
REPO = HERE.parents[1]

with tempfile.TemporaryDirectory(prefix="sparrow-osd-test-") as name:
    tmp = Path(name)
    runtime = tmp / "runtime"
    runtime.mkdir(mode=0o700)
    shutil.copy(HERE / "osd_gate.qml", runtime / "osd_gate.qml")
    shutil.copy(REPO / "quickshell/sparrow/AudioOsdGate.qml", runtime / "AudioOsdGate.qml")
    env = {"PATH": os.environ.get("PATH", "/usr/bin"), "LANG": "C.UTF-8",
           "QT_QPA_PLATFORM": "offscreen", "HOME": str(tmp)}
    for key in ("XDG_CONFIG_HOME", "XDG_CACHE_HOME", "XDG_STATE_HOME",
                "XDG_DATA_HOME", "XDG_RUNTIME_DIR"):
        folder = tmp / key.lower()
        folder.mkdir(mode=0o700)
        env[key] = str(folder)
    run = subprocess.run(["dbus-run-session", "--", "qs", "-p", str(runtime / "osd_gate.qml")],
                         env=env, capture_output=True, text=True, timeout=30)
    output = run.stdout + run.stderr
    for line in output.splitlines():
        if any(marker in line for marker in ("PASS ", "FAIL ", "AUDIO_OSD_GATE", "ERROR:")):
            print(line)
    if run.returncode or "AUDIO_OSD_GATE PASS 13" not in output:
        print(output)
        raise SystemExit(1)
