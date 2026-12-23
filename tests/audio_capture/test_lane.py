import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest

RUNTIME = Path(__file__).resolve().parents[2] / "quickshell/sparrow"
sys.path.insert(0, str(RUNTIME / "scripts"))
from capture_card import validate
from gsr_replay import has_replay


class CaptureValidation(unittest.TestCase):
    def test_owned_recent_screenshot_and_rejections(self):
        with tempfile.TemporaryDirectory() as name:
            root = Path(name)
            folder = root / "Screenshots"
            folder.mkdir()
            image = folder / "test #1.png"
            image.write_bytes(b"\x89PNG\r\n\x1a\n" + b"\0" * 24)
            self.assertIn("test%20%231.png", validate(image, folder, "screenshot")["url"])
            with self.assertRaises(ValueError):
                validate(image, folder, "recording")
            (root / "elsewhere").mkdir()
            with self.assertRaises(ValueError):
                validate(image, root / "elsewhere", "screenshot")
            alias = folder / "alias.png"
            alias.symlink_to(image)
            with self.assertRaises(ValueError):
                validate(alias, folder, "screenshot")
            invalid = folder / "invalid.png"
            invalid.write_text("not an image")
            with self.assertRaises(ValueError):
                validate(invalid, folder, "screenshot")
            os.utime(image, (1, 1))
            with self.assertRaises(ValueError):
                validate(image, folder, "screenshot")

    def test_existing_replay_guard(self):
        with tempfile.TemporaryDirectory() as name:
            proc = Path(name)
            node = proc / "42"
            node.mkdir()
            args = node / "cmdline"
            args.write_bytes(b"gpu-screen-recorder\0-o\0recording.mp4\0")
            self.assertFalse(has_replay(proc))
            args.write_bytes(b"gpu-screen-recorder\0-r\0" + b"60\0")
            self.assertTrue(has_replay(proc))


@unittest.skipUnless(all(shutil.which(x) for x in ("qs", "dbus-run-session", "notify-send")),
                     "isolated Quickshell notification fixture requires qs and D-Bus")
class SnoozeFixture(unittest.TestCase):
    def test_live_and_expired_snooze(self):
        with tempfile.TemporaryDirectory() as name:
            root = Path(name)
            sing = root / "Singletons"
            lib = root / "lib"
            sing.mkdir()
            lib.mkdir()
            shutil.copyfile(RUNTIME / "Singletons/Notifs.qml", sing / "Notifs.qml")
            shutil.copyfile(RUNTIME / "lib/notif-route.js", lib / "notif-route.js")
            for component in ("Cards", "ScreenRec"):
                shutil.copyfile(RUNTIME / "Singletons" / (component + ".qml"), sing / (component + ".qml"))
            (sing / "qmldir").write_text("".join(
                f"singleton {item} {item}.qml\n"
                for item in ("Flags", "Notifs", "Niri", "Cards", "ScreenRec", "Casts")))
            (sing / "Casts.qml").write_text(
                "pragma Singleton\nimport QtQuick\nQtObject { property var quietReasons: [] }\n")
            (sing / "Flags.qml").write_text("""pragma Singleton
import QtQuick
QtObject {
    property bool dnd: false
    property string recordDir: ""
    property int recordFps: 60
    property int recordCountdown: 0
    property string recordQuality: "high"
    property bool recordCursor: false
    property bool recordMic: false
    property bool recordDesktop: false
}
""")
            (sing / "Niri.qml").write_text("pragma Singleton\nimport QtQuick\nQtObject { property var outputs: [] }\n")
            scripts = root / "scripts"
            scripts.mkdir()
            (scripts / "rec-thumbs.sh").write_text("exit 0\n")
            (scripts / "gsr_recording_state.py").write_text(
                "print(" + repr('{"owner":"none","can_stop":false}') + ")\n")
            (scripts / "gsr_replay.py").write_text(
                'import subprocess\nraise SystemExit(subprocess.call(["gsr-ui-cli", "start-replay"]))\n')
            stubs = root / "bin"
            stubs.mkdir()
            replay = stubs / "gsr-ui-cli"
            replay.write_text("""#!/bin/sh
echo "$1" >> "$HOME/replay-calls"
case "$1" in
  recording-status) if test -f "$HOME/replay"; then echo replay; fi ;;
  start-replay) touch "$HOME/replay" ;;
  replay-save) test -f "$HOME/replay" ;;
  stop-replay) rm "$HOME/replay" ;;
  *) exit 99 ;;
esac
""")
            replay.chmod(0o700)
            (root / "shell.qml").write_text("""
import QtQuick
import Quickshell
import Quickshell.Io
import "Singletons"
ShellRoot {
    property string sleepId: ""
    property int replayStep: 0
    property bool snoozeDone: false
    property bool inboxOpened: false
    Connections {
        target: Cards
        function onOpenInbox() { inboxOpened = true; }
    }
    function check(ok, message) {
        if (!ok) throw new Error(message);
    }
    Process { id: send; command: ["notify-send", "-t", "0", "Fixture", "Body"] }
    Timer {
        interval: 200; running: true
        onTriggered: {
            void Notifs.tracked;
            ScreenRec.recorderOpen = true;
            send.running = true;
        }
    }
    Timer {
        interval: 35; running: true; repeat: true
        onTriggered: {
            try {
                if (replayStep === 0 && ScreenRec.replayAvailable) {
                    ScreenRec.replayAction("start-replay");
                    replayStep++;
                } else if (replayStep === 1 && ScreenRec.replayActive) {
                    ScreenRec.replayAction("replay-save");
                    replayStep++;
                } else if (replayStep === 2 && ScreenRec.replayFeedback === "Clip save requested") {
                    ScreenRec.replayAction("stop-replay");
                    replayStep++;
                }
                if (snoozeDone) {
                    if (replayStep === 3 && !ScreenRec.replayActive && !ScreenRec.replayBusy) {
                        Cards.offer({kind: "recap", count: 2});
                        Cards.act("open");
                        check(inboxOpened && Cards.current === null, "recap should open inbox and close");
                        console.log("LANE_SNOOZE_PASS");
                        Qt.quit();
                    }
                } else if (sleepId) {
                    if (Notifs.tracked.length > 0) return;
                    check(Notifs.history.length === 0, "expiration must not duplicate a snoozed item");
                    Notifs.wake(sleepId);
                    check(Notifs.history.length === 1 && Notifs.history[0].summary === "Fixture",
                        "expired wake should restore a text snapshot once");
                    check(Notifs.snoozed.length === 0, "snooze queue was not cleared");
                    snoozeDone = true;
                } else if (Notifs.tracked.length > 0) {
                    const n = Notifs.tracked[0];
                    check(Notifs.snooze(n, 15), "snooze failed");
                    check(Notifs.count === 0 && Notifs.popups.length === 0, "snooze was not hidden");
                    Notifs.wake(Notifs.snoozed[0].id);
                    check(Notifs.inboxTracked[0] === n, "live wake should reuse the original");
                    check(Notifs.snooze(n, 15), "second snooze failed");
                    sleepId = Notifs.snoozed[0].id;
                    n.expire();
                }
            } catch (error) {
                console.error(error);
                Qt.exit(1);
            }
        }
    }
}
""")
            env = {"PATH": str(stubs) + ":" + os.environ["PATH"], "QT_QPA_PLATFORM": "offscreen",
                   "GSETTINGS_BACKEND": "memory",
                   "DBUS_SYSTEM_BUS_ADDRESS": f"unix:path={root / 'no-system-bus'}"}
            for key in ("HOME", "XDG_CONFIG_HOME", "XDG_DATA_HOME", "XDG_STATE_HOME",
                        "XDG_CACHE_HOME", "XDG_RUNTIME_DIR"):
                directory = root / key.lower()
                directory.mkdir(mode=0o700)
                env[key] = str(directory)
            result = subprocess.run(["dbus-run-session", "--", "qs", "-p", str(root)],
                                    capture_output=True, text=True, env=env, timeout=8)
            log = result.stdout + result.stderr
            self.assertEqual(result.returncode, 0, log)
            self.assertIn("LANE_SNOOZE_PASS", log)
            self.assertEqual([line for line in (root / "home/replay-calls").read_text().splitlines()
                              if line != "recording-status"],
                             ["start-replay", "replay-save", "stop-replay"])


if __name__ == "__main__":
    unittest.main()
