#!/usr/bin/env python3
"""Read disconnected onboard audio ports for Sparrow's picker; never change routing."""

import json
import subprocess


def port_metadata(rows):
    names, labels = [], {}
    for row in rows:
        if not isinstance(row, dict):
            continue
        name = row.get("name")
        # Only onboard ALSA card nodes; leave USB/Bluetooth and virtual routes alone.
        props = row.get("properties")
        if (not isinstance(name, str)
                or not name.startswith(("alsa_input.pci-", "alsa_output.pci-"))
                or name.endswith(".monitor")
                or not isinstance(props, dict)
                or props.get("device.api") != "alsa"
                or props.get("device.bus") != "pci"
                or props.get("device.class") == "monitor"):
            continue
        ports = row.get("ports")
        active = row.get("active_port")
        if not isinstance(ports, list) or not isinstance(active, str):
            continue
        for port in ports:
            if not isinstance(port, dict) or port.get("name") != active:
                continue
            if port.get("availability_group") == "Headset Mic":
                labels[name] = "Headset microphone"
            if (port.get("availability") == "not available"
                    and all(isinstance(other, dict)
                            and other.get("availability") == "not available"
                            for other in ports)
                    and (port.get("type") in ("HDMI", "Headphones")
                         or port.get("availability_group") == "Headset Mic")):
                names.append(name)
            break
    return names, labels


def snapshot():
    disconnected, labels = [], {}
    for kind in ("sinks", "sources"):
        try:
            result = subprocess.run(["pactl", "--format=json", "list", kind], capture_output=True,
                                    text=True, timeout=1.5, check=True)
            data = json.loads(result.stdout)
        except (OSError, ValueError, subprocess.SubprocessError):
            return {"ok": False}
        if not isinstance(data, list):
            return {"ok": False}
        names, found_labels = port_metadata(data)
        disconnected.extend(names)
        labels.update(found_labels)
    return {"ok": True, "disconnected": disconnected, "labels": labels}


if __name__ == "__main__":
    print(json.dumps(snapshot()))
