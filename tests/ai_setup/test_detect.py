#!/usr/bin/env python3
"""AI setup detector against fake tools in a temporary HOME. Nothing real runs."""
import importlib.util
import json
import os
import tempfile
import unittest
from pathlib import Path
from unittest import mock

SCRIPTS = Path(__file__).resolve().parents[2] / "quickshell/sparrow/scripts"
spec = importlib.util.spec_from_file_location("ai_setup", SCRIPTS / "ai-setup.py")
ai_setup = importlib.util.module_from_spec(spec)
spec.loader.exec_module(ai_setup)


class Detect(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.home = Path(temp.name)
        self.bin = self.home / "bin"
        self.bin.mkdir()
        self.log = self.home / "calls"
        env = {"HOME": str(self.home), "PATH": str(self.bin), "XDG_DATA_DIRS": str(self.home / "none")}
        patcher = mock.patch.dict(os.environ, env, clear=True)
        patcher.start()
        self.addCleanup(patcher.stop)
        adapter = ai_setup.paseo_adapter()
        # Keep a system-wide Paseo install out of the fixture.
        adapter.find_cli = lambda: None
        self.adapter = adapter
        patcher = mock.patch.object(ai_setup, "paseo_adapter", return_value=adapter)
        patcher.start()
        self.addCleanup(patcher.stop)

    def tool(self, name, body, path=None):
        target = (path or self.bin) / name
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_text(f'#!/bin/sh\necho "{name} $*" >> "{self.log}"\n{body}\n')
        target.chmod(0o755)
        return target

    def calls(self):
        return sorted(self.log.read_text().splitlines()) if self.log.exists() else []

    def test_fresh_machine_has_nothing_and_runs_nothing(self):
        result = ai_setup.detect()
        self.assertFalse(result["npm"])
        for name in ("codex", "claude", "agy"):
            self.assertEqual((result[name]["present"], result[name]["login"]), (False, ""))
        self.assertEqual(result["paseo"], {"cli": False, "desktop": False, "daemon": "unknown", "shim": False})
        self.assertFalse(result["tailscale"]["present"])
        self.assertEqual(self.calls(), [])

    def test_full_machine_only_runs_status_commands_and_keeps_no_output(self):
        self.tool("codex", 'echo "Logged in using ChatGPT" >&2')
        self.tool("claude", """echo '{"loggedIn": true, "authMethod": "claude.ai", "email": "me@example.com"}'""")
        self.tool("agy", 'case "$*" in *--help*) echo "--status" ;; esac')
        # Found in the user prefix even though PATH does not list it.
        self.tool("tailscale", """echo '{"BackendState": "Running", "Self": {"DNSName": "box.ts.net"}}'""",
                  self.home / ".local/bin")
        cli = self.tool("paseo-cli", """echo '{"localDaemon": "running", "connectedDaemon": "reachable"}'""")
        self.adapter.find_cli = lambda: str(cli)
        result = ai_setup.detect()
        self.assertEqual([result[n]["login"] for n in ("codex", "claude", "agy")], ["in"] * 3)
        self.assertEqual(result["paseo"]["daemon"], "running")
        self.assertEqual(result["tailscale"]["state"], "connected")
        for secret in ("example.com", "ts.net"):
            self.assertNotIn(secret, json.dumps(result))
        self.assertEqual(self.calls(), sorted([
            "codex login status", "claude auth status --json", "agy login --help",
            "agy login --status", "tailscale status --json", "paseo-cli status --json"]))

    def test_partial_signed_out_offline_and_unknown(self):
        self.tool("codex", 'echo "Not logged in" >&2; exit 1')
        self.tool("claude", """echo '{"loggedIn": false}'; exit 1""")
        self.tool("agy", "echo old-version")
        self.tool("tailscale", "echo 'failed to connect' >&2; exit 1")
        cli = self.tool("paseo-cli", "exit 1")
        self.adapter.find_cli = lambda: str(cli)
        result = ai_setup.detect()
        self.assertEqual([result[n]["login"] for n in ("codex", "claude", "agy")], ["out", "out", "unknown"])
        self.assertNotIn("agy login --status", self.calls())   # would start a sign-in on old builds
        self.assertEqual(result["paseo"]["daemon"], "offline")
        self.assertEqual(result["tailscale"]["state"], "stopped")

    def test_api_key_sign_in_is_flagged(self):
        self.tool("codex", 'echo "Logged in using an API key - sk-abc" >&2')
        os.environ["ANTHROPIC_API_KEY"] = "secret-value"
        result = ai_setup.detect()
        self.assertEqual(result["codex"]["login"], "apikey")
        self.assertTrue(result["claude"]["apiKeyEnv"])
        self.assertNotIn("secret-value", json.dumps(result))
        self.assertNotIn("sk-", json.dumps(result))

    def test_direct_command_skips_the_desktop_shim(self):
        self.tool("paseo", "exit 0", self.home / ".local/bin")
        cli = self.tool("paseo", "exit 1", self.home / ".npm-global/bin")
        self.adapter.find_cli = lambda: str(cli)
        self.assertEqual(ai_setup.detect()["paseo"]["command"], "~/.npm-global/bin/paseo")

    def test_unrelated_paseo_command_is_a_shim(self):
        self.tool("paseo", "exit 0")
        self.assertTrue(ai_setup.detect()["paseo"]["shim"])
        self.assertEqual(self.calls(), [])   # the app is never launched


if __name__ == "__main__":
    unittest.main()
