"""Exercise the actual Weather singleton in an isolated Quickshell process."""
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest


REPO = Path(__file__).resolve().parents[2]


@unittest.skipUnless(shutil.which("qs"), "Quickshell required")
class WeatherTests(unittest.TestCase):
    def test_weather_failure_retry_and_city_change(self):
        with tempfile.TemporaryDirectory() as name:
            root = Path(name)
            (root / "Singletons").mkdir()
            (root / "bin").mkdir()
            (root / "run").mkdir(mode=0o700)
            shutil.copyfile(REPO / "quickshell/sparrow/Singletons/Weather.qml",
                            root / "Singletons/Weather.qml")
            (root / "Singletons/qmldir").write_text(
                "singleton Weather Weather.qml\nsingleton Flags Flags.qml\n")
            (root / "Singletons/Flags.qml").write_text(
                'pragma Singleton\nimport QtQuick\nQtObject { property string weatherCity: "" }\n')
            curl = root / "bin/curl"
            curl.write_text("""#!/bin/sh
echo call >> "$HOME/calls"
case "$*" in
  *name=Missing*) printf '%s' '{"generationtime_ms":0.1}';;
  *name=Offline*) exit 7;;
  *name=Malformed*) printf '%s' '{"results":[{}]}';;
  *name=Slow*) sleep 0.2; printf '%s' '{"results":[{"name":"Old","latitude":1,"longitude":1}]}';;
  *name=Valid*) printf '%s' '{"results":[{"name":"New","latitude":2,"longitude":1}]}';;
  *latitude=2*)
    if test -f "$HOME/fetched"; then exit 7; fi
    touch "$HOME/fetched"
    printf '%s' '{"current":{"temperature_2m":6,"weather_code":0,"is_day":1,"relative_humidity_2m":null}}';;
  *) exit 99;;
esac
""")
            curl.chmod(0o700)
            (root / "shell.qml").write_text("""import QtQuick
import Quickshell
import "Singletons"
ShellRoot {
    property int step: 0

    Timer {
        interval: 25
        running: true
        repeat: true
        onTriggered: {
            if (step === 0 && Weather.phase === "unconfigured") {
                step++;
                Flags.weatherCity = "Missing";
            } else if (step === 1 && Weather.phase === "notFound") {
                step++;
                Flags.weatherCity = "Offline";
            } else if (step === 2 && Weather.phase === "offline") {
                step++;
                Flags.weatherCity = "Malformed";
            } else if (step === 3 && Weather.phase === "offline") {
                step++;
                Flags.weatherCity = "Slow";
            } else if (step === 4 && Weather.phase === "locating") {
                step++;
                Flags.weatherCity = "Valid";
            } else if (step === 5 && Weather.phase === "ready") {
                if (Weather.city !== "New" || Weather.tempNow !== 6 || Weather.humidity !== -1)
                    throw new Error("forecast or missing measurement misrepresented");
                Weather.clock = Weather.lastUpdated + 2 * Weather.refreshInterval;
                if (!Weather.stale)
                    throw new Error("old forecast should be marked stale before a retry");
                step++;
                Weather.retry();
            } else if (step === 6 && Weather.phase === "offline") {
                if (!Weather.ready || !Weather.stale || Weather.tempNow !== 6)
                    throw new Error("last forecast should be retained and stale");
                step++;
                Flags.weatherCity = "";
            } else if (step === 7 && Weather.phase === "unconfigured" && !Weather.ready
                       && Weather.city === "" && Weather.daily.length === 0) {
                console.log("W1_WEATHER_PASS");
                Qt.quit();
            }
        }
    }
}
""")
            env = {"HOME": name, "PATH": f"{root / 'bin'}:{os.environ['PATH']}",
                   "XDG_RUNTIME_DIR": str(root / "run"), "QT_QPA_PLATFORM": "offscreen",
                   "GSETTINGS_BACKEND": "memory",
                   "DBUS_SYSTEM_BUS_ADDRESS": f"unix:path={root / 'no-system-bus'}"}
            for key in ("XDG_CONFIG_HOME", "XDG_DATA_HOME", "XDG_STATE_HOME", "XDG_CACHE_HOME"):
                directory = root / key.lower()
                directory.mkdir(mode=0o700)
                env[key] = str(directory)
            result = subprocess.run(["dbus-run-session", "--", "qs", "--path", name], env=env, text=True,
                                    capture_output=True, timeout=8)
            log = result.stdout + result.stderr
            self.assertEqual(result.returncode, 0, log)
            self.assertIn("W1_WEATHER_PASS", log)
            self.assertEqual((root / "calls").read_text().splitlines(), ["call"] * 7)


if __name__ == "__main__":
    unittest.main()
