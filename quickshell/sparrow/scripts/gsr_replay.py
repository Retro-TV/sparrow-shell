#!/usr/bin/env python3
"""Start a GSR UI replay only when no same-user replay buffer is visible."""
from pathlib import Path
import subprocess

from gsr_recording_state import arguments, option


def has_replay(proc=Path("/proc")):
    for process in proc.iterdir():
        if not process.name.isdecimal():
            continue
        argv = arguments(process)
        if argv and Path(argv[0]).name == "gpu-screen-recorder":
            seconds = option(argv, "-r")
            try:
                if int(seconds) > 0:
                    return True
            except ValueError:
                continue
    return False


if __name__ == "__main__":
    try:
        if has_replay():
            raise SystemExit(3)
        raise SystemExit(subprocess.run(["gsr-ui-cli", "start-replay"], timeout=4).returncode)
    except (OSError, subprocess.SubprocessError):
        raise SystemExit(1)
