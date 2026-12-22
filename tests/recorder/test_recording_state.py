import os
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "quickshell/sparrow/scripts"))
from gsr_recording_state import recording_state


class RecordingStateTests(unittest.TestCase):
    def setUp(self):
        workspace = tempfile.TemporaryDirectory()
        self.addCleanup(workspace.cleanup)
        self.root = Path(workspace.name)
        self.proc = self.root / "proc"
        self.proc.mkdir()

    def process(self, pid, *argv, parent=0):
        proc = self.proc / str(pid)
        proc.mkdir()
        (proc / "cmdline").write_bytes(b"\0".join(map(os.fsencode, argv)) + b"\0")
        (proc / "status").write_text(f"PPid:\t{parent}\n")
        return proc

    def assert_state(self, owner, can_stop, owned_pid=0):
        self.assertEqual(recording_state(self.proc, owned_pid),
                         {"owner": owner, "can_stop": can_stop})

    def test_only_exact_owned_pid_is_stoppable_without_ui(self):
        self.process(42, "gpu-screen-recorder", "-o", "capture.mp4")
        self.assert_state("external", False)
        self.assert_state("sparrow", True, owned_pid=42)

    def test_ui_ancestry_and_optional_cli(self):
        self.process(10, "/usr/bin/gsr-ui")
        self.process(11, "wrapper", parent=10)
        self.process(42, "gpu-screen-recorder", "-o", "capture.mkv", parent=11)
        with patch("gsr_recording_state.shutil.which", return_value=None):
            self.assert_state("gsr-ui", False)
        with patch("gsr_recording_state.shutil.which", return_value="/usr/bin/gsr-ui-cli"):
            self.assert_state("gsr-ui", True)
            self.process(99, "gpu-screen-recorder", "-o", "own.mkv")
            self.assert_state("sparrow", True, owned_pid=99)

    def test_replay_and_stream_are_excluded_unless_also_recording(self):
        self.process(10, "gsr-ui")
        recordings = self.root / "recordings"
        replay = self.process(21, "gpu-screen-recorder", "-r", "60", "-o", "replays",
                              "-ro", str(recordings), parent=10)
        stream = self.process(22, "gpu-screen-recorder", "-o", "rtmp://example.invalid/live",
                               "-ro", str(recordings), parent=10)
        self.process(33, "gpu-screen-recorder", "-o", "-")
        self.assert_state("none", False)
        for process in (replay, stream):
            fd = process / "fd"
            fd.mkdir()
            opened = fd / "7"
            opened.symlink_to(self.root / "replays/clip.mp4")
            self.assert_state("none", False)
            opened.unlink()
            opened.symlink_to(recordings / "capture.mp4")
            with patch("gsr_recording_state.shutil.which", return_value="/usr/bin/gsr-ui-cli"):
                self.assert_state("gsr-ui", True)
            opened.unlink()


if __name__ == "__main__":
    unittest.main()
