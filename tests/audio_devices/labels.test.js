const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const context = {};
require("node:vm").runInNewContext(fs.readFileSync(path.join(__dirname,
    "../../quickshell/sparrow/AudioDeviceLabels.js"), "utf8"), context);
const { label, visible } = context;
for (const [fragment, description, expected] of [
    ["Speaker__sink", "Intel Speaker", "Built-in speakers"],
    ["Headphones__sink", "Intel Headphones", "Wired headphones"],
    ["HDMI3__sink", "Intel HDMI", "HDMI / DisplayPort 3"],
    ["Mic1__source", "Intel Digital Microphone", "Built-in microphone"],
    ["Mic2__source", "Intel Stereo Microphone", "Intel Stereo Microphone"],
]) {
    const name = "alsa_output.pci-example.HiFi__" + fragment;
    assert.equal(label(name, description, {}), expected);
}
assert.equal(label("alsa_input.pci-example.HiFi__Mic2__source", "Intel Stereo Microphone",
    {"alsa_input.pci-example.HiFi__Mic2__source": "Headset microphone"}), "Headset microphone");
assert.equal(label("alsa_output.usb-example", "USB speakers", {}), "USB speakers");
assert.equal(visible("hdmi", "speakers", null, ["hdmi"]), false);
assert.equal(visible("hdmi", "hdmi", null, ["hdmi"]), true);
assert.equal(visible("hdmi", "speakers", "hdmi", ["hdmi"]), true);
assert.equal(visible("hdmi", "speakers", null, []), true);
