"""Isolated unit, fixture, lint, and offscreen QML tests for DEVICE/HEALTH/PASEO.

Zero live changes:
- Uses fake Gio volume/drive/mount objects (no real mount, open, or eject).
- Mocks subprocess.run for Paseo CLI (no real CLI execution).
- Runs qmllint and qmltestrunner in temporary directories with temporary HOME /
  XDG dirs and GSETTINGS_BACKEND=memory.
"""

from __future__ import annotations

import importlib.util
import json
import os
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path
from types import SimpleNamespace
from unittest import mock

REPO = Path(__file__).resolve().parents[2]
SPARROW = REPO / "quickshell" / "sparrow"
SCRIPTS = SPARROW / "scripts"
SINGLETONS = SPARROW / "Singletons"
QMLLINT = Path("/usr/lib/qt6/bin/qmllint")
QMLTESTRUNNER = Path("/usr/lib/qt6/bin/qmltestrunner")


def _load_script(name: str, filename: str):
    spec = importlib.util.spec_from_file_location(name, SCRIPTS / filename)
    assert spec and spec.loader
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


removable_mod = _load_script("removable_media", "removable-media.py")
paseo_mod = _load_script("paseo_status", "paseo-status.py")


class _FakeRoot:
    def __init__(self, path: str, total: int = 0, free: int = 0) -> None:
        self._path = path
        self._total = total
        self._free = free

    def get_path(self) -> str:
        return self._path

    def query_filesystem_info(self, _attrs: str, _cancellable):
        return SimpleNamespace(
            get_attribute_uint64=lambda key: self._total if key == "filesystem::size" else self._free
        )


class _FakeMount:
    def __init__(
        self,
        path: str,
        *,
        can_eject: bool = True,
        can_unmount: bool = True,
        total: int = 16_000_000_000,
        free: int = 8_000_000_000,
        error: Exception | None = None,
    ) -> None:
        self._root = _FakeRoot(path, total, free)
        self._can_eject = can_eject
        self._can_unmount = can_unmount
        self._error = error
        self.flags_seen = []

    def get_root(self):
        return self._root

    def can_eject(self) -> bool:
        return self._can_eject

    def can_unmount(self) -> bool:
        return self._can_unmount

    def eject_with_operation(self, flags, _op, _cancel, cb):
        self.flags_seen.append(flags)
        cb(self, self)

    def eject_with_operation_finish(self, _res):
        if self._error:
            raise self._error
        return True

    def unmount_with_operation(self, flags, _op, _cancel, cb):
        self.flags_seen.append(flags)
        cb(self, self)

    def unmount_with_operation_finish(self, _res):
        if self._error:
            raise self._error
        return True


class _FakeDrive:
    def __init__(self, removable: bool = True, media_removable: bool = False, can_eject: bool = True) -> None:
        self._removable = removable
        self._media_removable = media_removable
        self._can_eject = can_eject

    def is_removable(self) -> bool:
        return self._removable

    def is_media_removable(self) -> bool:
        return self._media_removable

    def can_eject(self) -> bool:
        return self._can_eject


class _FakeVolume:
    def __init__(
        self,
        name: str,
        *,
        uuid: str = "UUID-1234",
        device: str = "/dev/sdb1",
        drive: _FakeDrive | None = None,
        mount: _FakeMount | None = None,
        can_mount: bool = True,
        can_eject: bool = True,
    ) -> None:
        self._name = name
        self._uuid = uuid
        self._device = device
        self._drive = drive if drive is not None else _FakeDrive()
        self._mount = mount
        self._can_mount = can_mount
        self._can_eject = can_eject

    def get_name(self) -> str:
        return self._name

    def get_drive(self):
        return self._drive

    def get_mount(self):
        return self._mount

    def can_mount(self) -> bool:
        return self._can_mount

    def can_eject(self) -> bool:
        return self._can_eject

    def get_identifier(self, kind: str) -> str:
        if kind == "uuid":
            return self._uuid
        if kind == "unix-device":
            return self._device
        return ""


class _FakeGio:
    MountUnmountFlags = SimpleNamespace(NONE=0, FORCE=1)
    MountMountFlags = SimpleNamespace(NONE=0)
    MountOperation = SimpleNamespace(new=lambda: object())

    def __init__(self, volumes):
        self._volumes = volumes
        self.VolumeMonitor = SimpleNamespace(
            get=lambda: SimpleNamespace(get_volumes=lambda: self._volumes)
        )


class TestRemovableMediaScript(unittest.TestCase):
    def test_is_removable_volume_filters_internal_and_loop(self) -> None:
        self.assertTrue(
            removable_mod.is_removable_volume(
                drive_is_removable=True,
                drive_is_media_removable=False,
                can_eject=True,
                device="/dev/sdb1",
                mount_path="/run/media/user/USB",
            )
        )
        self.assertFalse(
            removable_mod.is_removable_volume(
                drive_is_removable=False,
                drive_is_media_removable=False,
                can_eject=False,
                device="/dev/nvme0n1p2",
                mount_path="/",
            )
        )
        self.assertFalse(
            removable_mod.is_removable_volume(
                drive_is_removable=True,
                drive_is_media_removable=False,
                can_eject=True,
                device="/dev/loop0",
                mount_path="/run/media/user/iso",
            )
        )
        self.assertFalse(
            removable_mod.is_removable_volume(
                drive_is_removable=True,
                drive_is_media_removable=False,
                can_eject=True,
                device="/dev/sda1",
                mount_path="/home",
            )
        )

    def test_list_excludes_internal_and_reports_space(self) -> None:
        usb_mount = _FakeMount("/run/media/test/THUMB", total=32_000_000_000, free=12_000_000_000)
        usb = _FakeVolume("THUMB", uuid="USB-1", device="/dev/sdb1", mount=usb_mount)
        internal = _FakeVolume(
            "Root",
            uuid="NVME-1",
            device="/dev/nvme0n1p2",
            drive=_FakeDrive(removable=False, media_removable=False, can_eject=False),
            mount=_FakeMount("/", can_eject=False, can_unmount=False),
            can_eject=False,
        )
        gio = _FakeGio([internal, usb])
        res = removable_mod.cmd_list(gio)
        self.assertTrue(res["ok"])
        self.assertEqual(len(res["drives"]), 1)
        d = res["drives"][0]
        self.assertEqual(d["label"], "THUMB")
        self.assertTrue(d["mounted"])
        self.assertEqual(d["totalBytes"], 32_000_000_000)
        self.assertEqual(d["freeBytes"], 12_000_000_000)

    def test_eject_never_uses_force_and_maps_busy_error(self) -> None:
        usb_mount = _FakeMount(
            "/run/media/test/BUSY",
            error=RuntimeError("umount: target is busy"),
        )
        usb = _FakeVolume("BUSY", uuid="USB-BUSY", device="/dev/sdc1", mount=usb_mount)
        gio = _FakeGio([usb])
        drive_id = removable_mod.cmd_list(gio)["drives"][0]["id"]

        with mock.patch.object(
            removable_mod,
            "_run_gio_async",
            side_effect=lambda start, finish: start(lambda src, res: finish(src, res)),
        ):
            res = removable_mod.cmd_eject(gio, drive_id)
        self.assertFalse(res["ok"])
        self.assertTrue(res["busy"])
        self.assertEqual(res["error"], removable_mod.BUSY_MESSAGE)
        self.assertEqual(usb_mount.flags_seen, [0])

    def test_unfinished_eject_is_never_reported_as_safe(self) -> None:
        try:
            import gi  # noqa: F401
        except ImportError:
            self.skipTest("PyGObject unavailable")
        usb_mount = _FakeMount("/run/media/test/SLOW")
        usb_mount.eject_with_operation = lambda *args: None  # never calls back
        gio = _FakeGio([_FakeVolume("SLOW", uuid="USB-S", device="/dev/sde1", mount=usb_mount)])
        drive_id = removable_mod.cmd_list(gio)["drives"][0]["id"]
        with mock.patch.object(removable_mod, "ACTION_TIMEOUT_S", 1):
            res = removable_mod.cmd_eject(gio, drive_id)
        self.assertFalse(res["ok"])
        self.assertEqual(res["error"], removable_mod.STILL_WORKING)

    def test_eject_dry_run_and_open_unmounted(self) -> None:
        usb = _FakeVolume("UNMOUNTED", uuid="USB-2", device="/dev/sdd1", mount=None)
        gio = _FakeGio([usb])
        drive_id = removable_mod.cmd_list(gio)["drives"][0]["id"]

        dry = removable_mod.cmd_eject(gio, drive_id, dry_run=True)
        self.assertTrue(dry["ok"])
        self.assertTrue(dry["dryRun"])

        opened = removable_mod.cmd_open(gio, drive_id, dry_run=True)
        self.assertFalse(opened["ok"])
        self.assertEqual(opened["error"], "Drive is not mounted")


class TestPaseoStatusScript(unittest.TestCase):
    def test_extracts_json_after_noisy_logs_and_strips_fields(self) -> None:
        noisy = (
            "[linux-sandbox] enabled: user namespaces available\n"
            "00:31:07.138 › [desktop] app startup { version: '0.22.3' }\n"
            '[{"id":"secret-id","name":"Private Project","cwd":"/home/alice/secret","status":"running"},'
            ' {"id":"id-2","prompt":"secret prompt","status":"waiting"},'
            ' {"id":"id-3","status":"needs_input"},'
            ' {"id":"id-4","status":"idle"}]\n'
        )
        payload = paseo_mod.extract_json_payload(noisy)
        self.assertEqual(paseo_mod.summarize_agents(payload), (1, 2, 1))

    def test_run_paseo_status_handles_absent_timeout_failure_and_ok(self) -> None:
        with mock.patch.object(paseo_mod.shutil, "which", return_value=None):
            absent = paseo_mod.run_paseo_status()
        self.assertEqual(
            absent,
            {"available": False, "ok": False, "running": 0, "waiting": 0, "idle": 0, "error": "cli_absent"},
        )

        with mock.patch.object(paseo_mod.shutil, "which", return_value="/bin/paseo"), mock.patch.object(
            paseo_mod.subprocess,
            "run",
            side_effect=subprocess.TimeoutExpired(cmd="paseo", timeout=5),
        ):
            timed_out = paseo_mod.run_paseo_status(timeout_seconds=5)
        self.assertEqual(timed_out["error"], "timeout")
        self.assertFalse(timed_out["ok"])

        with mock.patch.object(paseo_mod.shutil, "which", return_value="/bin/paseo"), mock.patch.object(
            paseo_mod.subprocess,
            "run",
            return_value=SimpleNamespace(returncode=1, stdout="", stderr="/secret/path failure"),
        ):
            failed = paseo_mod.run_paseo_status()
        self.assertEqual(failed["error"], "cli_failed")
        self.assertNotIn("secret", json.dumps(failed))

        sample_stdout = (
            "00:31:07 › startup noise\n"
            '{"agents":[{"name":"leak","path":"/home/secret","status":"working"},'
            '{"title":"leak2","state":"awaiting_approval"}]}\n'
        )
        with mock.patch.object(paseo_mod.shutil, "which", return_value="/bin/paseo"), mock.patch.object(
            paseo_mod.subprocess,
            "run",
            return_value=SimpleNamespace(returncode=0, stdout=sample_stdout, stderr=""),
        ):
            ok = paseo_mod.run_paseo_status()
        self.assertEqual(
            ok,
            {"available": True, "ok": True, "running": 1, "waiting": 1, "idle": 0, "error": ""},
        )
        self.assertNotIn("leak", json.dumps(ok))
        self.assertNotIn("/home/secret", json.dumps(ok))


STUB_THEME = """\
pragma Singleton
import QtQuick
QtObject {
    readonly property string font: "Sans"
    readonly property color primaryText: "#f4ddd4"
    readonly property color secondaryText: "#d8bdb3"
    readonly property color mutedText: "#9c8f80"
    readonly property color sectionText: "#d8bdb3"
    readonly property color accentText: "#f5bd6f"
    readonly property color accentFill: "#f5bd6f"
    readonly property color accentFillInk: "#482900"
    readonly property color accentContainer: "#633f00"
    readonly property color accentContainerInk: "#ffddb3"
    readonly property color danger: "#ffb4ab"
    readonly property color focusRing: "#f5bd6f"
    readonly property color iconDim: "#cdbfb4"
    readonly property color cardTop: "#302921"
    readonly property color tileBg: "#18120b"
    readonly property color frameBg: "#251f17"
    readonly property color frameBorder: "#4f4539"
    readonly property color border: "#4f4539"
    readonly property color hair: "#22f4ddd4"
    readonly property color hairSoft: "#14f4ddd4"
    readonly property real settingsRowRadius: 9
    function px(base, s, floor) { return Math.max(floor, Math.round(base * s * 2) / 2); }
}
"""

STUB_MOTION = """\
pragma Singleton
import QtQuick
QtObject {
    readonly property int fast: 0
    readonly property real rSmall: 7
    readonly property real rTile: 13
}
"""

STUB_NIRI = """\
pragma Singleton
import QtQuick
QtObject {
    property var outputs: [{ name: "DP-1" }]
    property string lastFocusedEntry: ""
    property string lastFocusedApp: ""
    function focusApplicationWindow(entry, appName) {
        lastFocusedEntry = entry;
        lastFocusedApp = appName;
        return true;
    }
}
"""

STUB_DEVICES = """\
pragma Singleton
import QtQuick
QtObject {
    property bool ddcutilAvailable: true
    property var ddcMonitors: [{ bus: "1" }]
    property int refreshCount: 0
    function refreshDdcMonitors() { refreshCount++; }
}
"""

STUB_WEATHER = """\
pragma Singleton
import QtQuick
QtObject {
    property bool configured: true
    property bool ready: false
    property bool stale: true
    property string phase: "offline"
    property int fetchCount: 0
    function fetchWeather() { fetchCount++; }
}
"""

STUB_SCREENREC = """\
pragma Singleton
import QtQuick
QtObject {
    property bool recording: false
    property bool externalRecording: false
}
"""

STUB_DYN = """\
pragma Singleton
import QtQuick
QtObject {
    property string resolvedMode: "dark"
    property string themeSource: "dynamic"
}
"""

STUB_QMLLDIR = """\
singleton Theme Theme.qml
singleton Motion Motion.qml
singleton Niri 1.0 Niri.qml
singleton Devices Devices.qml
singleton Weather Weather.qml
singleton ScreenRec ScreenRec.qml
singleton Dyn Dyn.qml
singleton RemovableMedia RemovableMedia.qml
singleton PaseoStatus PaseoStatus.qml
singleton Health Health.qml
"""

STUB_QUICKSHELL_DIR = """\
module Quickshell
singleton Quickshell 1.0 Quickshell.qml
Singleton 1.0 Singleton.qml
"""

STUB_QUICKSHELL_SINGLETON = """\
import QtQuick
QtObject {
    default property list<QtObject> data
}
"""

STUB_QUICKSHELL_OBJ = """\
pragma Singleton
import QtQuick
QtObject {
    property string clipboardText: ""
    function shellPath(p) { return p; }
}
"""

STUB_QUICKSHELL_IO_DIR = """\
module Quickshell.Io
Process 1.0 Process.qml
StdioCollector 1.0 StdioCollector.qml
"""

STUB_PROCESS = """\
import QtQuick
QtObject {
    property var command: []
    property bool running: false
    property QtObject stdout: null
}
"""

STUB_STDIO = """\
import QtQuick
QtObject {
    property string text: ""
    signal streamFinished()
}
"""

TEST_QML = """\
import QtQuick
import QtTest
import "Singletons"

TestCase {
    name: "DeviceHealthPaseo"

    function init() {
        RemovableMedia.monitoring = false;
        RemovableMedia.initialized = false;
        RemovableMedia.drives = [];
        RemovableMedia.knownMountedIds = ({});
        RemovableMedia.activeDriveId = "";
        RemovableMedia.toastVisible = false;
        RemovableMedia.busy = false;
        RemovableMedia.lastError = "";
        RemovableMedia.available = true;

        PaseoStatus.enabled = false;
        PaseoStatus.available = false;
        PaseoStatus.ok = false;
        PaseoStatus.running = 0;
        PaseoStatus.waiting = 0;
        PaseoStatus.idle = 0;
        PaseoStatus.error = "";
    }

    function test_removable_media_baseline_and_new_mount_and_busy() {
        RemovableMedia.applyListPayload(JSON.stringify({
            ok: true,
            drives: [{ id: "d1", label: "USB1", mounted: true, canEject: true, totalBytes: 10737418240, freeBytes: 5368709120 }]
        }));
        verify(RemovableMedia.initialized);
        compare(RemovableMedia.mountedCount, 1);
        // Baseline scan must not spam a popup on shell startup.
        verify(!RemovableMedia.toastVisible);
        verify(RemovableMedia.activityItem !== null);

        RemovableMedia.applyListPayload(JSON.stringify({
            ok: true,
            drives: [
                { id: "d1", label: "USB1", mounted: true, canEject: true, totalBytes: 10737418240, freeBytes: 5368709120 },
                { id: "d2", label: "BACKUP", mounted: true, canEject: true, totalBytes: 21474836480, freeBytes: 10737418240 }
            ]
        }));
        verify(RemovableMedia.toastVisible);
        compare(RemovableMedia.activeDriveId, "d2");

        RemovableMedia.applyActionPayload(JSON.stringify({
            ok: false, action: "eject", id: "d2", busy: true, error: "Drive in use — finish file transfer"
        }));
        verify(RemovableMedia.busy);
        verify(RemovableMedia.toastVisible);
        compare(RemovableMedia.lastError, "Drive in use — finish file transfer");
    }

    function test_paseo_disabled_by_default_and_counts_only_focus() {
        verify(!PaseoStatus.enabled);
        verify(!PaseoStatus.hasBadge);
        compare(PaseoStatus.activityItem, null);

        PaseoStatus.enabled = true;
        PaseoStatus.applyPayload(JSON.stringify({
            available: true, ok: true, running: 2, waiting: 1, idle: 3, error: ""
        }));
        verify(PaseoStatus.hasBadge);
        compare(PaseoStatus.activeCount, 3);
        compare(PaseoStatus.badgeLabel, "3");
        compare(PaseoStatus.summary.indexOf("1 waiting · 2 running"), 0);
        verify(PaseoStatus.focusApp());
        compare(Niri.lastFocusedEntry, "paseo");
        compare(Niri.lastFocusedApp, "Paseo");

        PaseoStatus.enabled = false;
        verify(!PaseoStatus.hasBadge);
    }

    function test_health_allowlisted_report_and_retry() {
        Health.buildId = "042c13d";
        Health.driftLabel = "Clean";
        verify(Health.hasIssues);
        compare(Health.issueCount, 1);

        const report = Health.buildAllowlistedReport();
        verify(report.indexOf("042c13d") >= 0);
        verify(report.indexOf("weather: degraded (Stale)") >= 0);
        verify(report.indexOf("/home/") < 0);
        verify(report.indexOf("SSID") < 0);

        verify(Health.retry("ddc"));
        compare(Devices.refreshCount, 1);
        verify(Health.retry("weather"));
        compare(Weather.fetchCount, 1);
    }
}
"""


class TestQmlLaneAndLint(unittest.TestCase):
    def test_qmllint_and_offscreen_runtime(self) -> None:
        self.assertTrue(QMLLINT.exists(), f"Missing {QMLLINT}")
        self.assertTrue(QMLTESTRUNNER.exists(), f"Missing {QMLTESTRUNNER}")

        with tempfile.TemporaryDirectory(prefix="sparrow-dhp-") as tmp:
            root = Path(tmp)
            sing = root / "Singletons"
            sing.mkdir()
            imports_dir = root / "imports"
            qs_dir = imports_dir / "Quickshell"
            qs_io_dir = qs_dir / "Io"
            qs_io_dir.mkdir(parents=True)
            fake_home = root / "home"
            fake_home.mkdir()

            # Copy our new lane files into the isolated sandbox.
            for name in ("RemovableMedia.qml", "PaseoStatus.qml", "Health.qml"):
                shutil.copy2(SINGLETONS / name, sing / name)
            for name in ("StorageToast.qml", "HealthSurface.qml", "AgentSurface.qml"):
                shutil.copy2(SPARROW / name, root / name)

            (root / "PillSurface.qml").write_text("import QtQuick\nItem { property real s: 1; property real mTop: 0; property real mLeft: 0; property real mRight: 0; property real mBottom: 0; width: 392 }\n", encoding="utf-8")
            shutil.copy2(SPARROW / "GlyphIcon.qml", root / "GlyphIcon.qml")

            (sing / "Theme.qml").write_text(STUB_THEME, encoding="utf-8")
            (sing / "Motion.qml").write_text(STUB_MOTION, encoding="utf-8")
            (sing / "Niri.qml").write_text(STUB_NIRI, encoding="utf-8")
            (sing / "Devices.qml").write_text(STUB_DEVICES, encoding="utf-8")
            (sing / "Weather.qml").write_text(STUB_WEATHER, encoding="utf-8")
            (sing / "ScreenRec.qml").write_text(STUB_SCREENREC, encoding="utf-8")
            (sing / "Dyn.qml").write_text(STUB_DYN, encoding="utf-8")
            (sing / "qmldir").write_text(STUB_QMLLDIR, encoding="utf-8")

            (qs_dir / "qmldir").write_text(STUB_QUICKSHELL_DIR, encoding="utf-8")
            (qs_dir / "Singleton.qml").write_text(STUB_QUICKSHELL_SINGLETON, encoding="utf-8")
            (qs_dir / "Quickshell.qml").write_text(STUB_QUICKSHELL_OBJ, encoding="utf-8")
            (qs_io_dir / "qmldir").write_text(STUB_QUICKSHELL_IO_DIR, encoding="utf-8")
            (qs_io_dir / "Process.qml").write_text(STUB_PROCESS, encoding="utf-8")
            (qs_io_dir / "StdioCollector.qml").write_text(STUB_STDIO, encoding="utf-8")

            test_file = root / "tst_dhp.qml"
            test_file.write_text(TEST_QML, encoding="utf-8")

            # Run Qt 6 qmllint on all 6 new QML files.
            lint_targets = [
                sing / "RemovableMedia.qml",
                sing / "PaseoStatus.qml",
                sing / "Health.qml",
                root / "StorageToast.qml",
                root / "HealthSurface.qml",
                root / "AgentSurface.qml",
            ]
            lint_proc = subprocess.run(
                [str(QMLLINT), "-I", str(imports_dir), "-I", str(root), *(str(p) for p in lint_targets)],
                capture_output=True,
                text=True,
                check=False,
            )
            self.assertEqual(lint_proc.returncode, 0, lint_proc.stdout + lint_proc.stderr)

            # Run offscreen qmltestrunner under private env (no host D-Bus/XDG).
            runtime_dir = root / "runtime"
            runtime_dir.mkdir(mode=0o700)
            env = os.environ.copy()
            env["QT_QPA_PLATFORM"] = "offscreen"
            env["GSETTINGS_BACKEND"] = "memory"
            env["HOME"] = str(fake_home)
            env["XDG_CONFIG_HOME"] = str(fake_home / ".config")
            env["XDG_CACHE_HOME"] = str(fake_home / ".cache")
            env["XDG_STATE_HOME"] = str(fake_home / ".local" / "state")
            env["XDG_RUNTIME_DIR"] = str(runtime_dir)
            env["QML2_IMPORT_PATH"] = str(imports_dir)
            cmd = [str(QMLTESTRUNNER), "-import", str(imports_dir), "-input", str(test_file)]
            if shutil.which("dbus-run-session"):
                cmd = ["dbus-run-session", "--", *cmd]
            run_proc = subprocess.run(cmd, capture_output=True, text=True, env=env, check=False)
            self.assertEqual(run_proc.returncode, 0, run_proc.stdout + run_proc.stderr)
            self.assertIn("0 failed", run_proc.stdout + run_proc.stderr)


if __name__ == "__main__":
    unittest.main()
