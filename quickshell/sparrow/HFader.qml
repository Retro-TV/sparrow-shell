import QtQuick
import QtQuick.Controls
import "Singletons"

/**
 * Horizontal level fader: thin track with a flat tick marker.
 * Supports drag, click-to-seek, wheel (host-driven), keyboard arrows when
 * focused, passive dimming for passive monitors, muted state, and a
 * fixed-width right-aligned tabular percentage readout.
 */
Control {
    id: root
    background: null
    padding: 0

    property real s: 1
    property real value: 0.5
    property string valueLabel: ""
    property bool focused: false
    property bool on: true
    property bool muted: false
    property bool passive: false
    property bool pointerFocus: false
    property string accessibleName: "Level"
    property string accessibleDescription: ""
    property bool rowNavigation: false
    property bool muteShortcut: false
    property bool keyboardInteracting: false
    readonly property bool keyboardFocusVisible: activeFocus && !pointerFocus
        && (keyboardInteracting || focusReason === Qt.TabFocusReason || focusReason === Qt.BacktabFocusReason)
    onActiveFocusChanged: if (!activeFocus) {
        pointerFocus = false;
        keyboardInteracting = false;
    }
    Accessible.role: Accessible.Slider
    Accessible.name: root.accessibleName
    Accessible.description: root.accessibleDescription

    signal moved(real v)
    signal committed(real v)
    signal focusRequested()
    signal moveRow(int direction)
    signal muteRequested()

    readonly property bool isStudio: Theme.studio
    readonly property real clamped: isFinite(value) ? Math.max(0, Math.min(1, value)) : 0
    readonly property bool active: root.enabled && root.on && !root.muted
    readonly property bool lit: root.enabled && root.on && (root.focused || root.keyboardFocusVisible || dragArea.containsMouse || dragArea.pressed)
    readonly property real trackH: 3 * root.s
    activeFocusOnTab: root.on
    implicitHeight: Math.round(18 * s)
    opacity: root.enabled ? (root.passive ? 0.68 : 1) : 0.45

    function step(deltaPct) {
        if (!root.enabled || !root.on || !isFinite(deltaPct))
            return;
        const v = Math.max(0, Math.min(1, root.clamped + deltaPct / 100));
        root.moved(v);
        root.committed(v);
    }

    Keys.onLeftPressed: (e) => { pointerFocus = false; keyboardInteracting = true; step(-2); e.accepted = true; }
    Keys.onRightPressed: (e) => { pointerFocus = false; keyboardInteracting = true; step(2); e.accepted = true; }
    Keys.onDownPressed: (e) => {
        pointerFocus = false; keyboardInteracting = true;
        if (rowNavigation) moveRow(1); else step(-2);
        e.accepted = true;
    }
    Keys.onUpPressed: (e) => {
        pointerFocus = false; keyboardInteracting = true;
        if (rowNavigation) moveRow(-1); else step(2);
        e.accepted = true;
    }
    Keys.onSpacePressed: (e) => {
        if (muteShortcut && root.enabled && root.on) {
            pointerFocus = false; keyboardInteracting = true;
            muteRequested();
            e.accepted = true;
        } else {
            e.accepted = false;
        }
    }

    Rectangle {
        id: track
        anchors.left: parent.left
        anchors.right: pct.left
        anchors.rightMargin: 11 * root.s
        anchors.verticalCenter: parent.verticalCenter
        height: root.trackH
        radius: height / 2
        color: Theme.isLight ? Theme.trackBg : Theme.threadBg

        Rectangle {
            id: fill
            anchors.left: parent.left
            anchors.top: parent.top
            anchors.bottom: parent.bottom
            width: parent.width * root.clamped
            radius: parent.radius
            opacity: root.muted ? 0.35 : (root.passive ? 0.55 : 1)
            gradient: Gradient {
                orientation: Gradient.Horizontal
                GradientStop { position: 0.0; color: root.on ? Theme.vermBurn : Theme.vermDimDeep }
                GradientStop { position: 1.0; color: root.on ? Theme.vermLit : Theme.vermDim }
            }
            Behavior on width { enabled: !dragArea.pressed; NumberAnimation { duration: Motion.fast } }
            Behavior on opacity { NumberAnimation { duration: Motion.fast } }
        }

        Rectangle {
            id: knob
            x: Math.max(0, Math.min(track.width - width, track.width * root.clamped - width / 2))
            anchors.verticalCenter: parent.verticalCenter
            width: 2.5 * root.s
            height: 11 * root.s
            radius: 2 * root.s
            color: !root.on || root.muted ? Theme.mutedText
                : (root.lit ? Theme.bright : Theme.isLight ? Theme.cream : Theme.tickRest)
            Behavior on x { enabled: !dragArea.pressed; NumberAnimation { duration: Motion.fast } }
            Behavior on color { ColorAnimation { duration: Motion.fast } }
        }

        MouseArea {
            id: dragArea
            objectName: "levelDragArea"
            anchors.fill: parent
            anchors.margins: -8 * root.s
            hoverEnabled: true
            preventStealing: true
            enabled: root.enabled && root.on
            cursorShape: enabled ? (pressed ? Qt.ClosedHandCursor : Qt.PointingHandCursor) : Qt.ArrowCursor
            function setFromX(mx) {
                const v = Math.max(0, Math.min(1, (mx - 8 * root.s) / Math.max(1, track.width)));
                root.moved(v);
            }
            onPressed: (e) => {
                root.pointerFocus = true;
                root.keyboardInteracting = false;
                root.forceActiveFocus(Qt.MouseFocusReason);
                root.focusRequested();
                setFromX(e.x);
            }
            onPositionChanged: (e) => { if (pressed) setFromX(e.x); }
            onReleased: if (root.enabled && root.on) root.committed(root.clamped)
        }
    }

    Text {
        id: pct
        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter
        width: Math.max(32, Math.round(38 * root.s))
        horizontalAlignment: Text.AlignRight
        elide: Text.ElideRight
        maximumLineCount: 1
        text: root.valueLabel.length > 0 ? root.valueLabel : Math.round(root.clamped * 100) + "%"
        textFormat: Text.PlainText
        color: root.lit ? Theme.primaryText : (root.on && !root.muted ? Theme.secondaryText : Theme.mutedText)
        font.family: Theme.font
        font.pixelSize: Theme.px(10, root.s, 9.5)
        font.weight: Font.DemiBold
        font.features: { "tnum": 1 }
    }
}
