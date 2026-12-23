#!/usr/bin/env python3
"""Exercise shell.qml with offscreen windows and a fake StatusNotifier menu."""
import json
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile

HERE = Path(__file__).resolve().parent
REPO = HERE.parents[1]


def fixture_shell(runtime):
    path = runtime / "shell.qml"
    qml = path.read_text().replace("PanelWindow {", "StubWindow {")
    qml = re.sub(r"\n +WlrLayershell\.[^\n]*(\n +&&[^\n]*)?", "", qml)
    qml = re.sub(r"\n +anchors \{ (top|left)[^\n]*\}", "", qml)
    qml = re.sub(r"\n +IdleInhibitor \{[^\n]*\}", "", qml)
    qml = qml.replace("screen: modelData", "testScreen: modelData")
    qml = qml.replace("import QtQuick\n", "import QtQuick\nimport QtTest\n")
    qml = qml.replace("    id: root\n", "    id: root\n    settings.watchFiles: false\n"
                      + (HERE / "probe.qml").read_text(), 1)
    qml = qml.replace("            id: overlay\n", """            id: overlay
            Component.onCompleted: root.testOverlays[modelData.name] = overlay.contentItem
""")
    qml = qml.replace("    settings.watchFiles: false\n",
                      "    settings.watchFiles: false\n    property var testOverlays: ({})\n")
    qml = qml.replace("                    id: pill\n",
                      '                    id: pill\n                    objectName: "testPill:" + screenName\n')
    # Fullscreen comes from the compositor; let the probe stand in for it.
    needle = "    function hasFullscreenToplevelOnScreen(screenName) {\n"
    assert needle in qml
    qml = qml.replace(needle, needle + "        if (root.testFullscreen === screenName)\n            return true;\n", 1)
    qml = qml.replace("    settings.watchFiles: false\n",
                      "    settings.watchFiles: false\n    property string testFullscreen: \"\"\n")
    path.write_text(qml)
    (runtime / "StubWindow.qml").write_text("""
import QtQuick
Window {
    property var testScreen
    property var mask
    property var exclusionMode
    property real exclusiveZone
    property bool aboveWindows
    property real implicitWidth
    property real implicitHeight
    screen: Qt.application.screens.find(candidate => testScreen && candidate.name === testScreen.name)
        || Qt.application.screens[0]
    x: testScreen && testScreen.name === "TEST-B" ? 1920 : 0
    width: testScreen ? testScreen.width : 1
    height: testScreen ? testScreen.height : 1
}
""")

    tray = runtime / "Tray.qml"
    qml = tray.read_text().replace("QsMenuOpener {", "TestMenuOpener {")
    qml = qml.replace('    id: tray\n', '''    id: tray
    readonly property var testItems: [
        { id: "fixture", icon: Qt.resolvedUrl("tray-fixture.svg"), hasMenu: true,
            onlyMenu: true, menu: [{ text: "Show the UI", enabled: true },
                { text: "Quit", enabled: true, triggered: () => console.error("TRIGGERED_QUIT") }] },
        { id: "second", icon: "image://icon/sparrow-probe", hasMenu: true,
            onlyMenu: true, menu: [{ text: "Open App", enabled: true }] }
    ]
''')
    qml = qml.replace("SystemTray.items.values.length", "tray.testItems.length")
    qml = qml.replace("model: SystemTray.items", "model: tray.testItems")
    qml = qml.replace("source: slot.safeItemData.icon",
                      'objectName: "testTrayImage:" + slot.safeItemData.id\n'
                      "                    source: slot.safeItemData.icon")
    tray.write_text(qml)
    (runtime / "TestMenuOpener.qml").write_text("""
import QtQuick
QtObject {
    property var menu: null
    readonly property var children: ({ values: menu || [] })
}
""")
    (runtime / "tray-fixture.svg").write_text(
        '<svg xmlns="http://www.w3.org/2000/svg" width="32" height="32">'
        '<rect x="2" y="2" width="28" height="28" rx="8" fill="#396c97"/>'
        '<circle cx="16" cy="16" r="7" fill="#e8ecf1"/></svg>')


def main():
    with tempfile.TemporaryDirectory(prefix="sparrow-dual-style-") as directory:
        root = Path(directory)
        runtime = root / "runtime"
        shutil.copytree(REPO / "quickshell/sparrow", runtime,
                        ignore=shutil.ignore_patterns("__pycache__"))
        fixture_shell(runtime)

        # Guard subprocesses with a small allowlist. Replace every copied shell
        # helper, including wallpaper.sh, so even direct shell invocations
        # cannot configure the live desktop. Only the read-only local catalog
        # is needed from the Python helpers.
        for script in (runtime / "scripts").glob("*.sh"):
            script.write_text("#!/bin/sh\nexit 0\n")
        for script in (runtime / "scripts").glob("*.py"):
            if script.name != "theme_model.py":
                script.write_text("raise SystemExit(1)\n")
        # Keep the real telemetry parser, but feed it synthetic Linux counters.
        telemetry = runtime / "Singletons/Sysmon.qml"
        qml = telemetry.read_text()
        fixture_commands = {
            "detectProc": "printf 'TEMP /fixture/temperature\\nGPU nvidia\\n'",
            "fastProc": "printf 'CPU 100 80\\nMEM 31457280 19922944 8388608 6291456\\nNET 0 0\\nTMP 60000\\n'",
            "gpuProc": "printf '15,54,1024,16384\\n'",
            "slowProc": "printf 'DISK 76\\nUP 11340\\n'",
        }
        for process, command in fixture_commands.items():
            pattern = rf"(id: {process}\s+command:) .*?(?=\n        stdout:)"
            qml, count = re.subn(pattern, lambda match: match[1] + " "
                                 + json.dumps(["sh", "-c", command]), qml, flags=re.S)
            assert count == 1, process
        telemetry.write_text(qml)
        bin_dir = root / "bin"
        bin_dir.mkdir()
        for name in ("qs", "dbus-run-session", "dbus-daemon", "sh", "bash", "python3",
                     "sleep", "cat", "find", "sort", "timeout", "node"):
            (bin_dir / name).symlink_to(shutil.which(name))
        niri = bin_dir / "niri"
        niri.write_text('#!/bin/sh\ncase "$*" in *event-stream*) exec sleep 120 ;; esac\nexit 1\n')
        niri.chmod(0o700)
        for name in ("systemctl", "gsettings", "curl", "ddcutil", "brightnessctl", "wpctl",
                     "wl-paste", "wl-copy", "nmcli", "pkexec", "xdg-open"):
            stub = bin_dir / name
            stub.write_text("#!/bin/sh\nexit 1\n")
            stub.chmod(0o700)
        screens = root / "screens.json"
        screens.write_text(json.dumps({"screens": [
            {"name": "TEST-A", "x": 0, "y": 0, "width": 1920, "height": 1080, "dpr": 1},
            {"name": "TEST-B", "x": 1920, "y": 0, "width": 840, "height": 640, "dpr": 1.5}
        ]}))
        env = {
            "PATH": str(bin_dir), "LANG": "C.UTF-8", "QT_QUICK_BACKEND": "software",
            "QT_QPA_PLATFORM": f"offscreen:configfile={screens}", "GSETTINGS_BACKEND": "memory",
            "DBUS_SYSTEM_BUS_ADDRESS": f"unix:path={root / 'no-system-bus'}",
            "NIRI_SOCKET": str(root / "no-niri"), "PIPEWIRE_RUNTIME_DIR": str(root),
            "PIPEWIRE_REMOTE": "no-pipewire", "PULSE_SERVER": f"unix:{root / 'no-pulse'}",
            "PYTHONDONTWRITEBYTECODE": "1", "SPARROW_TEST_QML": str(runtime / "shell.qml"),
        }
        for key in ("HOME", "XDG_CONFIG_HOME", "XDG_DATA_HOME", "XDG_STATE_HOME",
                    "XDG_CACHE_HOME", "XDG_RUNTIME_DIR", "XDG_CONFIG_DIRS", "XDG_DATA_DIRS"):
            path = root / key.lower()
            path.mkdir(mode=0o700)
            env[key] = str(path)
        apps = Path(env["XDG_DATA_HOME"]) / "applications"
        apps.mkdir()
        for app in ("Files", "Terminal", "Music", "Web Browser", "Image Editor", "Volume Control"):
            (apps / f"{app.lower().replace(' ', '-')}.desktop").write_text(
                f"[Desktop Entry]\nType=Application\nName={app}\nExec=false\n")
        icons = Path(env["XDG_DATA_HOME"]) / "icons/hicolor"
        (icons / "scalable/apps").mkdir(parents=True)
        (icons / "index.theme").write_text(
            "[Icon Theme]\nName=Hicolor\nDirectories=scalable/apps\n"
            "[scalable/apps]\nSize=32\nType=Scalable\nMinSize=8\nMaxSize=128\n")
        shutil.copy(runtime / "tray-fixture.svg", icons / "scalable/apps/sparrow-probe.svg")
        state = Path(env["XDG_STATE_HOME"]) / "sparrow-shell"
        state.mkdir()
        if len(sys.argv) > 1:
            shots = Path(sys.argv[1]).resolve()
            shots.mkdir(parents=True, exist_ok=True)
            env["SPARROW_SHOTS"] = str(shots)
        # The one-time AI setup offer has its own test (tests/ai_setup/run.py).
        (state / "ai-setup.json").write_text(json.dumps({"seenVersion": 999}))
        (state / "flags.json").write_text(json.dumps({
            "uiScale": 0.85, "musicViz": False,
            "pillByOutput": {"TEST-B": {"uiScale": 1.2}}
        }))
        # Keep test imports pointed at the same isolated copy used by QML.
        motion_test = runtime / "lib/motion-bridge.test.mjs"
        motion_test.write_text((HERE / "motion.test.mjs").read_text().replace(
            "../../quickshell/sparrow/lib/", "./"))
        motion = subprocess.run(
            ["dbus-run-session", "--", "node", "--test",
             str(runtime / "lib/pill-motion.test.mjs"), str(runtime / "lib/pill-state.test.mjs"),
             str(motion_test)],
            env=env, cwd=root, text=True, capture_output=True, timeout=15, check=False)
        print(motion.stdout + motion.stderr)
        if motion.returncode:
            return 1
        with (root / "log").open("w") as log:
            try:
                subprocess.run(["dbus-run-session", "--", "qs", "-p", env["SPARROW_TEST_QML"]],
                               env=env, cwd=root, stdout=log, stderr=subprocess.STDOUT, timeout=70,
                               check=False)
            except subprocess.TimeoutExpired:
                print("Timed out")
        log = (root / "log").read_text(errors="replace")
        print(log)
        errors = r"NOT OK|TRIGGERED_QUIT|TypeError|ReferenceError|Binding loop|Cannot assign|Unable to assign|FATAL|[Cc]rashed"
        if "DUAL_STYLE_PASS" not in log or re.search(errors, log):
            return 1
        restart = subprocess.run(
            ["dbus-run-session", "--", "qs", "-p", env["SPARROW_TEST_QML"]],
            env={**env, "SPARROW_MODULE_RESTART": "1"}, cwd=root,
            text=True, capture_output=True, timeout=15, check=False)
        log = restart.stdout + restart.stderr
        print(log)
        return int("MODULAR_RESTART_PASS" not in log or bool(re.search(errors, log)))


if __name__ == "__main__":
    sys.exit(main())
