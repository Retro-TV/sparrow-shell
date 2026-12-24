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
        self.actions_seen = []

    def get_root(self):
        return self._root

    def can_eject(self) -> bool:
        return self._can_eject

    def can_unmount(self) -> bool:
        return self._can_unmount

    def eject_with_operation(self, flags, _op, _cancel, cb):
        self.actions_seen.append("eject")
        self.flags_seen.append(flags)
        cb(self, self)

    def eject_with_operation_finish(self, _res):
        if self._error:
            raise self._error
        return True

    def unmount_with_operation(self, flags, _op, _cancel, cb):
        self.actions_seen.append("unmount")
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

    def eject_with_operation(self, flags, _op, _cancel, cb):
        cb(self, self)

    def eject_with_operation_finish(self, _res):
        return True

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

    def test_external_ssd_filesystem_detected_unmounted(self) -> None:
        ssd = _FakeDrive(removable=True, media_removable=False, can_eject=False)
        volumes = [_FakeVolume("Partition " + str(i), uuid="SSD-" + str(i),
                     device="/dev/sda" + str(i), drive=ssd, can_eject=False)
                   for i in range(2, 5)]
        gio = _FakeGio(volumes)
        result = removable_mod.cmd_list(gio)
        self.assertEqual(len(result["drives"]), 3)
        for entry in result["drives"]:
            self.assertFalse(entry["mounted"])
            self.assertTrue(entry["canMount"])
            self.assertFalse(entry["canEject"])
            self.assertTrue(removable_mod.cmd_mount(gio, entry["id"], dry_run=True)["dryRun"])
            self.assertFalse(removable_mod.cmd_eject(gio, entry["id"], dry_run=True)["ok"])

    def test_external_ssd_mount_is_labelled_unmount_not_eject(self) -> None:
        mount = _FakeMount("/run/media/test/SSD", can_eject=False, can_unmount=True)
        ssd = _FakeDrive(removable=True, media_removable=False, can_eject=False)
        gio = _FakeGio([_FakeVolume("SSD", drive=ssd, mount=mount, can_eject=False)])
        entry = removable_mod.cmd_list(gio)["drives"][0]
        self.assertFalse(entry["canEject"])
        self.assertTrue(entry["canUnmount"])
        with mock.patch.object(removable_mod, "_run_gio_async",
             side_effect=lambda start, finish: start(lambda src, res: finish(src, res))):
            self.assertTrue(removable_mod.cmd_unmount(gio, entry["id"])["ok"])
        self.assertEqual(mount.flags_seen, [0])
        self.assertEqual(mount.actions_seen, ["unmount"])

    def test_removal_actions_cannot_substitute_after_capability_change(self) -> None:
        mount = _FakeMount("/run/media/test/SSD", can_eject=False, can_unmount=True)
        ssd = _FakeDrive(removable=True, media_removable=False, can_eject=False)
        vol = _FakeVolume("SSD", drive=ssd, mount=mount, can_eject=False)
        gio = _FakeGio([vol])
        target = removable_mod.cmd_list(gio)["drives"][0]["id"]
        # The UI formerly offered Unmount. Now only Eject is available.
        mount._can_unmount = False
        mount._can_eject = True
        with mock.patch.object(removable_mod, "_run_gio_async",
             side_effect=lambda start, finish: start(lambda src, res: finish(src, res))):
            stale = removable_mod.cmd_unmount(gio, target)
            self.assertFalse(stale["ok"])
            self.assertTrue(stale["refresh"])
            self.assertEqual(mount.actions_seen, [])
            self.assertTrue(removable_mod.cmd_eject(gio, target)["ok"])
            self.assertEqual(mount.actions_seen, ["eject"])
            mount._can_unmount = True
            mount._can_eject = False
            stale = removable_mod.cmd_eject(gio, target)
            self.assertFalse(stale["ok"])
            self.assertTrue(stale["refresh"])
            self.assertEqual(mount.actions_seen, ["eject"])
            # Even with both capabilities, unmount never ejects.
            mount._can_eject = True
            self.assertTrue(removable_mod.cmd_unmount(gio, target)["ok"])
            self.assertEqual(mount.actions_seen, ["eject", "unmount"])
            self.assertEqual(mount.flags_seen, [0, 0])

    def test_unmount_busy_never_uses_force(self) -> None:
        mount = _FakeMount("/run/media/test/SSD", can_eject=True, can_unmount=True,
                           error=RuntimeError("target busy"))
        gio = _FakeGio([_FakeVolume("SSD", mount=mount)])
        target = removable_mod.cmd_list(gio)["drives"][0]["id"]
        with mock.patch.object(removable_mod, "_run_gio_async",
             side_effect=lambda start, finish: start(lambda src, res: finish(src, res))):
            result = removable_mod.cmd_unmount(gio, target)
        self.assertFalse(result["ok"])
        self.assertTrue(result["busy"])
        self.assertEqual(mount.actions_seen, ["unmount"])
        self.assertEqual(mount.flags_seen, [0])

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
    AGENTS = [
        {"id": "a-run", "name": "Runner", "status": "running", "provider": "claude/opus",
         "cwd": "/home/alice/secret", "archivedAt": None},
        {"id": "a-idle", "name": "Idle", "status": "idle", "provider": "codex/x"},
        {"id": "a-odd", "name": "Odd", "status": "hibernating", "provider": "codex/x"},
        {"id": "a-closed", "name": "Closed", "status": "closed"},
        {"id": "a-old", "name": "Old", "status": "idle", "archivedAt": "2026-01-01T00:00:00Z"},
    ] + [{"id": f"closed-{i}", "status": "closed"} for i in range(18)]
    PERMITS = [
        {"id": "req-1", "agentId": "a-idle", "name": "Bash", "description": "ls /tmp"},
        {"id": "req-long", "agentId": "a-run", "name": "Bash", "description": "x" * 500},
        {"id": "req-closed", "agentId": "a-closed", "name": "Bash", "description": "ls"},
    ]

    def setUp(self) -> None:
        self.calls = []
        self.permits = [dict(p) for p in self.PERMITS]
        self.replies = {
            "ls": self.AGENTS,
            "permit ls": self.permits,
            "usage ls": [{"sourceLabel": "Claude", "account": {"label": "me@example.com"},
                          "successfulAt": "2026-01-01T00:00:00Z",
                          "report": {"status": "available", "planLabel": "Pro",
                                     "observedAt": "2025-12-31T23:59:30Z", "windows": [
                              {"label": "Weekly", "usedPct": 5.4, "durationSeconds": 604800,
                               "resetsAt": "2026-01-08T00:00:00Z", "runsOutAt": "2026-01-07T18:00:00Z"}]}}],
            "status": {"hostname": "box", "logPath": "/home/alice/log"},
            "agent open": {"agentId": "a-idle", "status": "opened"},
        }

        def fake_run(cli, args, timeout):
            self.calls.append(args)
            key = " ".join(args[:2]) if args[0] in ("permit", "usage", "host", "agent") else args[0]
            reply = self.replies.get(key, {})
            if isinstance(reply, Exception):
                raise reply
            return reply

        for patcher in (mock.patch.object(paseo_mod, "find_cli", return_value="/fake/paseo"),
                        mock.patch.object(paseo_mod, "run_cli", side_effect=fake_run)):
            patcher.start()
            self.addCleanup(patcher.stop)

    def mutations(self):
        return [c for c in self.calls if c[0] == "stop" or c[:2] in (["permit", "allow"], ["permit", "deny"])]

    def test_counts_exclude_closed_keep_unknown_and_carry_no_identifiers(self) -> None:
        result = paseo_mod.snapshot()
        self.assertEqual(
            (result["running"], result["waiting"], result["idle"], result["unknown"]), (0, 2, 0, 1))
        for secret in ("a-run", "Runner", "secret", "ls /tmp"):
            self.assertNotIn(secret, json.dumps(result))
        self.assertEqual(self.mutations(), [])

    def test_detail_is_allowlisted_and_contains_no_approval_controls(self) -> None:
        result = paseo_mod.snapshot(detail=True)
        self.assertEqual([a["id"] for a in result["agents"]], ["a-run", "a-idle", "a-odd"])
        self.assertEqual(result["agents"][2]["status"], "hibernating")
        self.assertEqual([p["requestId"] for p in result["permissions"]], ["req-1", "req-long"])
        self.assertNotIn("canApprove", json.dumps(result))
        quota = result["usage"][0]
        self.assertEqual(quota["forecastAt"], "2025-12-31T23:59:30Z")
        self.assertEqual(quota["windows"][0], {
            "label": "Weekly", "usedPct": 5, "paceUsedPct": 5.4, "durationSeconds": 604800,
            "resetsAt": "2026-01-08T00:00:00Z", "runsOutAt": "2026-01-07T18:00:00Z",
        })
        self.assertIn(["usage", "ls"], self.calls)
        self.assertFalse(any("--refresh" in c for c in self.calls))
        for secret in ("alice", "example.com", "ls /tmp"):
            self.assertNotIn(secret, json.dumps(result))

    def test_quota_remaining_fallback_keeps_explicit_usage(self) -> None:
        report = {"status": "available", "windows": [
            {"label": "Weekly", "usedPct": None, "remainingPct": 24.5},
            {"label": "Session", "usedPct": 0, "remainingPct": 1},
            {"label": "Unknown", "remainingPct": 101},
        ]}
        windows = paseo_mod.shape_usage([{"report": report}])[0]["windows"]
        by_label = {w["label"]: w for w in windows}
        self.assertEqual(by_label["Weekly"]["paceUsedPct"], 75.5)
        self.assertEqual(by_label["Session"]["paceUsedPct"], 0)
        self.assertIsNone(by_label["Unknown"]["paceUsedPct"])

    def test_usage_refresh_is_one_explicit_read(self) -> None:
        paseo_mod.snapshot(detail=True)
        self.assertNotIn(["usage", "ls", "--refresh"], self.calls)
        self.calls.clear()
        result = paseo_mod.refresh_usage()
        self.assertEqual(self.calls, [["usage", "ls", "--refresh"]])
        self.assertEqual(result["usage"][0]["source"], "Claude")
        self.assertNotIn("example.com", json.dumps(result))
        self.replies["usage ls"] = paseo_mod.PaseoError("timeout")
        self.assertEqual(paseo_mod.refresh_usage(), {"ok": False, "error": "timeout"})

    def test_remote_counts_merge_once_without_remote_details_or_usage(self) -> None:
        remote = {"running": 3, "waiting": 1, "remoteHosts": 2, "partial": True}
        with mock.patch.object(paseo_mod, "remote_activity", return_value=remote) as read:
            result = paseo_mod.snapshot(detail=True)
        read.assert_called_once_with("/fake/paseo", self.replies["status"],
                                     local_jobs=[("a-run", "waiting"), ("a-idle", "waiting")], local_only=False)
        self.assertEqual((result["running"], result["waiting"]), (3, 3))
        self.assertEqual((result["remoteHosts"], result["partial"]), (2, True))
        self.assertEqual((result["localRunning"], result["remoteRunning"], result["remotePartial"]),
                         (0, 3, True))
        self.assertEqual(len(result["agents"]), 3)
        self.assertEqual(self.calls.count(["usage", "ls"]), 1)

    def test_detail_with_empty_registry_reads_local_models_only(self) -> None:
        self.replies["host ls"] = []
        self.permits.clear()
        group = {"model": "GPT-5.5", "role": "build", "origin": "local", "state": "running",
                 "target": {"serverId": "self", "agentId": "a-run"}}
        sdk = {"activityJobs": [group], "activityJobsOmitted": 0, "activityDetailsPartial": False}
        with mock.patch.object(paseo_mod, "remote_activity", return_value=sdk) as read:
            detail = paseo_mod.snapshot(detail=True)
            count = paseo_mod.snapshot()
        read.assert_called_once_with("/fake/paseo", self.replies["status"],
                                     local_jobs=[("a-run", "running")], local_only=True)
        self.assertEqual(detail["activityJobs"], [group])
        self.assertFalse(detail["activityDetailsPartial"])
        self.assertFalse(detail["partial"])
        self.assertNotIn("activityJobs", count)

    def test_detailed_projection_accepts_configured_model_marker(self) -> None:
        group = {"model": "Sonnet 5.6 (set)", "role": "design", "origin": "local", "state": "running",
                 "target": {"serverId": "self", "agentId": "a-run"}}
        detail = {"activityJobs": [group], "activityJobsOmitted": 0, "activityDetailsPartial": True}
        self.assertEqual(paseo_mod.activity_details(detail), detail)
        for label in ("Gemini (model unknown)", "Codex (model unknown)", "Unknown model"):
            group["model"] = label
            self.assertEqual(paseo_mod.activity_details(detail), detail)

    def test_empty_cli_registry_is_local_only_without_sdk(self) -> None:
        self.replies["host ls"] = []
        with mock.patch.object(paseo_mod, "remote_activity") as read:
            result = paseo_mod.snapshot()
        read.assert_not_called()
        self.assertEqual(self.calls.count(["host", "ls"]), 1)
        self.assertEqual((result["remoteHosts"], result["partial"]), (0, False))

    def test_registry_failure_does_not_confirm_local_only(self) -> None:
        self.replies["host ls"] = paseo_mod.PaseoError("timeout")
        result = paseo_mod.snapshot()
        self.assertTrue(result["ok"])
        self.assertTrue(result["partial"])

    def test_partial_and_total_failures_are_explicit(self) -> None:
        self.replies["permit ls"] = paseo_mod.PaseoError("timeout")
        self.assertEqual(paseo_mod.snapshot()["permitsError"], "timeout")
        self.replies["ls"] = paseo_mod.PaseoError("cli_failed")
        result = paseo_mod.snapshot(detail=True)
        self.assertEqual((result["ok"], result["error"]), (False, "cli_failed"))
        self.assertNotIn("agents", result)
        with mock.patch.object(paseo_mod, "find_cli", return_value=None):
            self.assertEqual(paseo_mod.snapshot()["error"], "cli_absent")

    def test_open_rechecks_full_route_and_reports_handoff_only(self) -> None:
        self.replies["status"] = {"connectedDaemon": "reachable", "ownerEndpoint": "/private/owner.sock",
                                  "serverId": "self"}
        self.replies["agent open"] = {"agentId": "a-idle", "serverId": "peer", "status": "opened"}
        with mock.patch.object(paseo_mod, "run_sdk", return_value={"ok": False, "error": "gone"}) as sdk:
            self.assertFalse(paseo_mod.target_action("open", "a-id", 5, server="peer")["ok"])
            self.assertFalse(any(c[:2] == ["agent", "open"] for c in self.calls))
            sdk.return_value = {"ok": True}
            reply = paseo_mod.target_action("open", "a-idle", 5, server="peer")
            self.assertEqual(reply, {"ok": True, "handoff": True, "guiConfirmed": False})
            self.assertEqual(self.calls[-1], ["agent", "open", "a-idle", "--server", "peer"])
            self.assertEqual(sdk.call_args.args[2]["action"],
                             {"operation": "open", "serverId": "peer", "agentId": "a-idle"})
            self.replies["agent open"]["serverId"] = "other"
            self.assertEqual(paseo_mod.target_action("open", "a-idle", 5, server="peer")["error"],
                             "open_failed")
            self.assertFalse(paseo_mod.target_action("open", "--all", 5, server="peer")["ok"])
        self.assertEqual(self.mutations(), [])

    def test_review_redacts_untrusted_helper_fields_and_never_enables_decisions(self) -> None:
        self.replies["status"] = {"connectedDaemon": "reachable", "ownerEndpoint": "/private/owner.sock",
                                  "serverId": "self"}
        response = {"ok": True, "requestId": "req-1", "fingerprint": "a" * 64, "tool": "private-tool",
                    "detail": "private-input", "canAccept": True, "canDeny": True,
                    "moreRequests": 1, "nextRequestId": "req-2"}
        with mock.patch.object(paseo_mod, "run_sdk", return_value=response) as sdk:
            review = paseo_mod.target_action("review", "a-idle", 5, server="peer", request="req-1")
            self.assertFalse(review["canAccept"] or review["canDeny"])
            self.assertEqual((review["detail"], review["nextRequestId"]), ("", "req-2"))
            self.assertNotIn("private-", json.dumps(review))
            sdk.return_value = None
            self.assertEqual(paseo_mod.target_action("respond", "a-idle", 5, server="peer",
                                                    request="req-1", fingerprint="a" * 64,
                                                    decision="deny")["error"], "unconfirmed")
            self.assertEqual(sdk.call_count, 2)
        self.assertEqual(self.mutations(), [])

    def test_mutation_commands_are_unavailable(self) -> None:
        for action in ("approve", "deny", "stop"):
            with mock.patch("sys.stderr"), self.assertRaises(SystemExit):
                paseo_mod.main(["act", action, "--agent", "a-idle"])
        self.assertEqual(self.calls, [])


class TestPaseoHostActivity(unittest.TestCase):
    def test_missing_node_owner_socket_or_sdk_is_partial(self) -> None:
        status = {"connectedDaemon": "reachable", "ownerEndpoint": "/private/owner.sock",
                  "serverId": "local"}
        fallback = {"running": 0, "waiting": 0, "remoteHosts": 0, "partial": True}
        with mock.patch.object(paseo_mod.shutil, "which", return_value=None):
            self.assertEqual(paseo_mod.remote_activity("/fake/paseo", status), fallback)
        with mock.patch.object(paseo_mod.subprocess, "run") as run:
            self.assertEqual(paseo_mod.remote_activity("/fake/paseo", {"listen": "localhost:1"}), fallback)
            run.assert_not_called()
            run.return_value = subprocess.CompletedProcess([], 1, "", "")
            self.assertEqual(paseo_mod.remote_activity("/fake/paseo", status), fallback)
            self.assertEqual(run.call_args.kwargs["env"], {})
            self.assertEqual(json.loads(run.call_args.kwargs["input"]),
                             {"socket": "/private/owner.sock", "serverId": "local"})
            run.side_effect = subprocess.TimeoutExpired("node", 4)
            self.assertEqual(paseo_mod.remote_activity("/fake/paseo", status), fallback)
            detailed = paseo_mod.remote_activity("/fake/paseo", status, local_jobs=[("fixture", "running")])
            self.assertEqual(detailed["activityJobs"], [])
            self.assertEqual(detailed["activityJobsOmitted"], 0)
            self.assertTrue(detailed["activityDetailsPartial"])

    def test_probe_reports_only_allowlisted_diagnostics(self) -> None:
        status = {"connectedDaemon": "reachable", "ownerEndpoint": "/private/owner.sock",
                  "serverId": "local"}
        reply = {"running": 0, "waiting": 0, "remoteHosts": 0, "partial": False,
                 "diagnostic": "sdk_ready", "private": "do not emit"}
        with mock.patch.object(paseo_mod.shutil, "which", return_value="/usr/bin/node"), \
                mock.patch.object(paseo_mod.subprocess, "run") as run:
            run.return_value = subprocess.CompletedProcess([], 0, json.dumps(reply), "")
            outcome = paseo_mod.remote_activity("/fake/paseo", status, diagnostic=True)
            self.assertEqual(outcome["diagnostic"], "sdk_ready")
            self.assertNotIn("private", outcome)
            reply["diagnostic"] = "private exception"
            run.return_value.stdout = json.dumps(reply)
            self.assertEqual(paseo_mod.remote_activity("/fake/paseo", status, diagnostic=True)
                             ["diagnostic"], "helper_unavailable")

    @unittest.skipUnless(shutil.which("node"), "optional Node SDK runtime unavailable")
    def test_exact_host_agent_and_request_review_fails_closed(self) -> None:
        code = """
import assert from "node:assert/strict";
const { inspectTarget } = await import(process.argv[1]);
const request = {id: "req:1", kind: "tool", name: "Bash",
    input: {command: "secret-command"},
    actions: [{id: "allow_once", behavior: "allow"}, {id: "deny", behavior: "deny"}]};
const local = {id: "same-agent", status: "running",
    pendingPermissions: [{id: "local-req", name: "Read"}]};
const peer = {id: "same-agent", status: "running",
    pendingPermissions: [request, {id: "req-2", kind: "question", name: "secret-tool"}]};
const reads = [];
let disposed = 0;
const agentApi = (host, row) => ({ref: id => ({
    refresh: async () => { reads.push([host, id]); return {agent: row}; },
    respondToPermission: () => assert.fail("must not send a permission response"),
})});
const api = {agents: agentApi("self", local), hosts: {
    list: async () => ({self: {serverId: "self"}, hosts: [
        {serverId: "peer", enabled: true, status: "online"},
        {serverId: "peer", enabled: true, status: "online"},
        {serverId: "offline", enabled: true, status: "offline"},
    ]}),
    client: async id => {
        assert.equal(id, "peer");
        return {agents: agentApi(id, peer), dispose: async () => { disposed++; }};
    },
}};
const action = {operation: "review", serverId: "peer", agentId: "same-agent"};
const inspect = change => inspectTarget(api, "self", {...action, ...change});
const review = await inspect({});
assert.deepEqual(reads, [["peer", "same-agent"]]);
assert.equal(disposed, 1);
assert.deepEqual(review, {ok: true, requestId: "req:1", fingerprint: review.fingerprint,
    tool: "Bash", detail: "", canAccept: false, canDeny: false,
    reason: "review_in_paseo", moreRequests: 1, nextRequestId: "req-2"});
assert.ok(!/secret/.test(JSON.stringify(review)));
assert.equal((await inspect({serverId: "self"})).requestId, "local-req");
assert.equal((await inspect({serverId: "offline"})).error, "host_unavailable");
assert.equal((await inspect({agentId: "same", operation: "open"})).error, "gone");
assert.equal((await inspect({requestId: "req"})).error, "request_unavailable");
assert.equal((await inspect({requestId: "req-2"})).tool, "Permission request");
const reply = {operation: "respond", requestId: review.requestId,
    fingerprint: review.fingerprint, decision: "accept"};
assert.equal((await inspect(reply)).error, "review_in_paseo");
assert.equal((await inspect(reply)).error, "review_in_paseo");
request.input.command = "changed";
assert.equal((await inspect(reply)).error, "stale_request");
peer.pendingPermissions.push({...request});
assert.equal((await inspect(reply)).error, "request_unavailable");
peer.archivedAt = "date";
assert.equal((await inspect({operation: "open"})).error, "gone");
assert.equal((await inspectTarget(api, "wrong-server", action)).error, "identity_mismatch");
"""
        helper = SPARROW / "scripts/paseo-host-activity.mjs"
        proc = subprocess.run(["node", "--input-type=module", "-e", code, helper.as_uri()],
                              capture_output=True, text=True, timeout=5)
        self.assertEqual(proc.returncode, 0, proc.stderr)

    @unittest.skipUnless(shutil.which("node"), "optional Node SDK runtime unavailable")
    def test_model_role_projection_deduplicates_and_bounds_jobs(self) -> None:
        code = """
import assert from "node:assert/strict";
const { collect, activityDetails } = await import(process.argv[1]);
const row = (id, model, role, provider = "codex") => ({agent: {
    id, provider, runtimeInfo: model ? {model} : {}, model: "configured-secret",
    status: "running", title: "title-secret", prompt: "prompt-secret",
    labels: {"sparrow.role": role, other: "label-secret"},
}});
const a = row("same-id", "gpt-5.5", " Build ");
const b = row("same-id", "gpt-5.5", "build");
const c = row("review", "claude-sonnet-4-6", "REVIEW", "claude");
const d = row("unknown", null, "role-secret");
const e = row("custom", "unapproved-model-secret", "test");
const page = entries => ({entries, pageInfo: {hasMore: false}});
async function read(local, remote, partial = false) {
    const detail = {localJobs: new Map(local.map(({agent}) => [agent.id,
                       agent.pendingPermissions?.length ? "waiting" : "running"])),
                    localComplete: !local.length, partial: false, jobs: new Map()};
    const result = {running: 0, waiting: 0, remoteHosts: 0, partial: true};
    const api = {agents: {list: async () => page(local)}, hosts: {
        list: async () => ({self: {serverId: "self"}, hosts: [
            {serverId: "peer", enabled: true, status: "online"},
            {serverId: "peer", enabled: true, status: "online"},
            ...(partial ? [{serverId: "failed", enabled: true, status: "offline"}] : []),
        ]}),
        client: async () => ({agents: {list: async () => page(remote)}, dispose: async () => {}}),
    }};
    assert.equal(await collect(api, "self", result, detail), "sdk_ready");
    return activityDetails(detail, result.partial);
}
const build = {model: "GPT-5.5", role: "build", origin: "local", state: "running",
    target: {serverId: "self", agentId: "same-id"}};
const review = {model: "Sonnet 4.6", role: "review", origin: "remote", state: "running",
    target: {serverId: "peer", agentId: "review"}};
assert.deepEqual(await read([], []), {activityJobs: [], activityJobsOmitted: 0, activityDetailsPartial: false});
assert.deepEqual(await read([a], []), {
    activityJobs: [build], activityJobsOmitted: 0, activityDetailsPartial: false,
});
const three = await read([a, a], [b, b, c]);
assert.deepEqual(three.activityJobs, [{...build, origin: "remote", target: {serverId: "peer", agentId: "same-id"}}, build, review]);
const waiting = row("wait", "gpt-5.5", "test");
waiting.agent.pendingPermissions = [{description: "permission-secret"}];
const mixed = await read([a, waiting], [b, c, e], true);
assert.equal(mixed.activityJobs.at(-1).state, "waiting");
assert.equal(mixed.activityJobs.length, 5);
assert.equal(mixed.activityDetailsPartial, true);
assert.ok(!/secret|count/.test(JSON.stringify(mixed)));
for (const n of [8, 13]) {
    const rows = Array.from({length: n}, (_, i) => row("job-" + i, "gpt-5.5", "build"));
    const actual = await read([], rows);
    assert.equal(actual.activityJobs.length, Math.min(n, 50));
    assert.equal(actual.activityJobsOmitted, Math.max(0, n - 50));
    assert.equal(actual.activityDetailsPartial, false);
    assert.deepEqual(actual, await read([], [...rows].reverse()));
}
assert.deepEqual((await read([d], [])).activityJobs, [{...build, model: "Codex (model unknown)", role: "", target: {serverId: "self", agentId: "unknown"}}]);

for (const [provider, id, label] of [
    ["codex", "gpt-6-luna", "Luna 6"],
    ["codex", "gpt-6.2-sol", "Sol 6.2"],
    ["codex", "gpt-6.3-astra", "Astra 6.3"],
    ["codex", "gpt-6.1-terra", "Terra 6.1"],
    ["claude", "claude-sonnet-5-6", "Sonnet 5.6"],
    ["claude", "claude-opus-5-6", "Opus 5.6"],
    ["antigravity", "gemini-hydrogen", "Hydrogen"],
    ["antigravity", "gemini-helium-xhigh", "Helium"],
    ["antigravity", "gemini-4-neon", "Neon"],
    ["gemini", "gemini-2.5-flash-lite", "Gemini 2.5 Flash Lite"],
    ["antigravity", "gemini-4-carbon", "Gemini 4 Carbon"],
    ["antigravity", "gemini-4-carbon-high", "Gemini 4 Carbon"],
    ["antigravity", "gemini-pro-orchestrator-neon", "Pro Orchestrator Neon"],
    ["antigravity", "claude-opus-5-5", "Claude Opus 5.5"],
]) {
    const job = row("probe", id, "DESIGN", provider);
    const projected = await read([job], []);
    assert.deepEqual(projected.activityJobs, [{...build, model: label, role: "design", target: {serverId: "self", agentId: "probe"}}]);
    assert.equal(projected.activityDetailsPartial, false);
}

const configured = row("configured", null, "design", "claude/claude-sonnet-5-6");
configured.agent.model = "claude-sonnet-5-6";
assert.deepEqual(await read([configured], []), {
    activityJobs: [{...build, model: "Sonnet 5.6 (set)", role: "design", target: {serverId: "self", agentId: "configured"}}],
    activityJobsOmitted: 0, activityDetailsPartial: false,
});
const live = row("live", "claude/claude-sonnet-5-6", "design", "claude");
live.agent.model = "claude-opus-5-6";
const compound = row("remote", "claude-sonnet-5-6", "design", "claude/claude-sonnet-5-6");
assert.deepEqual((await read([live, configured], [compound])).activityJobs, [
    {...build, model: "Sonnet 5.6", role: "design", origin: "remote", target: {serverId: "peer", agentId: "remote"}},
    {...build, model: "Sonnet 5.6", role: "design", target: {serverId: "self", agentId: "live"}},
    {...build, model: "Sonnet 5.6 (set)", role: "design", target: {serverId: "self", agentId: "configured"}},
]);
for (const [provider, id, label] of [
    ["custom", "claude-sonnet-5-6", "Unknown model"],
    ["claude", "claude-sonnet-5-6-secret", "Claude (model unknown)"],
    ["codex", "gpt-6-secret", "Codex (model unknown)"],
    ["antigravity", "gemini-helium-secret", "Gemini (model unknown)"],
    ["antigravity", "gemini-4-carbon-xhigh", "Gemini (model unknown)"],
]) {
    const job = row("probe", id, "", provider);
    job.agent.model = "claude-sonnet-5-6";
    const projected = await read([job], []);
    assert.deepEqual(projected.activityJobs, [{...build, model: label, role: "", target: {serverId: "self", agentId: "probe"}}]);
    assert.equal(projected.activityDetailsPartial, false);
}

"""
        helper = SPARROW / "scripts/paseo-host-activity.mjs"
        proc = subprocess.run(["node", "--input-type=module", "-e", code, helper.as_uri()],
                              capture_output=True, text=True, timeout=5)
        self.assertEqual(proc.returncode, 0, proc.stderr)

    @unittest.skipUnless(shutil.which("node"), "optional Node SDK runtime unavailable")
    def test_empty_registry_duplicates_and_bounded_partial_fanout(self) -> None:
        code = """
import assert from "node:assert/strict";
const { collect } = await import(process.argv[1]);
const empty = () => ({ running: 0, waiting: 0, remoteHosts: 0, partial: true });
const host = (serverId, status = "online", enabled = true) => ({ serverId, status, enabled });
const directory = { self: {serverId: "local"}, hosts: [] };
let live = 0, peak = 0;
const seen = [];
const api = { hosts: {
    list: async () => directory,
    client: async id => {
        seen.push(id);
        if (id === "broken") throw Error("offline");
        live++;
        peak = Math.max(peak, live);
        return {
            agents: { list: async options => {
                assert.equal(options.page.limit, 100);
                assert.equal(options.filter.includeBackground, true);
                await new Promise(resolve => setImmediate(resolve));
                return { pageInfo: { hasMore: id === "truncated" }, entries: [
                    {agent: { id: "shared", status: "running" }},
                    {agent: { id: "shared", status: "running",
                              pendingPermissions: id === "desktop" ? [{}] : [] }},
                    {agent: { id: "closed", status: "closed" }},
                    {agent: { id: "archived", status: "running", archivedAt: "date" }},
                ] };
            }},
            dispose: async () => { live--; },
        };
    },
}};
let result = empty();
await collect(api, "local", result);
assert.deepEqual(result, {...empty(), partial: false});
result = empty();
await collect(api, "wrong-server", result);
assert.deepEqual(result, empty());
directory.hosts = [host("local"), host("disabled", "disabled", false),
    host("desktop", "offline"), host("desktop"), host("desktop"), host("second"),
    host("offline", "offline"), host(null, "connecting"), host("broken"),
    host("truncated"), host("over-cap")];
result = empty();
await collect(api, "local", result);
assert.deepEqual(seen, ["desktop", "second", "broken", "truncated"]);
assert.equal(peak, 2);
assert.equal(live, 0);
assert.deepEqual(result, { running: 2, waiting: 1, remoteHosts: 3, partial: true });
"""
        helper = SPARROW / "scripts/paseo-host-activity.mjs"
        proc = subprocess.run(["node", "--input-type=module", "-e", code, helper.as_uri()],
                              capture_output=True, text=True, timeout=5)
        self.assertEqual(proc.returncode, 0, proc.stderr)


class TestPaseoCli(unittest.TestCase):
    def test_desktop_shim_is_never_selected(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            shim = Path(tmp) / "Paseo.AppImage"
            shim.write_text("")
            with mock.patch.dict(os.environ, {}, clear=True), \
                    mock.patch.object(paseo_mod.Path, "home", return_value=Path(tmp)), \
                    mock.patch.object(paseo_mod.Path, "is_file", return_value=False), \
                    mock.patch.object(paseo_mod.shutil, "which", return_value=str(shim)):
                self.assertIsNone(paseo_mod.find_cli())

    def test_noisy_output_still_parses(self) -> None:
        self.assertEqual(paseo_mod.extract_json_payload("00:31 startup { v: 1 }\n[1]\n"), [1])


STUB_THEME = """\
pragma Singleton
import QtQuick
QtObject {
    readonly property string font: "Sans"
    readonly property real headingSize: 10
    readonly property int headingWeight: Font.DemiBold
    readonly property color subtle: "#a99c91"
    readonly property color disabledText: "#888888"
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
    readonly property bool isLight: false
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
    when: windowShown
    visible: true
    width: 460
    height: 520

    Component {
        id: storageCard
        StorageToast { width: 320; height: 64 }
    }

    Component {
        id: agentPanel
        AgentSurface { open: true }
    }

    function test_agent_panel_layout() {
        const panel = createTemporaryObject(agentPanel, this, { s: 1.25, width: 425 });
        verify(panel);
        PaseoStatus.enabled = true;
        PaseoStatus.applyPayload(JSON.stringify({
            available: true, ok: true, detail: true,
            agents: [{ id: "fixture", name: "Long agent name ".repeat(10), state: "running" }],
            permissions: [{ agentId: "fixture", agentName: "Fixture", tool: "Bash",
                description: "Long request summary ".repeat(15) }],
            usage: [{ source: "Fixture provider", status: "available", fetchedAt: "2026-01-01",
                windows: [{ label: "Weekly", usedPct: 55 }] }]
        }));
        verify(panel.ready);
        tryVerify(() => panel.implicitHeight > 100 && panel.implicitHeight < 500,
                  1000, "Panel height: " + panel.implicitHeight);
        PaseoStatus.applyPayload(JSON.stringify({ available: true, ok: false }));
        verify(!panel.ready);
        compare(PaseoStatus.agents.length, 0);
    }

    function openPanel(fetchedAt) {
        PaseoStatus.viewers += 1;
        PaseoStatus.applyPayload(JSON.stringify({ available: true, ok: true, detail: true,
            usage: [{ source: "Claude", status: "available", fetchedAt: fetchedAt,
                windows: [{ label: "Weekly", usedPct: 40 }] }] }));
    }

    function test_paseo_usage_refresh_on_open() {
        const old = "2026-01-01T00:00:00Z";
        PaseoStatus.viewers = 0;
        PaseoStatus.enabled = true;
        PaseoStatus.lastUsageRefresh = 0;
        PaseoStatus.usageRefreshing = false;        // the stub process never exits

        openPanel(new Date().toISOString());          // fresh cache: no forced read
        compare(PaseoStatus.lastUsageRefresh, 0);
        PaseoStatus.viewers = 0;

        PaseoStatus.usage = [];
        openPanel(old);                               // stale: one forced read
        const first = PaseoStatus.lastUsageRefresh;
        verify(first > 0);
        openPanel(old);                               // second display
        PaseoStatus.lastUsageRefresh = 0;
        verify(!PaseoStatus.refreshUsage());          // one is still in flight
        PaseoStatus.lastUsageRefresh = first;
        PaseoStatus.viewers = 0;
        verify(!PaseoStatus.usageRefreshing);         // closing stops the pending process
        openPanel(old);                               // reopened inside the cooldown
        compare(PaseoStatus.lastUsageRefresh, first);

        PaseoStatus.applyUsage("");                   // failure keeps the value, marked
        compare(PaseoStatus.usage[0].windows[0].usedPct, 40);
        compare(PaseoStatus.usage[0].status, "error");
        PaseoStatus.applyPayload(JSON.stringify({ available: true, ok: true, detail: true,
            usage: [], usageError: "timeout" }));
        compare(PaseoStatus.usage.length, 1);
        PaseoStatus.applyPayload(JSON.stringify({ available: true, ok: false }));
        compare(PaseoStatus.usage.length, 1);         // disconnect: kept, not shown
        verify(!PaseoStatus.detailed);

        PaseoStatus.usageRefreshing = false;
        PaseoStatus.lastUsageRefresh = 0;             // polls never force a read
        openPanel(old);
        compare(PaseoStatus.lastUsageRefresh, 0);
        PaseoStatus.viewers = 0;
        verify(!PaseoStatus.refreshUsage());          // closed

        PaseoStatus.locked = true;
        compare(PaseoStatus.usage.length, 0);
        openPanel(old);
        verify(!PaseoStatus.refreshUsage());
        compare(PaseoStatus.lastUsageRefresh, 0);
        PaseoStatus.viewers = 0;
        PaseoStatus.locked = false;
        PaseoStatus.enabled = false;
        openPanel(old);
        compare(PaseoStatus.lastUsageRefresh, 0);
        PaseoStatus.viewers = 0;
    }

    function test_paseo_usage_periodic_pinned() {
        PaseoStatus.viewers = 0;
        PaseoStatus.locked = false;
        PaseoStatus.enabled = true;
        PaseoStatus.lastUsageRefresh = 0;
        PaseoStatus.usageRefreshing = false;
        const now = Date.now();
        openPanel(new Date(now).toISOString());
        const due = PaseoStatus.usageAutoDueAt;
        verify(due >= now + 300000);
        compare(PaseoStatus.lastUsageRefresh, 0);
        verify(!PaseoStatus.refreshUsageDue(due - 1));
        verify(PaseoStatus.refreshUsageDue(due));
        compare(PaseoStatus.lastUsageRefresh, due);
        compare(PaseoStatus.usageAutoDueAt, due + 300000);
        openPanel(new Date(now).toISOString());       // second monitor, same cadence
        compare(PaseoStatus.usageAutoDueAt, due + 300000);
        verify(!PaseoStatus.refreshUsageDue(due + 300000)); // in-flight guard
        PaseoStatus.usageRefreshing = false;
        PaseoStatus.applyUsage("");                   // failed refresh never drops last-known data
        compare(PaseoStatus.usage[0].windows[0].usedPct, 40);
        compare(PaseoStatus.usage[0].status, "error");
        verify(!PaseoStatus.refreshUsageDue(due + 299999)); // no retry storm
        verify(PaseoStatus.refreshUsageDue(due + 300000));
        PaseoStatus.usageRefreshing = false;
        const revision = PaseoStatus.usageRevision;
        const fresh = new Date(due + 300000).toISOString();
        PaseoStatus.applyUsage(JSON.stringify({ok:true, usage:[{
            source:"Claude", status:"available", fetchedAt:fresh, windows:[{label:"Weekly",usedPct:45}]
        }]}));
        compare(PaseoStatus.usage[0].windows[0].usedPct, 45);
        PaseoStatus.applyPayload(JSON.stringify({available:true,ok:true,detail:true,running:1,
            usage:[],usageError:"timeout"}), revision); // status poll started before fresh usage
        compare(PaseoStatus.running, 1);
        compare(PaseoStatus.nativeRunning, 0); // a payload without `activity` adds nothing
        PaseoStatus.applyPayload(JSON.stringify({available:true,ok:true,running:1,
            activity:{nativeRunning:2,nativeWaiting:1}}));
        compare(PaseoStatus.running, 1);
        compare(PaseoStatus.activeCount, 4);
        PaseoStatus.applyPayload(JSON.stringify({available:true,ok:false,
            activity:{nativeRunning:2,nativeWaiting:1}}));
        compare(PaseoStatus.activeCount, 0);
        compare(PaseoStatus.usage[0].status, "available");
        compare(PaseoStatus.usage[0].windows[0].usedPct, 45);
        PaseoStatus.applyPayload(JSON.stringify({available:true,ok:true,detail:true,usage:[{
            source:"Claude",status:"error",fetchedAt:new Date(now).toISOString(),windows:[{label:"Weekly",usedPct:40}]
        }]})); // even a later poll reporting an older cache cannot regress it
        compare(PaseoStatus.usage[0].status, "available");
        compare(PaseoStatus.usage[0].windows[0].usedPct, 45);
        PaseoStatus.viewers = 1;
        compare(PaseoStatus.usageAutoDueAt, due + 600000);
        PaseoStatus.viewers = 0;
        compare(PaseoStatus.usageAutoDueAt, 0);
        verify(!PaseoStatus.refreshUsageDue(due + 900000));
        openPanel(new Date().toISOString());
        // Unlock/disable cannot leak late detail or schedule provider reads.
        PaseoStatus.locked = true;
        compare(PaseoStatus.usageAutoDueAt, 0);
        compare(PaseoStatus.usage.length, 0);
        verify(!PaseoStatus.refreshUsageDue(due + 900000));
        PaseoStatus.applyUsage(JSON.stringify({ok:true,usage:[{source:"Claude",status:"available"}]}));
        compare(PaseoStatus.usage.length, 0);
        PaseoStatus.viewers = 0;
        PaseoStatus.locked = false;
        PaseoStatus.enabled = false;
    }

    function init() {
        RemovableMedia.monitoring = false;
        RemovableMedia.initialized = false;
        RemovableMedia.drives = [];
        RemovableMedia.knownMountedIds = ({});
        RemovableMedia.activeDriveId = "";
        RemovableMedia.toastVisible = false;
        RemovableMedia.interactiveOpen = false;
        RemovableMedia.busy = false;
        RemovableMedia.lastError = "";
        RemovableMedia.listFailed = false;
        RemovableMedia.discoveryError = "";
        RemovableMedia.refreshPending = false;
        RemovableMedia.actionRunning = false;
        var listProc = findChild(RemovableMedia, "removableListProcess");
        if (listProc)
            listProc.running = false;
        var actionProc = findChild(RemovableMedia, "removableActionProcess");
        if (actionProc)
            actionProc.running = false;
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

    function test_removable_detected_unmounted_navigation() {
        var vols = [
            {id:"u1", label:"External 1", mounted:false, canMount:true},
            {id:"u2", label:"External 2", mounted:false, canMount:true},
            {id:"u3", label:"External 3", mounted:false, canMount:true}
        ];
        compare(RemovableMedia.detectionSummary, "Checking…");
        RemovableMedia.applyListPayload(JSON.stringify({ok:false, error:"gio_unavailable"}));
        verify(!RemovableMedia.available);
        compare(Health.rows.find(r => r.id === "removable").detail, "Gio absent");
        compare(Health.rows.find(r => r.id === "removable").retryLabel, "Refresh");
        verify(Health.retry("removable"));
        verify(findChild(RemovableMedia, "removableListProcess").running);
        RemovableMedia.applyListPayload(JSON.stringify({ok:true, drives:[]}));
        verify(RemovableMedia.available);
        compare(RemovableMedia.lastError, "");
        compare(RemovableMedia.detectionSummary, "None detected");
        verify(RemovableMedia.activityItem === null);
        RemovableMedia.applyListPayload(JSON.stringify({ok:true, drives:vols}));
        compare(RemovableMedia.detectedCount, 3);
        compare(RemovableMedia.mountedCount, 0);
        compare(RemovableMedia.detectionSummary, "3 volumes · 0 mounted");
        compare(Health.rows.find(r => r.id === "removable").detail, "3 volumes · 0 mounted");
        verify(RemovableMedia.toastVisible);
        verify(RemovableMedia.activityItem !== null);
        compare(RemovableMedia.activeDriveId, "u1");
        RemovableMedia.showNext();
        compare(RemovableMedia.activeDriveId, "u2");
        RemovableMedia.applyListPayload(JSON.stringify({ok:true, drives:vols}));
        compare(RemovableMedia.activeDriveId, "u2");
        verify(RemovableMedia.toastVisible);
        RemovableMedia.showNext();
        compare(RemovableMedia.activeDriveId, "u3");
        RemovableMedia.showNext();
        compare(RemovableMedia.activeDriveId, "u1");
        RemovableMedia.dismissToast();
        RemovableMedia.applyListPayload(JSON.stringify({ok:true, drives:vols}));
        verify(!RemovableMedia.toastVisible);
        RemovableMedia.applyListPayload(JSON.stringify({ok:true, drives:[]}));
        verify(RemovableMedia.activityItem === null);
        compare(RemovableMedia.activeDriveId, "");
        RemovableMedia.applyListPayload("bad JSON");
        verify(RemovableMedia.listFailed);
        RemovableMedia.applyListPayload(JSON.stringify({ok:true, drives:vols}));
        compare(RemovableMedia.lastError, "");
        compare(RemovableMedia.detectedCount, 3);
        verify(!RemovableMedia.toastVisible);
        verify(!RemovableMedia.actionRunning);
    }

    function test_removable_new_volume_keeps_explicit_selection() {
        var vols = [{id:"u1", label:"External 1", mounted:false, canMount:true}];
        RemovableMedia.applyListPayload(JSON.stringify({ok:true, drives:vols}));
        RemovableMedia.showNext();
        verify(RemovableMedia.interactiveOpen);
        compare(RemovableMedia.activeDriveId, "u1");
        // New mounted-first ordering must not change the selected action target.
        vols.unshift({id:"u2", label:"External 2", mounted:true, canUnmount:true});
        RemovableMedia.applyListPayload(JSON.stringify({ok:true, drives:vols}));
        compare(RemovableMedia.activeDriveId, "u1");
        verify(RemovableMedia.interactiveOpen);
        compare(RemovableMedia.activeDrive.canMount, true);
        // If a selected disk disappears and a new one appears, it is only an
        // automatic notification, never an unsolicited modal replacement.
        vols = [{id:"u3", label:"Replacement", mounted:true, canUnmount:true}];
        RemovableMedia.applyListPayload(JSON.stringify({ok:true, drives:vols}));
        compare(RemovableMedia.activeDriveId, "u3");
        verify(RemovableMedia.toastVisible);
        verify(!RemovableMedia.interactiveOpen);
        verify(!RemovableMedia.actionRunning);
    }

    function test_removable_exact_card_action_and_scan_error_persistence() {
        var vols = [{id:"u1", label:"External", mounted:true, canUnmount:true, canEject:false}];
        RemovableMedia.applyListPayload(JSON.stringify({ok:true, drives:vols}));
        RemovableMedia.showNext();
        const card = createTemporaryObject(storageCard, this);
        verify(card);
        compare(card.removalAction, "unmount");
        const button = findChild(card, "removableAction");
        verify(button);
        mouseClick(button);
        compare(RemovableMedia.lastAction, "unmount");
        const runner = findChild(RemovableMedia, "removableActionProcess");
        compare(runner.command[2], "unmount");
        runner.running = false;
        RemovableMedia.applyActionPayload(JSON.stringify({ok:false, action:"unmount", id:"u1",
                busy:true, error:"Drive in use — finish file transfer"}));
        RemovableMedia.applyListPayload("bad JSON");
        verify(RemovableMedia.listFailed);
        compare(RemovableMedia.lastError, "Drive in use — finish file transfer");
        RemovableMedia.applyListPayload(JSON.stringify({ok:true, drives:vols}));
        verify(!RemovableMedia.listFailed);
        compare(RemovableMedia.discoveryError, "");
        verify(RemovableMedia.busy);
        compare(RemovableMedia.lastError, "Drive in use — finish file transfer");

        vols[0].canEject = true;
        RemovableMedia.applyListPayload(JSON.stringify({ok:true, drives:vols}));
        compare(card.removalAction, "eject");
        mouseClick(button);
        compare(RemovableMedia.lastAction, "eject");
        compare(runner.command[2], "eject");
        runner.running = false;
        RemovableMedia.applyActionPayload(JSON.stringify({ok:false, action:"eject", id:"u1",
                error:"Capability changed", refresh:true}));
        verify(findChild(RemovableMedia, "removableListProcess").running);
        RemovableMedia.applyListPayload(JSON.stringify({ok:true, drives:vols}));
        compare(RemovableMedia.lastError, "Capability changed");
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
        PaseoStatus.applyPayload(JSON.stringify({
            available: true, ok: true, running: 2, remoteHosts: 1, partial: true
        }));
        compare(PaseoStatus.badgeLabel, "2+?");
        compare(PaseoStatus.remoteHosts, 1);
        verify(PaseoStatus.partial);
        verify(PaseoStatus.focusApp());
        compare(Niri.lastFocusedEntry, "paseo");
        compare(Niri.lastFocusedApp, "Paseo");

        PaseoStatus.viewers = 1;
        PaseoStatus.applyPayload(JSON.stringify({
            available: true, ok: true, detail: true,
            agents: [{ id: "agent-fixture", name: "Fixture" }]
        }));
        compare(PaseoStatus.agents.length, 1);
        PaseoStatus.locked = true;
        compare(PaseoStatus.agents.length, 0);
        compare(PaseoStatus.activityItem, null);
        verify(!PaseoStatus.openAgent("agent-fixture"));
        verify(!PaseoStatus.focusApp());
        PaseoStatus.enabled = false;
        PaseoStatus.viewers = 0;
        PaseoStatus.locked = false;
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
            for name in ("StorageToast.qml", "HealthSurface.qml", "AgentSurface.qml", "QuotaPace.js"):
                shutil.copy2(SPARROW / name, root / name)

            (root / "PillSurface.qml").write_text("import QtQuick\nItem { property real s: 1; property real mTop: 0; property real mLeft: 0; property real mRight: 0; property real mBottom: 0; property bool open: false; width: 392 }\n", encoding="utf-8")
            for name in ("GlyphIcon.qml", "ActionButton.qml", "ScrollCue.qml", "Tooltip.qml"):
                shutil.copy2(SPARROW / name, root / name)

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
            env["DBUS_SESSION_BUS_ADDRESS"] = "unix:path=" + str(runtime_dir / "disabled-bus")
            run_proc = subprocess.run(cmd, capture_output=True, text=True, env=env, check=False)
            self.assertEqual(run_proc.returncode, 0, run_proc.stdout + run_proc.stderr)
            self.assertIn("0 failed", run_proc.stdout + run_proc.stderr)


if __name__ == "__main__":
    unittest.main()
