#!/usr/bin/env python3
"""Read-only discovery and safe non-forced actions for external removable media.

Uses Gio's volume monitor (already part of Sparrow's declared PyGObject/gvfs/
udisks2 dependencies). Never forces unmount/eject, never modifies internal
disks, and emits compact JSON suitable for QML Process parsing.
"""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import subprocess
import sys
from typing import Any, Dict, List, Optional

BUSY_HINTS = (
    "busy",
    "in use",
    "target is busy",
    "resource busy",
    "active",
    "open files",
)

BUSY_MESSAGE = "Drive in use — finish file transfer"
STILL_WORKING = "Still working — do not unplug yet"
ACTION_TIMEOUT_S = 15


def is_busy_error(message: str) -> bool:
    """Return True when a Gio/UDisks2 error indicates the drive is busy."""
    low = (message or "").lower()
    return any(hint in low for hint in BUSY_HINTS)


def make_stable_id(uuid: str, device: str, label: str, mount_path: str) -> str:
    """Build a short deterministic ID without leaking raw mount paths."""
    raw = uuid or device or f"{label}:{mount_path}"
    return hashlib.sha256(raw.encode("utf-8", errors="replace")).hexdigest()[:12]


def is_removable_volume(
    *,
    drive_is_removable: bool,
    drive_is_media_removable: bool,
    can_eject: bool,
    device: str,
    mount_path: str,
) -> bool:
    """Keep only external removable media; exclude internal disks and virtual mounts."""
    if not (drive_is_removable or drive_is_media_removable or can_eject):
        return False
    if mount_path in ("/", "/boot", "/boot/efi", "/home", "/var", "/usr", "/tmp"):
        return False
    if device.startswith("/dev/loop") or device.startswith("/dev/zram"):
        return False
    return True


def sanitize_entry(raw: Dict[str, Any]) -> Dict[str, Any]:
    """Return the strict JSON schema exposed to QML."""
    total_bytes = int(raw.get("totalBytes") or 0)
    free_bytes = int(raw.get("freeBytes") or 0)
    return {
        "id": str(raw.get("id") or ""),
        "label": str(raw.get("label") or "Removable Drive").strip() or "Removable Drive",
        "device": str(raw.get("device") or ""),
        "mountPath": str(raw.get("mountPath") or ""),
        "mounted": bool(raw.get("mounted", False)),
        "removable": bool(raw.get("removable", True)),
        "canMount": bool(raw.get("canMount", False)),
        "canEject": bool(raw.get("canEject", False)),
        "canUnmount": bool(raw.get("canUnmount", False)),
        "totalBytes": max(0, total_bytes),
        "freeBytes": max(0, free_bytes),
    }


def load_gio() -> Any:
    """Import Gio lazily so pure helper tests work without GTK/GI."""
    import gi  # type: ignore

    gi.require_version("Gio", "2.0")
    from gi.repository import Gio  # type: ignore

    return Gio


def _query_fs_space(Gio: Any, mount: Any) -> tuple[int, int]:
    try:
        root = mount.get_root()
        info = root.query_filesystem_info(
            "filesystem::size,filesystem::free", None
        )
        total = int(info.get_attribute_uint64("filesystem::size") or 0)
        free = int(info.get_attribute_uint64("filesystem::free") or 0)
        return max(0, total), max(0, free)
    except Exception:
        return 0, 0


def _collect_volumes(Gio: Any) -> List[tuple[Dict[str, Any], Any, Any]]:
    monitor = Gio.VolumeMonitor.get()
    items: List[tuple[Dict[str, Any], Any, Any]] = []
    for vol in monitor.get_volumes():
        drive = vol.get_drive()
        mount = vol.get_mount()
        drive_removable = bool(drive.is_removable()) if drive else False
        drive_media_removable = bool(drive.is_media_removable()) if drive else False
        # A drive-level flag is classification evidence, but only advertised
        # operations this helper actually performs belong on the volume card.
        can_eject = bool((mount and mount.can_eject()) or vol.can_eject())
        is_ejectable_drive = bool(drive and drive.can_eject())
        device = str(vol.get_identifier("unix-device") or "")
        uuid = str(vol.get_identifier("uuid") or "")
        mount_path = ""
        can_unmount = False
        total_bytes = 0
        free_bytes = 0
        if mount:
            root = mount.get_root()
            mount_path = str(root.get_path() or "") if root else ""
            can_unmount = bool(mount.can_unmount())
            if mount_path:
                total_bytes, free_bytes = _query_fs_space(Gio, mount)
        label = str(vol.get_name() or "Removable Drive")
        if not is_removable_volume(
            drive_is_removable=drive_removable,
            drive_is_media_removable=drive_media_removable,
            can_eject=can_eject or is_ejectable_drive,
            device=device,
            mount_path=mount_path,
        ):
            continue
        entry = sanitize_entry(
            {
                "id": make_stable_id(uuid, device, label, mount_path),
                "label": label,
                "device": device,
                "mountPath": mount_path,
                "mounted": mount is not None,
                "removable": True,
                "canMount": bool(mount is None and vol.can_mount()),
                "canEject": can_eject,
                "canUnmount": can_unmount,
                "totalBytes": total_bytes,
                "freeBytes": free_bytes,
            }
        )
        items.append((entry, vol, mount))
    items.sort(key=lambda pair: (not pair[0]["mounted"], pair[0]["label"].lower(), pair[0]["id"]))
    return items


def _find_by_id(
    items: List[tuple[Dict[str, Any], Any, Any]], target_id: str
) -> Optional[tuple[Dict[str, Any], Any, Any]]:
    for pair in items:
        if pair[0]["id"] == target_id:
            return pair
    return None


def _run_gio_async(start_fn: Any, finish_fn: Any) -> None:
    from gi.repository import GLib  # type: ignore

    loop = GLib.MainLoop()
    outcome: Dict[str, Any] = {"error": None}

    def _done(source: Any, result: Any) -> None:
        try:
            finish_fn(source, result)
        except Exception as exc:  # pragma: no cover - GI error path
            outcome["error"] = exc
        finally:
            loop.quit()

    start_fn(_done)

    def _expired() -> bool:
        # Unfinished is not done: reporting success here would invite unplugging
        # a drive that is still being written.
        outcome["error"] = TimeoutError(STILL_WORKING)
        loop.quit()
        return False

    GLib.timeout_add_seconds(ACTION_TIMEOUT_S, _expired)
    loop.run()
    if outcome["error"] is not None:
        raise outcome["error"]


def cmd_list(Gio: Any) -> Dict[str, Any]:
    drives = [entry for entry, _, _ in _collect_volumes(Gio)]
    return {"ok": True, "drives": drives, "error": ""}


def cmd_mount(Gio: Any, target_id: str, dry_run: bool = False) -> Dict[str, Any]:
    pair = _find_by_id(_collect_volumes(Gio), target_id)
    if pair is None:
        return {"ok": False, "action": "mount", "id": target_id, "error": "Drive not found"}
    entry, vol, mount = pair
    if mount is not None:
        return {
            "ok": True,
            "action": "mount",
            "id": target_id,
            "mountPath": entry["mountPath"],
            "error": "",
        }
    if not entry["canMount"]:
        return {"ok": False, "action": "mount", "id": target_id, "error": "Drive cannot be mounted"}
    if dry_run:
        return {"ok": True, "action": "mount", "id": target_id, "dryRun": True, "error": ""}
    try:
        op = Gio.MountOperation.new()
        _run_gio_async(
            lambda cb: vol.mount(Gio.MountMountFlags.NONE, op, None, cb),
            lambda src, res: src.mount_finish(res),
        )
        new_mount = vol.get_mount()
        path = str(new_mount.get_root().get_path() or "") if new_mount and new_mount.get_root() else ""
        return {"ok": True, "action": "mount", "id": target_id, "mountPath": path, "error": ""}
    except Exception as exc:
        msg = str(exc) or "Mount failed"
        return {"ok": False, "action": "mount", "id": target_id, "error": msg}


def _cmd_remove(Gio: Any, target_id: str, action: str, dry_run: bool) -> Dict[str, Any]:
    """Only perform the exact requested operation, never substitute another."""
    pair = _find_by_id(_collect_volumes(Gio), target_id)
    result = {"action": action, "id": target_id, "busy": False}
    if pair is None:
        return {**result, "ok": False, "refresh": True, "error": "Drive not found"}
    _, vol, mount = pair
    # Re-check the actual operation just before invoking it. A mounted volume
    # with a changed can_eject flag must never turn an Unmount into an Eject.
    if action == "unmount":
        if mount is None or not mount.can_unmount():
            return {**result, "ok": False, "refresh": True,
                    "error": "Volume no longer supports unmount — refresh requested"}
        start = mount.unmount_with_operation
        finish = lambda src, res: src.unmount_with_operation_finish(res)
    elif action == "eject":
        if mount is not None and mount.can_eject():
            start = mount.eject_with_operation
            finish = lambda src, res: src.eject_with_operation_finish(res)
        elif vol.can_eject():
            start = vol.eject_with_operation
            finish = lambda src, res: src.eject_with_operation_finish(res)
        else:
            return {**result, "ok": False, "refresh": True,
                    "error": "Drive no longer supports eject — refresh requested"}
    else:
        raise ValueError("Invalid removal action")
    if dry_run:
        return {**result, "ok": True, "dryRun": True, "error": ""}
    try:
        # Strictly non-forced flags: never use FORCE.
        flags = Gio.MountUnmountFlags.NONE
        _run_gio_async(lambda cb: start(flags, None, None, cb), finish)
        return {**result, "ok": True, "error": ""}
    except Exception as exc:
        msg = str(exc) or ("Unmount failed" if action == "unmount" else "Eject failed")
        busy = is_busy_error(msg)
        return {**result, "ok": False, "busy": busy,
                "error": BUSY_MESSAGE if busy else msg}


def cmd_eject(Gio: Any, target_id: str, dry_run: bool = False) -> Dict[str, Any]:
    return _cmd_remove(Gio, target_id, "eject", dry_run)


def cmd_unmount(Gio: Any, target_id: str, dry_run: bool = False) -> Dict[str, Any]:
    return _cmd_remove(Gio, target_id, "unmount", dry_run)


def cmd_open(Gio: Any, target_id: str, dry_run: bool = False) -> Dict[str, Any]:
    pair = _find_by_id(_collect_volumes(Gio), target_id)
    if pair is None:
        return {"ok": False, "action": "open", "id": target_id, "error": "Drive not found"}
    entry, _, _ = pair
    mount_path = entry["mountPath"]
    if not entry["mounted"] or not mount_path or not os.path.isdir(mount_path):
        return {"ok": False, "action": "open", "id": target_id, "error": "Drive is not mounted"}
    if dry_run:
        return {"ok": True, "action": "open", "id": target_id, "dryRun": True, "error": ""}
    try:
        subprocess.Popen(
            ["xdg-open", mount_path],
            stdin=subprocess.DEVNULL,
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
            start_new_session=True,
        )
        return {"ok": True, "action": "open", "id": target_id, "error": ""}
    except Exception as exc:
        return {"ok": False, "action": "open", "id": target_id, "error": str(exc) or "Open failed"}


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(description="Safe removable media helper for Sparrow Shell")
    sub = parser.add_subparsers(dest="cmd")
    sub.add_parser("list")
    for name in ("mount", "eject", "unmount", "open"):
        sp = sub.add_parser(name)
        sp.add_argument("--id", required=True, help="Stable drive ID from list")
        sp.add_argument("--dry-run", action="store_true", help="Validate target without performing action")
    return parser


def main(argv: Optional[List[str]] = None) -> int:
    args = build_parser().parse_args(argv)
    cmd = args.cmd or "list"
    try:
        Gio = load_gio()
    except Exception:
        out = {"ok": False, "drives": [], "error": "gio_unavailable"}
        sys.stdout.write(json.dumps(out) + "\n")
        return 0

    if cmd == "list":
        out = cmd_list(Gio)
    elif cmd == "mount":
        out = cmd_mount(Gio, args.id, dry_run=args.dry_run)
    elif cmd == "eject":
        out = cmd_eject(Gio, args.id, dry_run=args.dry_run)
    elif cmd == "unmount":
        out = cmd_unmount(Gio, args.id, dry_run=args.dry_run)
    elif cmd == "open":
        out = cmd_open(Gio, args.id, dry_run=args.dry_run)
    else:
        out = {"ok": False, "error": "unknown_command"}
    sys.stdout.write(json.dumps(out) + "\n")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
