#!/usr/bin/env python3
"""
Isolated offscreen functional & visual verification suite for Sparrow 2.0
dual-style audio/telemetry surfaces (Classic Direction A & Studio Direction B).

Runs with isolated temp HOME/XDG, GSETTINGS_BACKEND=memory, private D-Bus
socket path, QT_QPA_PLATFORM=offscreen, and mocked PipeWire/Devices/Sysmon/
ScreenRec singletons. Never touches live user config, services, or hardware.
"""

import os
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parents[2]
SPARROW_DIR = REPO_ROOT / "quickshell" / "sparrow"


# Shared stub singletons and Quickshell.Services.Pipewire mock module.
MOCK_THEME_QML = """pragma Singleton
import QtQuick
QtObject {
    property string shellStyle: "classic"
    readonly property bool studio: shellStyle === "studio"
    readonly property color styleGroupBg: studio ? Qt.alpha(cream, 0.048) : "transparent"
    readonly property color styleGroupBorder: studio ? "transparent" : hairSoft
    readonly property bool isLight: false
    readonly property color cream: "#f0e5d9"
    readonly property color bright: "#fbf3eb"
    readonly property color primaryText: "#f0e5d9"
    readonly property color secondaryText: "#c2b3a5"
    readonly property color mutedText: "#9f9082"
    readonly property color sectionText: "#c2b3a5"
    readonly property color subtle: "#b8a89a"
    readonly property color dim: "#9f9082"
    readonly property color faint: "#6f645b"
    readonly property color iconDim: "#c2b3a5"
    readonly property color onGlow: studio ? "#dcc2aa" : "#d6bca4"
    readonly property color accentFill: studio ? "#dcc2aa" : "#d6bca4"
    readonly property color accentFillInk: "#191614"
    readonly property color accentText: "#dcc2aa"
    readonly property color verm: "#c98d7e"
    readonly property color vermLit: studio ? "#dcc2aa" : "#d6bca4"
    readonly property color vermDeep: "#9e6b5e"
    readonly property color vermBurn: "#b89b82"
    readonly property color vermDim: "#6f5d4e"
    readonly property color vermDimDeep: "#3a322c"
    readonly property color flameGlow: "#dcc2aa"
    readonly property color tickRest: "#8c7e72"
    readonly property color trackBg: Qt.alpha(cream, 0.18)
    readonly property color threadBg: Qt.alpha(cream, 0.14)
    readonly property color hair: Qt.alpha(cream, 0.12)
    readonly property color hairSoft: Qt.alpha(cream, 0.08)
    readonly property color border: Qt.alpha(cream, 0.12)
    readonly property color tileBg: "#211d1a"
    readonly property color cardTop: "#1f1c19"
    readonly property color cardBot: "#171514"
    readonly property color frameBg: Qt.alpha(cream, 0.06)
    readonly property color frameBorder: Qt.alpha(cream, 0.12)
    readonly property color shadow: Qt.rgba(0, 0, 0, 0.55)
    readonly property color focusRing: Qt.alpha(onGlow, 0.9)
    readonly property string font: "Inter"
    function px(base, s, floor) {
        return Math.max(floor, Math.round(base * s * 2) / 2);
    }
}
"""

MOCK_FLAGS_QML = """pragma Singleton
import QtQuick
QtObject {
    property string shellStyle: "classic"
    property bool dnd: false
    property bool keepAwake: false
    property string nightLightMode: "off"
    property int recordCountdown: 3
    property int recordFps: 60
    property string recordQuality: "high"
    property bool recordCursor: true
    property bool recordMic: true
    property bool recordDesktop: true
    property string recordDir: "/tmp/sparrow-test-rec"
}
"""

MOCK_MOTION_QML = """pragma Singleton
import QtQuick
QtObject {
    readonly property int fast: 0
    readonly property int standard: 0
    readonly property real mult: 0
    readonly property int easeStandard: Easing.OutCubic
    readonly property real rSmall: 6
}
"""

MOCK_DEVICES_QML = """pragma Singleton
import QtQuick
QtObject {
    property var ddcMonitors: [
        { bus: "1", label: "GN05", brightness: 82 },
        { bus: "4", label: "PL2770H", brightness: 65 }
    ]
    property bool brightnessctlAvailable: false
    property bool vibranceAvailable: false
    property int vibrance: 50
    property var calls: []
    function detect() {}
    function setBrightness(bus, pct) { calls.push("ddc:" + bus + ":" + pct); }
    function setBacklight(pct) { calls.push("bl:" + pct); }
    function setVibrance(v) { calls.push("vib:" + v); }
}
"""

MOCK_BACKLIGHT_QML = """pragma Singleton
import QtQuick
QtObject {
    property bool present: false
    property real brightness: 0.72
    signal changed()
}
"""

MOCK_NIGHTLIGHT_QML = """pragma Singleton
import QtQuick
QtObject {
    property bool available: true
    property bool enabled: false
    property string unavailableReason: ""
    function probe() {}
    function setMode(m) { enabled = (m === "on"); }
}
"""

MOCK_SYSMON_QML = """pragma Singleton
import QtQuick
QtObject {
    property bool open: false
    property bool hasGpu: true
    property bool hasVram: true
    property int cpu: 10
    property int gpu: 15
    property int memPct: 37
    property real memUsedGb: 11.0
    property real memTotalGb: 30.0
    property int cpuTemp: 60
    property int gpuTemp: 54
    property string uptime: "0d 13:09"
    property real netDown: 0.8
    property real netUp: 0.0
    property int diskPct: 76
    property real swapUsedGb: 2.3
    property real swapTotalGb: 8.0
    property real vramUsedGb: 1.9
    property real vramTotalGb: 16.0
}
"""

MOCK_SCREENREC_QML = """pragma Singleton
import QtQuick
QtObject {
    property bool recorderOpen: false
    property bool recording: false
    property bool counting: false
    property bool ownsRecorder: false
    property bool externalRecording: false
    property bool canStop: true
    property int countdown: 0
    property int fps: 60
    property string quality: "high"
    property bool captureCursor: true
    property bool micOn: true
    property bool desktopOn: true
    property bool folderPickerOpen: false
    property bool replayAvailable: true
    property bool replayActive: true
    property bool replayBusy: false
    property string replayFeedback: ""
    property string captureTarget: "Display 1 · GN05"
    property string home: "/home/test"
    property string outDir: "/home/test/Videos/Recordings"
    property var monitors: [
        { name: "DP-1", w: 2560, h: 1440 },
        { name: "HDMI-A-1", w: 1920, h: 1080 }
    ]
    property var recent: []
    property int recentCount: 0
    property var replayCalls: []
    function refreshRecent() {}
    function prepareScreen(name) {}
    function prepareWindow() {}
    function stop() { recording = false; }
    function cancel() { counting = false; }
    function openDir() {}
    function openFile(p) {}
    function clearRecent() {}
    function setOutputDirectory(d) { outDir = d; }
    function replayAction(act) { replayCalls.push(act); }
}
"""

MOCK_PW_TYPE_QML = """pragma Singleton
import QtQuick
QtObject {
    readonly property int AudioOutStream: 1
    readonly property int AudioInStream: 2
}
"""

MOCK_PIPEWIRE_QML = """pragma Singleton
import QtQuick
QtObject {
    property var defaultAudioSink: null
    property var defaultAudioSource: null
    property var preferredDefaultAudioSink: null
    property var preferredDefaultAudioSource: null
    property var nodes: QtObject { property var values: [] }
    onPreferredDefaultAudioSinkChanged: {
        if (preferredDefaultAudioSink) defaultAudioSink = preferredDefaultAudioSink;
    }
    onPreferredDefaultAudioSourceChanged: {
        if (preferredDefaultAudioSource) defaultAudioSource = preferredDefaultAudioSource;
    }
}
"""

MOCK_PW_TRACKER_QML = """import QtQuick
Item {
    property var objects: []
}
"""

MOCK_PILL_SURFACE_QML = """import QtQuick
Item {
    property real s: 1
    property bool open: true
    property bool active: true
    property real mTop: 0
    property real mLeft: 0
    property real mRight: 0
    property real mBottom: 0
    property string ameForm: "off"
    property point amePoint: Qt.point(0, 0)
    signal requestClose()
    default property alias contentData: inner.data
    Item {
        id: inner
        anchors.fill: parent
        anchors.topMargin: parent.mTop * parent.s
        anchors.leftMargin: parent.mLeft * parent.s
        anchors.rightMargin: parent.mRight * parent.s
        anchors.bottomMargin: parent.mBottom * parent.s
    }
}
"""

MOCK_TOOLTIP_QML = """import QtQuick
Item {
    objectName: "fixtureTooltip"
    property real s: 1
    property string placement: "below"
    property string title: ""
    property string desc: ""
    property bool show: false
    visible: false
}
"""

MOCK_ACTION_BUTTON_QML = """import QtQuick
import "Singletons"
Rectangle {
    property real s: 1
    property bool compact: false
    property string text: ""
    signal clicked()
    height: Math.max(22, 24 * s)
    width: Math.max(58 * s, lbl.implicitWidth + 18 * s)
    radius: Theme.studio ? height / 2 : 7 * s
    color: enabled ? (Theme.studio ? Qt.alpha(Theme.cream, 0.08) : Theme.frameBg) : "transparent"
    border.width: Theme.studio ? 0 : 1
    border.color: Theme.hairSoft
    Text {
        id: lbl
        anchors.centerIn: parent
        text: parent.text
        color: parent.enabled ? Theme.primaryText : Theme.mutedText
        font.family: Theme.font
        font.pixelSize: Theme.px(10, parent.s, 9)
        font.weight: Font.Medium
    }
    MouseArea {
        anchors.fill: parent
        enabled: parent.enabled
        onClicked: parent.clicked()
    }
}
"""

MOCK_CLIPPING_RECT_QML = """import QtQuick
Rectangle {
    clip: true
}
"""

MOCK_LINK_TOGGLE_QML = """import QtQuick
import "Singletons"
Rectangle {
    property real s: 1
    property bool on: false
    signal toggled()
    width: 30 * s
    height: 16 * s
    radius: height / 2
    color: on ? Theme.onGlow : Theme.trackBg
    Rectangle {
        x: parent.on ? parent.width - width - 2 * parent.s : 2 * parent.s
        anchors.verticalCenter: parent.verticalCenter
        width: 12 * parent.s
        height: 12 * parent.s
        radius: width / 2
        color: Theme.bright
    }
    MouseArea { anchors.fill: parent; onClicked: parent.toggled() }
}
"""

MOCK_WHEEL_SCROLLER_QML = """import QtQuick
Item {
    property var flick: null
    property real s: 1
}
"""

MOCK_DISPLAY_PICKER_QML = """import QtQuick
import "Singletons"
Rectangle {
    property real s: 1
    property real labelWidth: 0
    property string label: ""
    property var options: []
    property var value: ""
    property bool open: false
    signal picked(var value)
    signal requestToggle()
    implicitHeight: 24 * s
    radius: 7 * s
    color: Theme.frameBg
    border.width: 1
    border.color: Theme.hairSoft
    Text {
        anchors.centerIn: parent
        text: String(parent.value)
        color: Theme.primaryText
        font.pixelSize: 10 * parent.s
    }
}
"""

TEST_HARNESS_QML = """
import QtQuick
import QtQuick.Window
import QtTest
import Quickshell.Services.Pipewire
import "Singletons"

Window {
    id: win
    width: 960
    height: 760
    visible: true
    color: "#221e1b"

    property string shotDir: ""
    property int step: 0
    TestCase { id: input; when: false }

    function fail(msg) {
        console.error("TEST_FAIL: " + msg);
        Qt.exit(1);
    }

    function assert(cond, msg) {
        if (!cond) fail(msg);
    }

    function mkAudio(vol, muted) {
        return Qt.createQmlObject('import QtQuick; QtObject { property real volume: ' + vol + '; property bool muted: ' + (muted ? "true" : "false") + ' }', win);
    }

    function mkNode(opts) {
        const obj = Qt.createQmlObject('import QtQuick; QtObject { property bool ready: true; property bool isSink: false; property bool isStream: false; property int type: 0; property string name: ""; property string nickname: ""; property string description: ""; property var properties: ({}); property var audio: null }', win);
        obj.isSink = !!opts.isSink;
        obj.isStream = !!opts.isStream;
        obj.type = opts.type || 0;
        obj.name = opts.name || "";
        obj.nickname = opts.nickname || "";
        obj.description = opts.description || "";
        obj.properties = opts.properties || ({});
        obj.audio = opts.audio || null;
        return obj;
    }

    Component.onCompleted: {
        const out1 = mkNode({ isSink: true, name: "alsa_output.btd700", description: "BTD 700 Analog", audio: mkAudio(0.78, false) });
        const out2 = mkNode({ isSink: true, name: "alsa_output.hdmi", description: "HDMI Display Audio with a Very Long Monitor Name", audio: mkAudio(0.55, false) });
        const in1 = mkNode({ isSink: false, name: "alsa_input.yetigx", description: "Yeti GX Mono", audio: mkAudio(1.0, false) });
        const mon = mkNode({ isSink: false, name: "alsa_output.btd700.monitor", description: "Monitor of BTD 700", audio: mkAudio(1.0, false) });

        const sPlay1 = mkNode({ isStream: true, type: 1, name: "firefox-1", properties: { "application.name": "Firefox", "media.name": "Twitch · Live" }, audio: mkAudio(0.85, false) });
        const sPlay2 = mkNode({ isStream: true, type: 1, name: "firefox-2", properties: { "application.name": "Firefox", "media.name": "MDN Web Docs — AudioContext Reference" }, audio: mkAudio(0.40, false) });
        const sFallback = mkNode({ isStream: true, type: 1, name: "raw-node-3", description: "Fallback Player", properties: {}, audio: mkAudio(0.60, false) });
        const sCapDesktop = mkNode({ isStream: true, type: 2, name: "gsr-desktop", properties: { "application.name": "Screen Recorder", "stream.capture.sink": "true" }, audio: mkAudio(1.0, false) });
        const sCapMic = mkNode({ isStream: true, type: 2, name: "gsr-mic", properties: { "application.name": "Screen Recorder" }, audio: mkAudio(0.90, false) });
        const sPassive = mkNode({ isStream: true, type: 2, name: "cava", properties: { "application.name": "Audio Visualizer", "media.name": "cava", "node.passive": "true" }, audio: mkAudio(1.0, false) });
        const sPass = mkNode({ isStream: true, type: 1, name: "hdmi-pass", properties: { "application.name": "mpv", "stream.is-passthrough": "true" }, audio: mkAudio(1.0, false) });

        Pipewire.defaultAudioSink = out1;
        Pipewire.defaultAudioSource = in1;
        Pipewire.nodes.values = [out1, out2, in1, mon, sPlay1, sPlay2, sFallback, sCapDesktop, sCapMic, sPassive, sPass];
    }

    // Visual showcase board rendered at 85% native scale
    Item {
        id: board
        width: 900
        height: 690
        anchors.centerIn: parent

        Rectangle {
            anchors.fill: parent
            color: Theme.studio ? "#1e1a17" : "#241f1b"
        }

        Column {
            anchors.fill: parent
            anchors.margins: 20
            spacing: 14

            Text {
                text: (Theme.studio ? "STUDIO (DIRECTION B)" : "CLASSIC (DIRECTION A)") + " — NATIVE 85% SCALE (" + (mixerSys.appsView ? "APPS VIEW" : "SYSTEM VIEW") + ")"
                color: "#d9cdc0"
                font.family: Theme.font
                font.pixelSize: 12
                font.weight: Font.DemiBold
                font.letterSpacing: 1.2
            }

            Row {
                spacing: 18

                // Mixer card (fixed 214*s like Pill.qml)
                Rectangle {
                    width: Math.round((Theme.studio ? 480 : 93 * Math.max(4, mixerSys.faderCount)) * mixerSys.s)
                    height: mixerSys.preferredPanelHeight
                    radius: Theme.studio ? 15 : 13
                    color: Theme.studio ? "#171514" : "#1b1816"
                    border.width: 1
                    border.color: Theme.studio ? Qt.rgba(1, 0.96, 0.92, 0.095) : Qt.rgba(1, 0.95, 0.89, 0.11)

                    Mixer {
                        id: mixerSys
                        anchors.fill: parent
                        s: 0.85
                        open: true
                        active: true
                    }
                }

                // Sysmon card (dynamic height like Pill.qml)
                Rectangle {
                    width: Math.round(392 * 0.85)
                    height: sysmon.implicitHeight + Math.round(33 * 0.85)
                    radius: Theme.studio ? 15 : 13
                    color: Theme.studio ? "#171514" : "#1b1816"
                    border.width: 1
                    border.color: Theme.studio ? Qt.rgba(1, 0.96, 0.92, 0.095) : Qt.rgba(1, 0.95, 0.89, 0.11)

                    SysmonSurface {
                        id: sysmon
                        anchors.fill: parent
                        s: 0.85
                        open: true
                        active: true
                    }
                }
            }

            Row {
                spacing: 18

                // Mixer Apps card
                Rectangle {
                    width: Math.round((Theme.studio ? 480 : 93 * Math.max(4, mixerApps.faderCount)) * mixerApps.s)
                    height: mixerApps.preferredPanelHeight
                    radius: Theme.studio ? 15 : 13
                    color: Theme.studio ? "#171514" : "#1b1816"
                    border.width: 1
                    border.color: Theme.studio ? Qt.rgba(1, 0.96, 0.92, 0.095) : Qt.rgba(1, 0.95, 0.89, 0.11)

                    Mixer {
                        id: mixerApps
                        anchors.fill: parent
                        s: 0.85
                        open: true
                        active: true
                        appsView: true
                    }
                }

                // Recorder card
                Rectangle {
                    width: Math.round(384 * 0.85)
                    height: recorder.implicitHeight + Math.round(33 * 0.85)
                    radius: Theme.studio ? 15 : 13
                    color: Theme.studio ? "#171514" : "#1b1816"
                    border.width: 1
                    border.color: Theme.studio ? Qt.rgba(1, 0.96, 0.92, 0.095) : Qt.rgba(1, 0.95, 0.89, 0.11)

                    Recorder {
                        id: recorder
                        anchors.fill: parent
                        s: 0.85
                        open: true
                        active: true
                    }
                }
            }

            Row {
                spacing: 14
                ScrubValue {
                    id: scrub
                    s: 0.85
                    value: 12
                    from: 0
                    to: 32
                    step: 2
                    unit: "px"
                }
                PillValueControl {
                    id: pillCtrl
                    s: 0.85
                    value: 0.85
                    from: 0.75
                    to: 1.5
                    decimals: 2
                    unit: "x"
                    options: [
                        { label: "85%", value: 0.85 },
                        { label: "100%", value: 1.0 },
                        { label: "125%", value: 1.25 }
                    ]
                }
                VFader {
                    id: testVFader
                    s: 0.85
                    width: 48
                    height: 110
                    icon: "speaker"
                    subLabel: "Test"
                    value: NaN
                    valueLabel: "—"
                }
                HFader {
                    id: testHFader
                    s: 0.85
                    width: 180
                    value: 1.8
                }
            }
        }
    }

    /* Apps view: [playback, capture, capture selected]. */
    property var cases: [[0,0,false], [1,0,false], [2,0,false], [0,1,true], [1,1,false], [1,1,true],
        [9,0,false], [9,3,false], [9,3,true], [2,1,false]]
    property int caseIndex: 0
    property int matrixIndex: 0
    property bool capturingApps: false
    property var matrix: [
        ["classic",0.85], ["classic",1], ["classic",1.25],
        ["studio",0.85], ["studio",1], ["studio",1.25]
    ]

    function appStreams(play, capture, selectedCapture) {
        const list = [];
        for (let i = 0; i < play + capture; i++)
            list.push(mkNode({ isStream: true, type: i < play ? 1 : 2, name: "s" + i,
                properties: { "application.name": "App " + i }, audio: mkAudio(0.5, false) }));
        Pipewire.nodes.values = list;
        mixerApps.appsGroup = selectedCapture ? "capture" : "playback";
    }

    function find(item, name) {
        if (item.objectName === name)
            return item;
        for (const child of item.children) {
            const found = find(child, name);
            if (found)
                return found;
        }
        return null;
    }

    function checkAppList() {
        if (capturingApps) return;
        const c = cases[caseIndex];
        const view = find(mixerApps, "mixerAppsList");
        const tabs = find(mixerApps, "mixerAppsTabs");
        const playbackTab = find(mixerApps, "mixerPlaybackTab");
        const captureTab = find(mixerApps, "mixerCaptureTab");
        const scroll = find(mixerApps, "mixerAppsScrollbar");
        const expected = c[2] ? c[1] : c[0];
        const label = c[0] + " playback, " + c[1] + " capture, " + (c[2] ? "capture" : "playback");
        assert(mixerApps.showApps && view.count === expected, "selected rows " + label);
        assert(playbackTab.label === "Playback · " + c[0] && captureTab.label === "Capture · " + c[1], "visible correct counts " + label);
        assert(playbackTab.enabled === (c[0]>0) && captureTab.enabled === (c[1]>0), "empty groups disabled");
        assert(view.width <= mixerApps.width && view.contentWidth <= view.width+1, "no horizontal overflow");
        assert(view.height === mixerApps.appVisibleRows * mixerApps.appRowHeight + (mixerApps.appVisibleRows - 1)*mixerApps.appRowGap, "whole row viewport");
        assert(mixerApps.appVisibleRows === Math.max(1,Math.min(5,expected)), "max five complete rows");
        assert(view.overflow === (expected>5), "overflow flag correct");
        assert(!view.overflow || scroll.visible, "visible overflow scrollbar");
        assert(mixerApps.playbackStreams.length === c[0] && mixerApps.captureStreams.length === c[1], "no stream lost");
        assert(tabs.width < mixerApps.width, "fixed group tabs fit");
        assert(view.y + view.height <= find(mixerApps, "mixerAppsArea").height+0.5,
            "entire row viewport fits actual preferred panel geometry");
        if (expected > 5) {
            verifyAppScroll(view);
        }
        if (c[0] && c[1]) {
            const other = c[2] ? playbackTab : captureTab;
            input.mouseClick(other);
            assert(mixerApps.effectiveAppsGroup === (c[2] ? "playback" : "capture"), "other group clickable");
            const selectedTab = c[2] ? captureTab : playbackTab;
            selectedTab.forceActiveFocus(Qt.TabFocusReason);
            input.keyClick(Qt.Key_Space);
            assert(mixerApps.effectiveAppsGroup === (c[2] ? "capture" : "playback"), "keyboard can restore selected group");
            if (c[2]) {
                const priorNodes = Pipewire.nodes.values;
                Pipewire.nodes.values = priorNodes.filter(n => n.type === 1);
                assert(mixerApps.effectiveAppsGroup === "playback", "capture selection falls back if capture disappears");
                Pipewire.nodes.values = priorNodes;
                mixerApps.selectAppsGroup("capture");
            }
        }
        if (expected > 0) {
            const row = view.itemAtIndex(0);
            if (row) {
                const fader = find(row,"studioAudioFader");
                const drag = find(fader,"levelDragArea");
                const before = row.node.audio.volume;
                input.mouseClick(drag, drag.width*0.8, drag.height/2);
                assert(Math.abs(row.node.audio.volume-before)>0.01,"real app row volume works");
                input.keyClick(Qt.Key_Space);
                assert(row.node.audio.muted,"keyboard mute works from fader");
                input.keyClick(Qt.Key_Space);
                assert(!row.node.audio.muted,"keyboard unmute works");
            }
        }
        const shown = matrixIndex + "-" + caseIndex;
        capturingApps = true;
        mixerApps.parent.grabToImage(res => {
            res.saveToFile(win.shotDir + "/apps-" + shown + ".png");
            capturingApps = false;
            let next = ++caseIndex;
            if (next === cases.length) {
                caseIndex = 0;
                next = 0;
                if (++matrixIndex === matrix.length) {
                    Qt.quit();
                    return;
                }
                Theme.shellStyle = matrix[matrixIndex][0];
                mixerApps.s = matrix[matrixIndex][1];
            }
            appStreams(cases[next][0], cases[next][1], cases[next][2]);
        });
    }

    function verifyAppScroll(view) {
        assert(mixerApps.focusAppRow(view.count - 1), "keyboard navigation to last row");
        assert(view.currentIndex === view.count - 1 && view.contentY > 0, "last app reachable with keyboard scrolling");
        view.positionViewAtBeginning();
        mixerApps.focusAppRow(0);
        assert(view.currentIndex === 0, "keyboard navigation back to first row");
        input.keyClick(Qt.Key_PageDown);
        assert(view.currentIndex >= mixerApps.appVisibleRows - 1 || view.contentY > 0, "PageDown scrolls the list");
        view.positionViewAtBeginning();
        input.mouseWheel(view, view.width / 2, view.height / 2, 0, -120);
        input.wait(200);
        assert(view.contentY > view.originY, "real wheel scroll reaches more rows");
        view.positionViewAtBeginning();
        mixerApps.focusAppRow(0);
    }

    function checkNames() {
        const name = properties => mixerApps.streamAppName(mkNode({ isStream: true, name: "", properties: properties }));
        assert(name({ "application.name": "ALSA plug-in [game]" }) === "Game", "ALSA wrapper unwrapped");
        assert(name({ "application.name": "audio-src", "application.process.binary": "player-bin" }) === "Player", "generic name falls back to binary");
        assert(name({ "application.name": "WEBRTC VoiceEngine", "application.process.binary": "Discord" }) === "Discord", "engine name falls back to binary");
        assert(name({ "application.name": "OBS Studio" }) === "OBS Studio", "real names untouched");
        assert(name({}) === "Unknown stream", "nothing invented");
    }

    function runAssertions() {
        // A newly opened picker must never briefly expose raw endpoints.
        mixerSys.deviceSnapshot = null;
        mixerSys.deviceSnapshotError = false;
        mixerSys.openPicker = "out";
        const menu = find(mixerSys, "audioDeviceMenu:out");
        assert(menu.open && menu.model.length === 0, "initial picker gates raw profiles");
        assert(!mixerSys.applyDeviceSnapshot('{"ok":false}', 0), "failed initial snapshot rejected");
        assert(menu.model.length === 0 && mixerSys.deviceSnapshotError, "initial error never shows raw profiles");
        const process = find(mixerSys, "audioDeviceSnapshotProcess");
        process.running = false;
        mixerSys.snapshotPending = false;
        mixerSys.refreshDeviceSnapshot();
        process.stdout.text = '{"ok":true,"disconnected":["alsa_output.hdmi"],"labels":{}}';
        process.stdout.streamFinished();
        assert(menu.model.length === 0, "stdout alone cannot expose raw/snapshot rows before successful exit");
        process.exited(0);
        process.running = false;
        assert(!mixerSys.snapshotPending && !mixerSys.deviceSnapshotError, "complete snapshot is accepted");
        assert(menu.model.length === 1 && menu.model[0].name === "alsa_output.btd700",
            "disconnected sink hidden while effective default stays visible");
        const good = mixerSys.deviceSnapshot;
        mixerSys.openPicker = "";
        mixerSys.openPicker = "out";
        assert(menu.model.length === 1 && mixerSys.deviceSnapshot === good,
            "reopening uses filtered last-known-good first frame");
        process.stdout.text = '{"ok":true,"disconnected":[],"labels":{}}';
        process.exited(1);
        process.stdout.streamFinished();
        process.running = false;
        assert(mixerSys.deviceSnapshotError && !mixerSys.snapshotPending, "nonzero exit fails closed");
        assert(!mixerSys.applyDeviceSnapshot('invalid', 0), "invalid JSON fails closed");
        assert(menu.model.length === 1 && mixerSys.deviceSnapshot === good, "failure preserves previous filter");
        assert(mixerSys.applyDeviceSnapshot('{"ok":true,"disconnected":["alsa_output.btd700"],"labels":{}}', 0),
            "fresh snapshot accepted atomically");
        assert(menu.model.length === 2, "effective default never hidden, unknown device remains visible");
        Pipewire.preferredDefaultAudioSink = Pipewire.nodes.values[1];
        mixerSys.applyDeviceSnapshot('{"ok":true,"disconnected":["alsa_output.hdmi"],"labels":{}}', 0);
        assert(menu.model.length === 2, "preferred default never hidden");
        Pipewire.preferredDefaultAudioSink = null;
        Pipewire.defaultAudioSink = Pipewire.nodes.values[0];
        mixerSys.openPicker = "in";
        const sourceMenu = find(mixerSys, "audioDeviceMenu:in");
        assert(sourceMenu.model.length === 1, "input picker uses filtered snapshot too");
        mixerSys.openPicker = "";
        mixerSys.applyDeviceSnapshot('{"ok":true,"disconnected":[],"labels":{}}', 0);
        assert(mixerSys.outputSinks.length === 2, "expected 2 real output sinks");
        assert(mixerSys.inputSources.length === 1, "expected 1 real input source (monitors excluded), got " + mixerSys.inputSources.length);
        assert(mixerSys.playbackStreams.length === 3, "expected 3 playback streams (passthrough excluded), got " + mixerSys.playbackStreams.length);
        assert(mixerSys.captureStreams.length === 3, "expected 3 capture streams, got " + mixerSys.captureStreams.length);
        assert(mixerSys.passthroughStreams.length === 1, "expected 1 passthrough stream, got " + mixerSys.passthroughStreams.length);
        assert(mixerSys.captureAndMonitorStreams.length === 4, "expected 4 capture+passthrough streams, got " + mixerSys.captureAndMonitorStreams.length);
        assert(mixerSys.streamCount === 7, "expected 7 total streams, got " + mixerSys.streamCount);

        // App name vs media name & fallback
        const p0 = mixerSys.playbackStreams[0];
        const p2 = mixerSys.playbackStreams[2];
        assert(mixerSys.streamAppName(p0) === "Firefox", "app name mismatch");
        assert(mixerSys.streamMediaName(p0) === "Twitch · Live", "media name mismatch");
        assert(mixerSys.streamAppName(p2) === "Fallback Player", "fallback app name mismatch");
        assert(mixerSys.streamMediaName(p2) === "", "empty media name expected");
        assert(mixerSys.streamIsPassive(mixerSys.captureStreams[2]) === true, "passive monitor not detected");
        assert(mixerSys.streamKindLabel(mixerSys.captureStreams[0]) === "Desktop audio", "capture sink label mismatch");
        assert(mixerSys.streamKindLabel(mixerSys.passthroughStreams[0]) === "Passthrough", "passthrough label mismatch");

        // Passive capture streams retain classification; tabs replace blank collapsed sections.
        assert(mixerSys.captureAndMonitorStreams.length === 4, "capture/passive models retained");

        // Real pointer interactions, keyboard focus, and slider tooltip removal.
        const verticalDrag = find(testVFader, "levelDragArea");
        const horizontalDrag = find(testHFader, "levelDragArea");
        const rail = find(testVFader, "faderFocusRail");
        testVFader.forceActiveFocus(Qt.OtherFocusReason);
        assert(!testVFader.keyboardFocusVisible && rail.border.width === 0,
            "automatic focus on first-open is not keyboard navigation");
        testHFader.forceActiveFocus(Qt.OtherFocusReason);
        testVFader.forceActiveFocus(Qt.TabFocusReason);
        assert(testVFader.keyboardFocusVisible && rail.border.width === 1,
            "genuine Tab focus remains visible");
        assert(find(testVFader, "fixtureTooltip") === null, "vertical fader has no name tooltip");
        input.mousePress(verticalDrag, verticalDrag.width / 2, verticalDrag.height / 2);
        input.mouseMove(verticalDrag, verticalDrag.width / 2, verticalDrag.height / 3);
        input.mouseRelease(verticalDrag, verticalDrag.width / 2, verticalDrag.height / 3);
        assert(testVFader.pointerFocus && !testVFader.keyboardFocusVisible && rail.border.width === 0,
            "vertical mouse drag leaves no persistent focus outline");
        input.keyClick(Qt.Key_Up);
        assert(testVFader.keyboardFocusVisible && rail.border.width === 1, "keyboard navigation still shows focus");
        input.mouseClick(verticalDrag);
        assert(!testVFader.keyboardFocusVisible && rail.border.width === 0, "mouse click clears keyboard outline");
        input.mouseClick(horizontalDrag);
        assert(testHFader.pointerFocus && !testHFader.keyboardFocusVisible, "horizontal pointer focus is nonvisual");
        input.keyClick(Qt.Key_Right);
        assert(testHFader.keyboardFocusVisible, "horizontal keyboard focus remains accessible");
        input.mouseClick(horizontalDrag);
        assert(!testHFader.keyboardFocusVisible, "horizontal mouse click clears keyboard focus appearance");

        // The real mixer controls also receive pointer clicks through the
        // parent passive tap/hover handlers; no simulated writes to host audio.
        const panelFader = find(mixerSys, mixerSys.isStudio ? "studioAudioFader" : "audioFader");
        const panelDrag = find(panelFader, "levelDragArea");
        const oldVolume = Pipewire.defaultAudioSink.audio.volume;
        input.mousePress(panelDrag, panelDrag.width / 2, panelDrag.height / 2);
        input.mouseMove(panelDrag, panelDrag.width * 0.3, panelDrag.height * 0.3);
        input.mouseRelease(panelDrag, panelDrag.width * 0.3, panelDrag.height * 0.3);
        assert(Math.abs(Pipewire.defaultAudioSink.audio.volume - oldVolume) > 0.01,
            "actual mixer slider accepts pointer drag");
        assert(panelFader.pointerFocus && !panelFader.keyboardFocusVisible,
            "actual mixer slider stays free of mouse focus outline");
        assert(find(panelFader, "fixtureTooltip") === null, "actual mixer slider has no floating name text");
        Pipewire.defaultAudioSink.audio.volume = oldVolume;

        if (!mixerSys.isStudio) {
            // Wheel is scoped to the actual fader row, regardless of remembered focus.
            const header = find(mixerSys, "mixerHeader");
            const beforeWheel = mixerSys.faders.map(f => f.value);
            mixerSys.focusIndex = -1;
            input.mouseWheel(header, header.width / 2, header.height / 2, 0, -120);
            assert(mixerSys.faders.every((f, i) => f.value === beforeWheel[i]), "header wheel never adjusts a fader");
            mixerSys.openPicker = "out";
            const picker = find(mixerSys, "audioDeviceMenu:out");
            input.mouseWheel(picker, picker.width / 2, picker.height / 2, 0, -120);
            assert(mixerSys.faders.every((f, i) => f.value === beforeWheel[i]), "picker wheel never adjusts audio or brightness");
            mixerSys.openPicker = "";
            const initialOutput = Pipewire.defaultAudioSink.audio.volume;
            input.mouseWheel(panelFader, panelFader.width / 2, 30 * mixerSys.s, 0, 120);
            assert(Math.abs(Pipewire.defaultAudioSink.audio.volume - Math.min(1,initialOutput + 0.05)) < 0.001,
                "wheel on actual output fader changes only that fader");
            assert(mixerSys.faders.every((f, i) => f === panelFader || f.value === beforeWheel[i]),
                "wheel leaves unrelated faders unchanged");
            Pipewire.defaultAudioSink.audio.volume = initialOutput;
        }

        if (!mixerSys.isStudio) {
            const previousDisplays = Devices.ddcMonitors;
            const system = find(mixerSys, "mixerSystemRow");
            const faders = find(mixerSys, "mixerSystemFaders");
            for (const scale of [0.85, 1, 1.25]) {
                mixerSys.s = scale;
                for (const n of [0,1,2,4]) {
                    Devices.ddcMonitors = Array.from({length:n}, (_,i)=>({bus:String(i+1),label:"Display "+(i+1),brightness:65}));
                    assert(mixerSys.faderCount === n + 2, "actual display + audio count");
                    assert(Math.abs(faders.x+faders.width/2-system.width/2)<0.6,
                        "centered actual system row at " + n + " displays scale " + scale);
                    assert(faders.x>=-0.1 && faders.width<=system.width+0.1,
                        "system controls fit actual viewport");
                }
            }
            Devices.ddcMonitors = previousDisplays;
            mixerSys.s = 0.85;
        }

        // Fader clamping
        assert(testVFader.clampedValue === 0, "NaN should clamp to 0 in VFader");
        testHFader.value = 1.8;
        assert(testHFader.clamped === 1, "1.8 should clamp to 1 in HFader");
        testHFader.value = 0.5;
        let movedVal = -1;
        const onMoved = v => { movedVal = v; };
        testHFader.moved.connect(onMoved);
        testHFader.step(10);
        testHFader.moved.disconnect(onMoved);
        assert(Math.abs(movedVal - 0.6) < 0.001, "HFader step(+10) expected 0.6, got " + movedVal);
        testHFader.value = 1.8;

        // ScrubValue snap
        assert(scrub.snap(13) === 14 || scrub.snap(13) === 12, "ScrubValue snap grid failed");
        assert(scrub.snap(99) === 32, "ScrubValue snap max clamp failed");
        assert(scrub.snap(-5) === 0, "ScrubValue snap min clamp failed");

        // Recorder replay + fader step
        const beforeMic = Pipewire.defaultAudioSource.audio.volume;
        recorder.faderFocus = 0;
        assert(recorder.stepFocused(-10) === true, "Recorder stepFocused should handle mic");
        assert(Math.abs(Pipewire.defaultAudioSource.audio.volume - (beforeMic - 0.1)) < 0.001, "Recorder mic volume mismatch");
        Pipewire.defaultAudioSource.audio.volume = beforeMic;

        // Scale checks at 0.85, 1.0, 1.25
        const scales = [0.85, 1.0, 1.25];
        for (let i = 0; i < scales.length; i++) {
            const sc = scales[i];
            sysmon.s = sc;
            recorder.s = sc;
            assert(sysmon.implicitHeight > 0, "Sysmon implicitHeight invalid at scale " + sc);
            assert(recorder.implicitHeight > 0, "Recorder implicitHeight invalid at scale " + sc);
        }
        sysmon.s = 0.85;
        recorder.s = 0.85;
        // Missing GPU/VRAM handling
        Sysmon.hasGpu = false;
        Sysmon.hasVram = false;
        assert(sysmon.dialKeys.length === 2, "expected 2 dials without GPU");
        assert(sysmon.cellKeys.length === 3, "expected 3 cells without VRAM");
        Sysmon.hasGpu = true;
        Sysmon.hasVram = true;
    }

    Timer {
        id: seq
        interval: 220
        repeat: true
        running: true
        onTriggered: {
            if (step === 0) {
                Theme.shellStyle = "classic";
                assert(Theme.studio === false, "classic style mismatch");
                runAssertions();
                step = 1;
            } else if (step === 1) {
                board.grabToImage(res => {
                    assert(res.saveToFile(win.shotDir + "/classic-85.png"), "Classic render could not be saved");
                    step = 2;
                });
                step = 99;
            } else if (step === 2) {
                Theme.shellStyle = "studio";
                assert(Theme.studio === true, "studio style mismatch");
                runAssertions();
                step = 3;
            } else if (step === 3) {
                board.grabToImage(res => {
                    assert(res.saveToFile(win.shotDir + "/studio-85.png"), "Studio render could not be saved");
                    step = 4;
                });
                step = 99;
            } else if (step === 4) {
                Theme.shellStyle = "classic";
                checkNames();
                appStreams(cases[0][0], cases[0][1], cases[0][2]);
                step = 5;
            } else if (step === 5) {
                checkAppList();
            }
        }
    }
}
"""


class DualStyleAudioTest(unittest.TestCase):
    def test_dual_style_surfaces_and_screenshots(self):
        qml_bin = "/usr/lib/qt6/bin/qml"
        self.assertTrue(Path(qml_bin).exists(), f"Qt6 qml binary not found at {qml_bin}")

        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            shots = root / "screenshots"
            shots.mkdir(parents=True, exist_ok=True)
            sing = root / "Singletons"
            sing.mkdir()
            pw_mod = root / "Quickshell" / "Services" / "Pipewire"
            pw_mod.mkdir(parents=True)
            io_mod = root / "Quickshell" / "Io"
            io_mod.mkdir(parents=True)

            # Copy owned source files directly from the repo
            for name in ("AudioDeviceLabels.js", "VFader.qml", "HFader.qml", "Mixer.qml", "SysmonSurface.qml",
                         "Recorder.qml", "ScrubValue.qml", "PillValueControl.qml"):
                src = (SPARROW_DIR / name).read_text()
                if name == "Mixer.qml":
                    # Qt6 QML forbids uppercase property names on stub QtObject;
                    # map PwNodeType enum constants to ints in the isolated test copy only.
                    src = src.replace("PwNodeType.AudioOutStream", "1").replace("PwNodeType.AudioInStream", "2")
                (root / name).write_text(src)

            # Copy helper GlyphIcon from repo
            shutil.copyfile(SPARROW_DIR / "GlyphIcon.qml", root / "GlyphIcon.qml")

            # Write mocks
            (sing / "Theme.qml").write_text(MOCK_THEME_QML)
            (sing / "Flags.qml").write_text(MOCK_FLAGS_QML)
            (sing / "Motion.qml").write_text(MOCK_MOTION_QML)
            (sing / "Devices.qml").write_text(MOCK_DEVICES_QML)
            (sing / "Backlight.qml").write_text(MOCK_BACKLIGHT_QML)
            (sing / "NightLight.qml").write_text(MOCK_NIGHTLIGHT_QML)
            (sing / "Sysmon.qml").write_text(MOCK_SYSMON_QML)
            (sing / "ScreenRec.qml").write_text(MOCK_SCREENREC_QML)
            (sing / "qmldir").write_text(
                "singleton Theme Theme.qml\n"
                "singleton Flags Flags.qml\n"
                "singleton Motion Motion.qml\n"
                "singleton Devices Devices.qml\n"
                "singleton Backlight Backlight.qml\n"
                "singleton NightLight NightLight.qml\n"
                "singleton Sysmon Sysmon.qml\n"
                "singleton ScreenRec ScreenRec.qml\n"
            )

            # Mock Quickshell root module
            (root / "Quickshell" / "qmldir").write_text("module Quickshell\nsingleton Quickshell Quickshell.qml\n")
            (root / "Quickshell" / "Quickshell.qml").write_text(
                'pragma Singleton\nimport QtQuick\nQtObject { function execDetached(a) {} function shellPath(p) { return p; } }\n'
            )
            (io_mod / "qmldir").write_text("module Quickshell.Io\nProcess 1.0 Process.qml\nStdioCollector 1.0 StdioCollector.qml\n")
            (io_mod / "Process.qml").write_text("import QtQuick\nItem { property var command: []; property bool running: false; property var stdout: null; property var stderr: null; signal exited(int exitCode) }\n")
            (io_mod / "StdioCollector.qml").write_text("import QtQuick\nQtObject { property string text: ''; signal streamFinished() }\n")

            (root / "Quickshell" / "Widgets").mkdir(parents=True)
            (root / "Quickshell" / "Widgets" / "qmldir").write_text("module Quickshell.Widgets\nClippingRectangle 1.0 ClippingRectangle.qml\n")
            (root / "Quickshell" / "Widgets" / "ClippingRectangle.qml").write_text(MOCK_CLIPPING_RECT_QML)

            (pw_mod / "qmldir").write_text(
                "module Quickshell.Services.Pipewire\n"
                "singleton Pipewire Pipewire.qml\n"
                "PwObjectTracker 1.0 PwObjectTracker.qml\n"
            )
            (pw_mod / "Pipewire.qml").write_text(MOCK_PIPEWIRE_QML)
            (pw_mod / "PwObjectTracker.qml").write_text(MOCK_PW_TRACKER_QML)

            # Mock sibling UI helper components
            (root / "PillSurface.qml").write_text(MOCK_PILL_SURFACE_QML)
            (root / "Tooltip.qml").write_text(MOCK_TOOLTIP_QML)
            (root / "ActionButton.qml").write_text(MOCK_ACTION_BUTTON_QML)
            (root / "ClippingRectangle.qml").write_text(MOCK_CLIPPING_RECT_QML)
            (root / "LinkToggle.qml").write_text(MOCK_LINK_TOGGLE_QML)
            (root / "WheelScroller.qml").write_text(MOCK_WHEEL_SCROLLER_QML)
            (root / "DisplayPicker.qml").write_text(MOCK_DISPLAY_PICKER_QML)

            harness = root / "harness.qml"
            harness.write_text(TEST_HARNESS_QML.replace('property string shotDir: ""',
                                                        f'property string shotDir: "{shots}"'))

            env = {
                "PATH": os.environ.get("PATH", ""),
                "QT_QPA_PLATFORM": "offscreen",
                "QT_FORCE_STDERR_LOGGING": "1",
                "GSETTINGS_BACKEND": "memory",
                "DBUS_SYSTEM_BUS_ADDRESS": f"unix:path={root / 'no-system-bus'}",
                "QML2_IMPORT_PATH": str(root),
                "QML_IMPORT_PATH": str(root),
            }
            for key in ("HOME", "XDG_CONFIG_HOME", "XDG_DATA_HOME", "XDG_STATE_HOME",
                        "XDG_CACHE_HOME", "XDG_RUNTIME_DIR"):
                d = root / key.lower()
                d.mkdir(mode=0o700)
                env[key] = str(d)

            cmd = [qml_bin, "-I", str(root), str(harness)]
            if shutil.which("dbus-run-session"):
                cmd = ["dbus-run-session", "--"] + cmd

            res = subprocess.run(cmd, capture_output=True, text=True, env=env, timeout=35)
            log = res.stdout + res.stderr
            self.assertEqual(res.returncode, 0, log)
            self.assertNotIn("TEST_FAIL:", log, log)
            output = os.environ.get("SPARROW_DUAL_STYLE_SHOTS")
            for name in ("classic-85.png", "studio-85.png"):
                rendered = shots / name
                self.assertTrue(rendered.is_file() and rendered.stat().st_size > 0, name)
            if output:
                destination = Path(output)
                destination.mkdir(parents=True, exist_ok=True)
                for rendered in shots.glob("*.png"):
                    shutil.copyfile(rendered, destination / rendered.name)


if __name__ == "__main__":
    unittest.main()
