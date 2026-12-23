#!/usr/bin/env python3
"""Isolated dual-style visual & contract test suite; never touches live user state or desktop."""
from __future__ import annotations

import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile
import unittest

REPO = Path(__file__).resolve().parents[2]
RUNTIME = REPO / "quickshell/sparrow"
SMOKE_QML = Path(__file__).with_name("smoke_dual_style.qml")


def make_isolated_env(root: Path, shots_dir: Path | None = None, mode: str = "full") -> tuple[Path, dict[str, str]]:
    runtime = root / "runtime"
    if not runtime.exists():
        shutil.copytree(RUNTIME, runtime, ignore=shutil.ignore_patterns("__pycache__"))
        shutil.copy(SMOKE_QML, runtime / "smoke_dual_style.qml")
        (runtime / "scripts/wallpaper.sh").write_text("#!/bin/sh\nexit 0\n")
    stubs = root / "bin"
    if not stubs.exists():
        stubs.mkdir()
        for cmd in ("systemctl", "ddcutil", "brightnessctl", "niri", "curl",
                    "gsr-ui-cli", "nmcli", "wpctl", "wl-copy", "gsettings", "nvidia-smi"):
            (stubs / cmd).write_text("#!/bin/sh\nexit 1\n")
            (stubs / cmd).chmod(0o755)
        (stubs / "niri").write_text('#!/bin/sh\ncase "$*" in *event-stream*) exec sleep 120 ;; esac\nexit 1\n')

    env = {
        "PATH": f"{stubs}:/usr/bin",
        "LANG": "C.UTF-8",
        "QT_QPA_PLATFORM": "offscreen",
        "QSG_RHI_BACKEND": "software",
        "GSETTINGS_BACKEND": "memory",
        "DBUS_SYSTEM_BUS_ADDRESS": f"unix:path={root / 'no-system-bus'}",
        "SPARROW_TEST_MODE": mode,
        "PYTHONDONTWRITEBYTECODE": "1",
    }
    for key in ("HOME", "XDG_CONFIG_HOME", "XDG_DATA_HOME", "XDG_STATE_HOME",
                "XDG_CACHE_HOME", "XDG_RUNTIME_DIR"):
        d = root / key.lower()
        d.mkdir(mode=0o700, exist_ok=True)
        env[key] = str(d)
    if shots_dir is not None:
        shots_dir.mkdir(parents=True, exist_ok=True)
        env["SPARROW_SHOTS"] = str(shots_dir.resolve())
    return runtime, env


@unittest.skipUnless(shutil.which("qs"), "Quickshell is required")
class DualStyleVisualTests(unittest.TestCase):
    def test_contract_live_toggle_persistence_and_renders(self):
        shots_env = os.environ.get("SPARROW_DUAL_STYLE_SHOTS")
        shots_dir = Path(shots_env) if shots_env else None
        with tempfile.TemporaryDirectory(prefix="sparrow-dual-style-") as name:
            root = Path(name)
            runtime, env = make_isolated_env(root, shots_dir=shots_dir, mode="full")
            state_dir = Path(env["XDG_STATE_HOME"]) / "sparrow-shell"
            state_dir.mkdir(parents=True, exist_ok=True)
            flags_path = state_dir / "flags.json"
            original = {
                "shellStyle": "invalid-legacy-value",
                "paletteMode": "dynamic",
                "paletteVariant": "tonal",
                "appearanceMode": "dark",
                "useThemeColors": False,
                "visualThemeId": "sparrow-default",
                "dnd": True,
                "musicViz": False,
                "uiScale": 0.85,
            }
            flags_path.write_text(json.dumps(original))

            cmd = ["dbus-run-session", "--", "qs", "--no-color", "-p", str(runtime / "smoke_dual_style.qml")]
            res = subprocess.run(cmd, env=env, text=True, capture_output=True, timeout=60)
            log = res.stdout + res.stderr
            self.assertEqual(res.returncode, 0, log)
            self.assertIn("DUAL_STYLE_PASS", log, log)
            self.assertNotIn("DUAL_STYLE_FAIL", log, log)
            broken = re.findall(r".*(?:TypeError|ReferenceError|Binding loop|Unable to assign).*", log)
            self.assertEqual(broken, [], "\n".join(broken))

            # Verify persisted flags preserved all user theme/palette settings and kept the legacy style value.
            saved = json.loads(flags_path.read_text())
            self.assertEqual(saved["shellStyle"], "studio")
            for k in ("paletteMode", "paletteVariant", "appearanceMode", "useThemeColors", "visualThemeId", "dnd"):
                self.assertEqual(saved[k], original[k], f"flag {k} mutated")

            # Reload in a fresh Quickshell process and confirm the legacy value is still harmless.
            _, reload_env = make_isolated_env(root, mode="reload")
            res2 = subprocess.run(cmd, env=reload_env, text=True, capture_output=True, timeout=30)
            log2 = res2.stdout + res2.stderr
            self.assertEqual(res2.returncode, 0, log2)
            self.assertIn("RELOAD_STYLE_PASS", log2, log2)
            self.assertNotIn("RELOAD_STYLE_FAIL", log2, log2)

            if shots_dir is not None:
                for style in ("classic",):
                    for surf in ("settings", "appearance", "launcher", "calendar", "power", "health"):
                        self.assertTrue((shots_dir / f"{style}_{surf}.png").exists(), f"missing {style}_{surf}.png")

    def test_explicit_custom_font_preserved(self):
        with tempfile.TemporaryDirectory(prefix="sparrow-font-preserve-") as name:
            root = Path(name)
            runtime, env = make_isolated_env(root, mode="font-preserve")
            state_dir = Path(env["XDG_STATE_HOME"]) / "sparrow-shell"
            state_dir.mkdir(parents=True, exist_ok=True)
            (state_dir / "flags.json").write_text(json.dumps({
                "shellStyle": "studio",
                "uiFont": "Inter Black",
                "musicViz": False,
            }))
            cmd = ["dbus-run-session", "--", "qs", "--no-color", "-p", str(runtime / "smoke_dual_style.qml")]
            res = subprocess.run(cmd, env=env, text=True, capture_output=True, timeout=30)
            log = res.stdout + res.stderr
            self.assertEqual(res.returncode, 0, log)
            self.assertIn("FONT_PRESERVE_PASS", log, log)
            self.assertNotIn("FONT_PRESERVE_FAIL", log, log)


if __name__ == "__main__":
    unittest.main()
