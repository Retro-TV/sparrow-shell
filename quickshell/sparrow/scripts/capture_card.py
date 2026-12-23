#!/usr/bin/env python3
"""Validate a recent local capture before displaying or acting on it."""
import argparse
import json
import os
from pathlib import Path
import stat
import subprocess
import time


def validate(path: Path, directory: Path, kind: str) -> dict:
    if not path.is_absolute() or not directory.is_absolute():
        raise ValueError("Capture path must be absolute")
    resolved = path.resolve(strict=True)
    if path != resolved or not resolved.is_relative_to(directory.resolve(strict=True)):
        raise ValueError("Capture is outside the configured folder or uses an alias")
    fd = os.open(resolved, os.O_RDONLY | os.O_NONBLOCK | os.O_NOFOLLOW)
    with os.fdopen(fd, "rb") as stream:
        info = os.fstat(stream.fileno())
        if not stat.S_ISREG(info.st_mode) or info.st_uid != os.getuid():
            raise ValueError("Capture is not a regular file owned by the user")
        if not 0 <= time.time() - info.st_mtime <= 300:
            raise ValueError("Capture is not recent")
        header = stream.read(16)
    suffix = resolved.suffix.lower()
    image = ((suffix == ".png" and header.startswith(b"\x89PNG\r\n\x1a\n"))
             or (suffix in (".jpeg", ".jpg") and header.startswith(b"\xff\xd8\xff"))
             or (suffix == ".webp" and header.startswith(b"RIFF") and header[8:12] == b"WEBP"))
    video = suffix == ".mp4" and header[4:8] == b"ftyp"
    if not ((kind == "screenshot" and image) or (kind == "recording" and video)):
        raise ValueError("Unsupported capture format")
    return {"kind": kind, "path": str(resolved), "url": resolved.as_uri(),
            "name": resolved.name, "bytes": info.st_size}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("action", choices=("inspect", "open", "copy"))
    parser.add_argument("kind", choices=("screenshot", "recording"))
    parser.add_argument("path", type=Path)
    parser.add_argument("directory", type=Path)
    args = parser.parse_args()
    try:
        item = validate(args.path, args.directory, args.kind)
        if args.action == "inspect":
            print(json.dumps(item))
        elif args.action == "open":
            subprocess.run(["xdg-open", item["url"]], check=True, stdout=subprocess.DEVNULL,
                           stderr=subprocess.DEVNULL, timeout=10)
        else:
            subprocess.run(["wl-copy", "--type", "text/uri-list"], check=True,
                           input=(item["url"] + "\r\n").encode(), timeout=5,
                           stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    except (ValueError, OSError, RuntimeError, subprocess.SubprocessError):
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
