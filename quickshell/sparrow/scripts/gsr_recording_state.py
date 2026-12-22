#!/usr/bin/env python3
"""Identify regular GPU Screen Recorder captures without exposing process arguments."""

import argparse
import json
import os
import shutil
from pathlib import Path


VIDEO_SUFFIXES = {".mp4", ".mkv", ".webm", ".mov", ".flv", ".ts"}


def arguments(process):
    try:
        if process.stat().st_uid == os.getuid():
            return [os.fsdecode(part) for part in (process / "cmdline").read_bytes().split(b"\0") if part]
    except OSError:
        pass
    return []


def option(argv, name):
    try:
        return argv[argv.index(name) + 1]
    except (ValueError, IndexError):
        return ""


def has_ui_parent(process):
    seen = {process.name}
    while True:
        try:
            parent = next(line.split()[1] for line in (process / "status").read_text(errors="replace").splitlines()
                          if line.startswith("PPid:"))
        except (OSError, StopIteration, IndexError):
            return False
        if not parent.isdecimal() or parent == "0" or parent in seen:
            return False
        seen.add(parent)
        process = process.parent / parent
        argv = arguments(process)
        if not argv:
            return False
        if Path(argv[0]).name == "gsr-ui":
            return True


def has_secondary_recording(process, directory):
    if not directory:
        return False
    try:
        output = Path(directory).expanduser()
        if not output.is_absolute():
            output = (process / "cwd").resolve(strict=True) / output
        output = output.resolve()
        descriptors = list((process / "fd").iterdir())
    except (OSError, RuntimeError):
        return False
    for descriptor in descriptors:
        try:
            target = Path(os.readlink(descriptor))
            if (target.is_absolute() and target.suffix.casefold() in VIDEO_SUFFIXES
                    and output in target.resolve().parents):
                return True
        except (OSError, RuntimeError):
            continue
    return False


def is_recording(process, argv):
    output = option(argv, "-o")
    if not output:
        return False
    if "-r" in argv or "://" in output or output in ("-", "/dev/stdout"):
        return has_secondary_recording(process, option(argv, "-ro"))
    return not output.startswith("/dev/")


def recording_state(proc=Path("/proc"), owned_pid=0):
    owner = "none"
    for process in proc.iterdir():
        if not process.name.isdecimal():
            continue
        argv = arguments(process)
        if not argv or Path(argv[0]).name != "gpu-screen-recorder" or not is_recording(process, argv):
            continue
        if int(process.name) == owned_pid:
            owner = "sparrow"
            break
        if has_ui_parent(process):
            owner = "gsr-ui"
        elif owner == "none":
            owner = "external"
    return {"owner": owner, "can_stop": owner == "sparrow"
            or (owner == "gsr-ui" and shutil.which("gsr-ui-cli") is not None)}


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--owned-pid", type=int, default=0)
    args = parser.parse_args()
    print(json.dumps(recording_state(owned_pid=args.owned_pid)))
