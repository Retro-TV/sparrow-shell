pragma ComponentBehavior: Bound

import QtQuick
import "Singletons"

/**
 * Numeric value control for the settings tabs. At rest it carries a quiet pill
 * frame and faint − / + affordances so editability is immediately obvious.
 * Hover, keyboard focus, or drag brightens the frame and step glyphs. One
 * control-wide handler does the work: drag the number left or right to scrub,
 * or tap near the − / + end to step exactly. Every path runs through `snap`,
 * so the emitted value is always clamped to `from..to`, landed on the `step`
 * grid and rounded to `decimals`. `value` stays a plain one-way binding to the
 * backing field; edits flow out through `edited`.
 */
Item {
    id: root

    property real value: 0
    property real from: 0
    property real to: 100
    property real step: 1
    property int decimals: 0
    property string unit: ""
    property real s: 1
    signal edited(real value)

    /** Optional value-to-text mapper. When set it owns the label, so the raw number and unit step aside (used for the HH:MM schedule scrubs). */
    property var fmt: null

    /**
     * Value the host captured when the tab opened. While the live value differs
     * from it the undo glyph surfaces, so a stray scrub is always one click away
     * from the value it had on open. `undefined` until the host snapshots.
     */
    property var openValue: undefined
    readonly property bool dirty: openValue !== undefined && !isNaN(openValue) && root.value !== openValue

    readonly property bool hovered: root.enabled && (hh.hovered || scrub.containsMouse || scrub.pressed || undoMA.containsMouse)
    readonly property bool lit: root.enabled && (root.hovered || root.activeFocus)
    readonly property real pxPerStep: 8 * root.s

    /** Which end the pointer sits over while hovering, so the right glyph lights up. */
    readonly property bool overMinus: root.enabled && scrub.containsMouse && scrub.mouseX < scrub.width * 0.4
    readonly property bool overPlus: root.enabled && scrub.containsMouse && scrub.mouseX > scrub.width * 0.6

    readonly property real valueSize: Math.max(10.5, Math.round(12 * root.s * 2) / 2)
    readonly property real unitSize: Math.max(9, Math.round(9.5 * root.s * 2) / 2)
    readonly property real glyphSize: Math.max(11, Math.round(13 * root.s * 2) / 2)

    readonly property bool isStudio: Theme.studio
    readonly property color groupBg: Theme.styleGroupBg
    readonly property color groupBorder: Theme.styleGroupBorder

    activeFocusOnTab: true
    opacity: root.enabled ? 1 : 0.40
    Behavior on opacity { NumberAnimation { duration: Motion.fast } }

    HoverHandler { id: hh; enabled: root.enabled }

    implicitWidth: Math.max(68 * root.s, content.implicitWidth + 16 * root.s)
    implicitHeight: Math.max(24 * root.s, content.implicitHeight + 8 * root.s)

    function snap(v) {
        if (!isFinite(v))
            return root.from;
        var st = isFinite(root.step) && root.step > 0 ? root.step : 1;
        var lo = isFinite(root.from) ? root.from : 0;
        var hi = isFinite(root.to) ? root.to : lo;
        if (hi < lo) {
            const tmp = lo;
            lo = hi;
            hi = tmp;
        }
        var n = lo + Math.round((v - lo) / st) * st;
        n = Math.max(lo, Math.min(hi, n));
        var d = Math.max(0, root.decimals);
        var p = Math.pow(10, d);
        return Math.round(n * p) / p;
    }

    function bump(dir) {
        if (!root.enabled)
            return;
        var st = isFinite(root.step) && root.step > 0 ? root.step : 1;
        var n = snap(root.value + dir * st);
        if (n !== root.value)
            root.edited(n);
    }

    Keys.onLeftPressed: (e) => { bump(-1); e.accepted = true; }
    Keys.onRightPressed: (e) => { bump(1); e.accepted = true; }

    Rectangle {
        anchors.fill: parent
        radius: Motion.rSmall * root.s
        color: !root.enabled
            ? root.groupBg
            : (scrub.pressed
                ? Qt.alpha(Theme.onGlow, 0.20)
                : (root.hovered ? Qt.alpha(Theme.onGlow, 0.14) : root.groupBg))
        border.width: root.activeFocus ? 1.5 : (root.isStudio && !root.hovered ? 0 : 1)
        border.color: !root.enabled
            ? root.groupBorder
            : (root.activeFocus
                ? Qt.alpha(Theme.onGlow, 0.85)
                : (root.hovered ? Qt.alpha(Theme.onGlow, 0.45) : root.groupBorder))
        Behavior on color { ColorAnimation { duration: Motion.fast } }
        Behavior on border.color { ColorAnimation { duration: Motion.fast } }
    }

    /**
     * Drag to scrub, tap an end to step. A small move turns the press into a
     * scrub; a clean tap on the left or right fraction steps once. Sits under the
     * row so the undo glyph above keeps its own click.
     */
    MouseArea {
        id: scrub
        anchors.fill: parent
        anchors.leftMargin: -8 * root.s
        anchors.rightMargin: -8 * root.s
        anchors.topMargin: -3 * root.s
        anchors.bottomMargin: -3 * root.s
        enabled: root.enabled
        hoverEnabled: true
        preventStealing: true
        cursorShape: root.enabled ? Qt.SizeHorCursor : Qt.ArrowCursor

        property real pressX: 0
        property real pressVal: 0
        property bool dragged: false

        onPressed: mouse => {
            root.forceActiveFocus();
            pressX = mouse.x;
            pressVal = root.value;
            dragged = false;
        }
        onPositionChanged: mouse => {
            if (!pressed || !root.enabled)
                return;
            if (Math.abs(mouse.x - pressX) > 3 * root.s)
                dragged = true;
            if (!dragged)
                return;
            var steps = Math.round((mouse.x - pressX) / root.pxPerStep);
            var cand = root.snap(pressVal + steps * root.step);
            if (cand !== root.value)
                root.edited(cand);
        }
        onClicked: mouse => {
            if (dragged || !root.enabled)
                return;
            if (mouse.x < width * 0.4)
                root.bump(-1);
            else if (mouse.x > width * 0.6)
                root.bump(1);
        }
    }

    /**
     * Wheel-to-step bridge (button-less MouseArea, the mixer pattern — native
     * WheelHandler is unreliable on this layer-shell). One notch is one step;
     * fractional touchpad deltas accumulate until they make a whole notch.
     */
    MouseArea {
        anchors.fill: scrub
        enabled: root.enabled
        acceptedButtons: Qt.NoButton
        cursorShape: root.enabled ? Qt.SizeHorCursor : Qt.ArrowCursor
        property real acc: 0
        onWheel: (event) => {
            if (!root.enabled)
                return;
            acc += event.angleDelta.y / 120;
            const notches = Math.trunc(acc);
            if (notches !== 0) {
                const cand = root.snap(root.value + notches * root.step);
                if (cand !== root.value)
                    root.edited(cand);
                acc -= notches;
            }
            event.accepted = true;
        }
    }

    Row {
        id: content
        anchors.centerIn: parent
        spacing: 5 * root.s

        GlyphIcon {
            id: undoG
            anchors.verticalCenter: parent.verticalCenter
            name: "undo"
            height: 13 * root.s
            width: root.dirty ? 13 * root.s : 0
            opacity: root.dirty ? 1 : 0
            clip: true
            stroke: 1.9
            color: undoMA.containsMouse ? Theme.bright : Theme.mutedText
            Behavior on width { NumberAnimation { duration: Motion.fast; easing.type: Easing.OutCubic } }
            Behavior on opacity { NumberAnimation { duration: Motion.fast } }

            MouseArea {
                id: undoMA
                anchors.fill: parent
                anchors.margins: -6 * root.s
                enabled: root.enabled && root.dirty
                hoverEnabled: true
                cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                onClicked: root.edited(root.openValue)
            }
        }

        Text {
            id: minusG
            anchors.verticalCenter: parent.verticalCenter
            text: "−"
            opacity: root.lit ? 1 : 0.55
            color: root.overMinus ? Theme.bright : (root.lit ? Theme.onGlow : Theme.mutedText)
            font.family: Theme.font
            font.pixelSize: root.glyphSize
            font.weight: Font.Medium
            Behavior on opacity { NumberAnimation { duration: Motion.fast } }
            Behavior on color { ColorAnimation { duration: Motion.fast } }
        }

        Item {
            id: valueWrap
            anchors.verticalCenter: parent.verticalCenter
            implicitWidth: Math.max(28 * root.s, vrow.implicitWidth)
            implicitHeight: vrow.implicitHeight

            Row {
                id: vrow
                anchors.centerIn: parent
                spacing: 2 * root.s

                Text {
                    id: numText
                    anchors.verticalCenter: parent.verticalCenter
                    text: root.fmt ? root.fmt(root.value) : (isFinite(root.value) ? root.value.toFixed(Math.max(0, root.decimals)) : "—")
                    color: scrub.pressed ? Theme.onGlow : Theme.primaryText
                    font.family: Theme.font
                    font.pixelSize: root.valueSize
                    font.weight: Font.DemiBold
                    font.features: { "tnum": 1 }
                    Behavior on color { ColorAnimation { duration: Motion.fast } }
                }
                Text {
                    anchors.verticalCenter: numText.verticalCenter
                    visible: !root.fmt && root.unit.length > 0
                    text: root.unit
                    color: Theme.mutedText
                    font.family: Theme.font
                    font.pixelSize: root.unitSize
                    font.weight: Font.Medium
                }
            }
        }

        Text {
            id: plusG
            anchors.verticalCenter: parent.verticalCenter
            text: "+"
            opacity: root.lit ? 1 : 0.55
            color: root.overPlus ? Theme.bright : (root.lit ? Theme.onGlow : Theme.mutedText)
            font.family: Theme.font
            font.pixelSize: root.glyphSize
            font.weight: Font.Medium
            Behavior on opacity { NumberAnimation { duration: Motion.fast } }
            Behavior on color { ColorAnimation { duration: Motion.fast } }
        }
    }
}
