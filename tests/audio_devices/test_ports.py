import importlib.util
from pathlib import Path
import unittest
from unittest.mock import patch

script = Path(__file__).resolve().parents[2] / "quickshell/sparrow/scripts/audio-port-availability.py"
spec = importlib.util.spec_from_file_location("audio_ports", script)
audio = importlib.util.module_from_spec(spec)
spec.loader.exec_module(audio)


class AudioPorts(unittest.TestCase):
    def test_only_confirmed_disconnected_onboard_ports_are_hidden(self):
        def row(name, status, kind, group=""):
            return {"name": name, "properties": {"device.api": "alsa", "device.bus": "pci"},
                    "active_port": "jack", "ports": [
                {"name": "jack", "availability": status, "type": kind, "availability_group": group}]}

        hdmi = row("alsa_output.pci-test.HiFi__HDMI1__sink", "not available", "HDMI")
        headset = row("alsa_input.pci-test.HiFi__Mic2__source", "not available", "Mic", "Headset Mic")
        external = [
            row("alsa_input.usb-test", "not available", "Mic", "Headset Mic"),
            row("bluez_output.test", "not available", "Headphones"),
            row("alsa_output.pci-second", "available", "HDMI"),
            row("alsa_input.pci-second", "availability unknown", "Mic", "internal"),
            row("alsa_output.pci-third", "not available", "Speaker"),
            {"name": "alsa_output.pci-malformed", "ports": None},
        ]
        names, labels = audio.port_metadata([hdmi, headset, *external])
        self.assertEqual(names, [hdmi["name"], headset["name"]])
        self.assertEqual(labels, {headset["name"]: "Headset microphone"})

    def test_multiport_and_unrecognized_hardware_are_kept(self):
        def row(name, ports, properties=None):
            return {"name": name, "active_port": "hdmi", "ports": [
                {"name": "hdmi", "type": "HDMI", "availability": "not available"},
                *ports], "properties": properties if properties is not None
                    else {"device.api": "alsa", "device.bus": "pci"}}

        prefix = "alsa_output.pci-test."
        disconnected = row(prefix + "all-off", [
            {"name": "other", "availability": "not available"}])
        rows = [disconnected,
                row(prefix + "available", [{"name": "other", "availability": "available"}]),
                row(prefix + "unknown", [{"name": "other", "availability": "unknown"}]),
                row(prefix + "malformed", [{"name": "other"}]),
                row(prefix + "unknown-system", [], {}),
                row(prefix + "remote", [], {"device.api": "tunnel", "device.bus": "pci"}),
                row(prefix + "usb", [], {"device.api": "alsa", "device.bus": "usb"}),
                row(prefix + "monitor", [], {"device.api": "alsa", "device.bus": "pci",
                                             "device.class": "monitor"}),
                row(prefix + "output.monitor", [])]
        self.assertEqual(audio.port_metadata(rows), ([disconnected["name"]], {}))

    def test_partial_or_invalid_snapshot_is_never_a_valid_empty_filter(self):
        import subprocess
        import json
        valid = [{"name": "alsa_input.pci-test.mic", "properties": {"device.api": "alsa",
                  "device.bus": "pci"}, "active_port": "headset", "ports": [
                  {"name": "headset", "type": "Mic", "availability": "not available",
                   "availability_group": "Headset Mic"}]}]
        with patch.object(audio.subprocess, "run", side_effect=[
                subprocess.CompletedProcess([], 0, "[]"),
                subprocess.CompletedProcess([], 0, json.dumps(valid)),
                subprocess.CalledProcessError(1, ["pactl"]),
                subprocess.CompletedProcess([], 0, "{invalid")]):
            first = audio.snapshot()
            self.assertEqual(first["labels"], {valid[0]["name"]: "Headset microphone"})
            self.assertTrue(first["ok"])
            self.assertEqual(audio.snapshot(), {"ok": False})
