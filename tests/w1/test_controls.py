"""Focused W1 lane B tests for VFader, ScrubValue, GlyphIcon, and SysmonSurface.

Runs:
1. Static contract checks against the four QML files.
2. Qt 6 qmllint on all four files.
3. Offscreen qmltestrunner behavioral fixtures using temporary stub Singletons
   (never touches live desktop state, XDG config, or Quickshell services).
"""

from __future__ import annotations

import os
import re
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

REPO = Path(__file__).resolve().parents[2]
SPARROW = REPO / "quickshell" / "sparrow"
LANE_B_FILES = [
    SPARROW / "VFader.qml",
    SPARROW / "ScrubValue.qml",
    SPARROW / "GlyphIcon.qml",
    SPARROW / "SysmonSurface.qml",
]
QMLLINT = Path("/usr/lib/qt6/bin/qmllint")
QMLTESTRUNNER = Path("/usr/lib/qt6/bin/qmltestrunner")

STUB_THEME = """\
pragma Singleton
import QtQuick

QtObject {
    property bool studio: false
    readonly property color styleGroupBg: studio ? Qt.alpha(cream, 0.05) : "transparent"
    readonly property color styleGroupBorder: studio ? "transparent" : hairSoft
    readonly property color trackBg: threadBg
    readonly property color focusRing: onGlow
    function px(base, scale, floor) { return Math.max(floor, base * scale); }
    readonly property string font: "Sans"
    readonly property color cream: "#f4ddd4"
    readonly property color bright: "#fff6f0"
    readonly property color primaryText: cream
    readonly property color secondaryText: "#d8bdb3"
    readonly property color mutedText: "#9c8f80"
    readonly property color sectionText: "#d8bdb3"
    readonly property color accentText: "#f5bd6f"
    readonly property color dim: "#8a7d74"
    readonly property color subtle: "#b9a99e"
    readonly property color iconDim: "#cdbfb4"
    readonly property color onGlow: "#f5bd6f"
    readonly property color vermLit: "#f5bd6f"
    readonly property color vermBurn: "#633f00"
    readonly property color vermDim: "#5d4035"
    readonly property color vermDimDeep: "#130d09"
    readonly property color tickRest: "#cbb6a3"
    readonly property color tileBg: "#18120b"
    readonly property color hair: Qt.alpha(cream, 0.13)
    readonly property color hairSoft: Qt.alpha(cream, 0.08)
    readonly property color threadBg: Qt.alpha(cream, 0.13)
}
"""

STUB_MOTION = """\
pragma Singleton
import QtQuick

QtObject {
    readonly property real mult: 0
    readonly property int fast: 0
    readonly property real rSmall: 7
}
"""

STUB_SYSMON = """\
pragma Singleton
import QtQuick

QtObject {
    property bool open: false
    property int cpu: 0
    property int cpuTemp: -1
    property bool hasGpu: false
    property int gpu: 0
    property int gpuTemp: -1
    property bool hasVram: false
    property real vramUsedGb: 0
    property real vramTotalGb: 0
    property real memUsedGb: 0
    property real memTotalGb: 0
    property int memPct: 0
    property real swapUsedGb: 0
    property real swapTotalGb: 0
    property real netDown: 0
    property real netUp: 0
    property int diskPct: 0
    property string uptime: ""
}
"""

STUB_QMLLDIR = """\
singleton Theme 1.0 Theme.qml
singleton Motion 1.0 Motion.qml
singleton Sysmon 1.0 Sysmon.qml
"""

STUB_PILL_SURFACE = """\
import QtQuick

Item {
    property real s: 1
    property bool active: false
    property bool open: false
    property real mTop: 0
    property real mLeft: 0
    property real mRight: 0
    property real mBottom: 0
    property string ameForm: "off"
    property point amePoint: Qt.point(0, 0)
    width: 380
}
"""

TEST_QML = """\
import QtQuick
import QtTest
import "Singletons"

TestCase {
    name: "W1LaneBControls"
    visible: true
    when: windowShown
    width: 400
    height: 300

    VFader {
        id: fader
        x: 50
        y: 30
        s: 0.85
        icon: "speaker"
        value: 0.5
        valueLabel: "50%"
        subLabel: "Volume"
        focused: false
    }

    ScrubValue {
        id: scrub
        s: 0.85
        value: 10
        from: 0
        to: 20
        step: 2
        decimals: 0
        unit: "px"
        openValue: 10
    }

    GlyphIcon {
        id: glyphKnown
        name: "speaker"
        width: 18
        height: 18
    }

    GlyphIcon {
        id: glyphUnknown
        name: "does-not-exist"
        width: 18
        height: 18
    }

    GlyphIcon {
        id: glyphProto
        name: "toString"
        width: 18
        height: 18
    }

    GlyphIcon {
        id: glyphEmpty
        name: ""
        width: 18
        height: 18
    }

    SysmonSurface {
        id: sysmon
        s: 0.85
        active: true
    }

    SignalSpy { id: faderMoved; target: fader; signalName: "moved" }
    SignalSpy { id: faderCommitted; target: fader; signalName: "committed" }
    SignalSpy { id: scrubEdited; target: scrub; signalName: "edited" }

    function init() {
        fader.enabled = true;
        fader.value = 0.5;
        fader.valueLabel = "50%";
        fader.focused = false;
        faderMoved.clear();
        faderCommitted.clear();

        scrub.enabled = true;
        scrub.value = 10;
        scrub.from = 0;
        scrub.to = 20;
        scrub.step = 2;
        scrub.decimals = 0;
        scrub.openValue = 10;
        scrubEdited.clear();

        Sysmon.hasGpu = false;
        Sysmon.hasVram = false;
        Sysmon.cpuTemp = -1;
        Sysmon.gpuTemp = -1;
        Sysmon.memTotalGb = 0;
        Sysmon.vramTotalGb = 0;
        Sysmon.uptime = "";
    }

    function test_vfader_step_and_clamp() {
        fader.step(10);
        compare(faderMoved.count, 1);
        compare(faderCommitted.count, 1);
        fuzzyCompare(faderMoved.signalArguments[0][0], 0.6, 0.0001);

        fader.value = 0.98;
        fader.step(20);
        fuzzyCompare(faderMoved.signalArguments[1][0], 1.0, 0.0001);

        fader.value = Number.NaN;
        compare(fader.clampedValue, 0);
    }

    function test_vfader_disabled_and_muted() {
        fader.valueLabel = "off";
        verify(fader.muted);
        fader.valueLabel = "muted";
        verify(fader.muted);
        fader.valueLabel = "42%";
        verify(!fader.muted);

        fader.enabled = false;
        fader.step(10);
        compare(faderMoved.count, 0);
        compare(faderCommitted.count, 0);
        verify(!fader.lit);
    }

    function test_vfader_font_floors() {
        verify(fader.readoutSize >= 9);
        verify(fader.subSize >= 9);
        const readout = findChild(fader, "faderReadout");
        verify(readout.visible && readout.opacity > 0);
        verify(!fader.lit);
        compare(readout.text, "50%");
    }

    function test_scrub_snap_and_bump() {
        compare(scrub.snap(11.1), 12);
        compare(scrub.snap(-5), 0);
        compare(scrub.snap(99), 20);
        compare(scrub.snap(Number.NaN), 0);

        // Inverted bounds and invalid step must not produce NaN.
        scrub.from = 20;
        scrub.to = 0;
        scrub.step = 0;
        compare(scrub.snap(10), 10);

        scrub.from = 0;
        scrub.to = 20;
        scrub.step = 2;
        scrub.bump(1);
        compare(scrubEdited.count, 1);
        compare(scrubEdited.signalArguments[0][0], 12);

        scrub.enabled = false;
        scrub.bump(1);
        compare(scrubEdited.count, 1);
    }

    function test_scrub_dirty_and_font_floors() {
        verify(!scrub.dirty);
        scrub.value = 12;
        verify(scrub.dirty);
        verify(scrub.valueSize >= 10.5);
        verify(scrub.unitSize >= 9);
    }

    function test_glyph_fallback_and_proto_safety() {
        verify(glyphKnown.hasGlyph);
        verify(!glyphKnown.isFallback);

        verify(!glyphUnknown.hasGlyph);
        verify(glyphUnknown.isFallback);
        verify(glyphUnknown.g.d.length > 0);

        verify(!glyphProto.hasGlyph);
        verify(glyphProto.isFallback);
        verify(glyphProto.g.d.length > 0);

        verify(!glyphEmpty.hasGlyph);
        verify(!glyphEmpty.isFallback);
        compare(glyphEmpty.g.d, "");
    }

    function test_sysmon_canvas_color_and_floors() {
        verify(sysmon.metaSize >= 9);
        verify(sysmon.headerSize >= 9.5);
        verify(sysmon.statValueSize >= 10.5);
        compare(sysmon.dialKeys.length, 2);
        compare(sysmon.cellKeys.length, 3);

        Sysmon.diskPct = 76;
        Sysmon.swapUsedGb = 2.3;
        Sysmon.swapTotalGb = 8;
        verify(!Theme.studio);
        compare(sysmon.metricValueText("disk"), "76%");
        compare(sysmon.metricValueText("swap"), "2.3");
        Sysmon.hasGpu = true;
        Sysmon.hasVram = true;
        compare(sysmon.dialKeys.length, 3);
        compare(sysmon.cellKeys.length, 4);

        const c = sysmon.canvasColor(Qt.rgba(1, 0, 0, 0.5));
        compare(c, "rgba(255,0,0,0.500)");
    }
}
"""


class TestW1LaneBStatic(unittest.TestCase):
    def test_no_theme_faint_in_lane_b(self) -> None:
        for path in LANE_B_FILES:
            text = path.read_text(encoding="utf-8")
            self.assertNotIn("Theme.faint", text, f"{path.name} still uses Theme.faint")

    def test_no_sub_9px_logical_font_sizes(self) -> None:
        for path in LANE_B_FILES:
            text = path.read_text(encoding="utf-8")
            bad = re.findall(r"font\.pixelSize:\s*(?:[0-8](?:\.\d+)?)\s*\*\s*(?:root\.)?s", text)
            self.assertEqual(bad, [], f"{path.name} has sub-9px base font sizes: {bad}")

    def test_vfader_readout_visible_at_rest_and_tnum(self) -> None:
        text = (SPARROW / "VFader.qml").read_text(encoding="utf-8")
        self.assertIn('font.features: { "tnum": 1 }', text)
        self.assertIsNone(re.search(r"opacity:\s*root\.lit\s*\?\s*1\s*:\s*0(?![.\d])", text))

    def test_sysmon_truthful_labels_and_no_hardcoded_track_rgba(self) -> None:
        text = (SPARROW / "SysmonSurface.qml").read_text(encoding="utf-8")
        self.assertNotIn("Qt.rgba(0.94, 0.88, 0.84, 0.13)", text)
        self.assertIn("Theme.threadBg", text)
        self.assertIn('"Disk (/)"', text)
        self.assertIn('"°C"', text)
        self.assertIn('GB"', text)
        self.assertIn('"—"', text)

    def test_qmllint_clean(self) -> None:
        self.assertTrue(QMLLINT.exists(), f"Missing {QMLLINT}")
        proc = subprocess.run(
            [str(QMLLINT), "-I", str(SPARROW), *(str(p) for p in LANE_B_FILES)],
            capture_output=True,
            text=True,
            check=False,
        )
        self.assertEqual(proc.returncode, 0, proc.stdout + proc.stderr)
        self.assertEqual(proc.stderr.strip(), "", proc.stderr)


class TestW1LaneBQmlRuntime(unittest.TestCase):
    def test_qmltestrunner_offscreen(self) -> None:
        self.assertTrue(QMLTESTRUNNER.exists(), f"Missing {QMLTESTRUNNER}")
        with tempfile.TemporaryDirectory(prefix="sparrow-w1-controls-") as tmp:
            root = Path(tmp)
            sing = root / "Singletons"
            sing.mkdir()
            for path in LANE_B_FILES:
                shutil.copy2(path, root / path.name)
            (root / "Tooltip.qml").write_text(
                "import QtQuick\nItem { property real s; property string placement; "
                "property string title; property string desc; property bool show }\n")
            (root / "PillSurface.qml").write_text(STUB_PILL_SURFACE, encoding="utf-8")
            (sing / "Theme.qml").write_text(STUB_THEME, encoding="utf-8")
            (sing / "Motion.qml").write_text(STUB_MOTION, encoding="utf-8")
            (sing / "Sysmon.qml").write_text(STUB_SYSMON, encoding="utf-8")
            (sing / "qmldir").write_text(STUB_QMLLDIR, encoding="utf-8")
            test_file = root / "tst_controls.qml"
            test_file.write_text(TEST_QML, encoding="utf-8")

            env = {"PATH": os.environ["PATH"], "QT_QPA_PLATFORM": "offscreen",
                   "GSETTINGS_BACKEND": "memory",
                   "DBUS_SYSTEM_BUS_ADDRESS": f"unix:path={root / 'no-system-bus'}"}
            for key in ("HOME", "XDG_CONFIG_HOME", "XDG_DATA_HOME", "XDG_STATE_HOME",
                        "XDG_CACHE_HOME", "XDG_RUNTIME_DIR"):
                directory = root / key.lower()
                directory.mkdir(mode=0o700)
                env[key] = str(directory)
            proc = subprocess.run(
                ["dbus-run-session", "--", str(QMLTESTRUNNER), "-input", str(test_file)],
                capture_output=True,
                text=True,
                env=env,
                check=False,
            )
            self.assertEqual(proc.returncode, 0, proc.stdout + proc.stderr)
            self.assertIn("0 failed", proc.stdout + proc.stderr)


if __name__ == "__main__":
    unittest.main()
