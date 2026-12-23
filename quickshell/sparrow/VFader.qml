import QtQuick
import QtQuick.Controls
import "Singletons"

/**
 * Vertical filament fader: a thin matte thread with a rising fill and a flat
 * tick marker. Readout stays visible at rest for scannable levels and brightens on
 * hover, focus, or drag. Supports optional secondaryLabel (e.g. media name or
 * Output/Input), passive dimming for passive capture/monitor streams, and
 * accessible labels without floating name overlays.
 */
Control {
    id: root
    background: null
    padding: 0

    property real s: 1
    property string icon: ""
    property real value: 0.5
    property string valueLabel: ""
    property string subLabel: ""
    property string secondaryLabel: ""
    property string tipTitle: ""
    property string tipDesc: ""
    property bool subPersistent: true
    property bool focused: false
    property bool passive: false
    property bool pointerFocus: false
    property bool keyboardInteracting: false
    readonly property bool keyboardFocusVisible: activeFocus && !pointerFocus
        && (keyboardInteracting || focusReason === Qt.TabFocusReason || focusReason === Qt.BacktabFocusReason)
    onActiveFocusChanged: if (!activeFocus) {
        pointerFocus = false;
        keyboardInteracting = false;
    }
    Accessible.role: Accessible.Slider
    Accessible.name: root.tipTitle || root.subLabel || "Level"
    Accessible.description: root.tipDesc || root.secondaryLabel

    signal moved(real v)
    signal committed(real v)

    readonly property real clampedValue: isFinite(root.value) ? Math.max(0, Math.min(1, root.value)) : 0
    readonly property bool levelHovered: dragArea.containsMouse || selfHover.hovered
    readonly property bool pressed: dragArea.pressed
    readonly property bool lit: root.enabled && (focused || keyboardFocusVisible || levelHovered || pressed)
    readonly property bool muted: {
        const lbl = (root.valueLabel || "").trim().toLowerCase();
        return lbl === "off" || lbl === "muted";
    }

    readonly property real trackH: 86 * s
    readonly property real readoutSize: Math.max(9, Math.round(9.5 * root.s * 2) / 2)
    readonly property real subSize: Math.max(9, Math.round(9.5 * root.s * 2) / 2)
    readonly property real secSize: Math.max(8.5, Math.round(8.8 * root.s * 2) / 2)

    activeFocusOnTab: true
    opacity: root.enabled ? (root.passive ? 0.68 : 1) : 0.38
    Behavior on opacity { NumberAnimation { duration: Motion.fast } }

    HoverHandler {
        id: selfHover
    }

    /**
     * Live tick centre in this fader's coordinates. tick.y and root.width are
     * voided because mapToItem creates no QML dependency on the source item's
     * transform.
     */
    readonly property point tickCenter: {
        void tick.y;
        void root.width;
        return tick.mapToItem(root, tick.width / 2, tick.height / 2);
    }

    implicitWidth: 54 * s
    implicitHeight: trackH + (subLabel.length ? (secondaryLabel.length ? 68 : 56) : 44) * s

    function step(deltaPct) {
        if (!root.enabled || !isFinite(deltaPct))
            return;
        const v = Math.max(0, Math.min(1, root.clampedValue + deltaPct / 100));
        root.moved(v);
        root.committed(v);
    }

    Keys.onUpPressed: (e) => { pointerFocus = false; keyboardInteracting = true; step(2); e.accepted = true; }
    Keys.onDownPressed: (e) => { pointerFocus = false; keyboardInteracting = true; step(-2); e.accepted = true; }
    Keys.onLeftPressed: (e) => { pointerFocus = false; keyboardInteracting = true; step(-2); e.accepted = true; }
    Keys.onRightPressed: (e) => { pointerFocus = false; keyboardInteracting = true; step(2); e.accepted = true; }

    Rectangle {
        id: focusRail
        objectName: "faderFocusRail"
        anchors.top: parent.top
        anchors.topMargin: -3 * root.s
        anchors.bottom: iconBox.bottom
        anchors.bottomMargin: -3 * root.s
        anchors.horizontalCenter: parent.horizontalCenter
        width: Math.min(parent.width - 4 * root.s, 40 * root.s)
        radius: Motion.rSmall * root.s
        color: root.keyboardFocusVisible ? Qt.alpha(Theme.onGlow, 0.08) : "transparent"
        border.width: root.keyboardFocusVisible ? 1 : 0
        border.color: Qt.alpha(Theme.onGlow, 0.48)
        Behavior on color { ColorAnimation { duration: Motion.fast } }
    }

    Item {
        id: trackArea
        anchors.top: parent.top
        anchors.horizontalCenter: parent.horizontalCenter
        width: 22 * root.s
        height: root.trackH

        Rectangle {
            id: thread
            anchors.horizontalCenter: parent.horizontalCenter
            width: 2 * root.s
            height: parent.height
            radius: width / 2
            color: Theme.isLight ? Theme.trackBg : Theme.threadBg

            Rectangle {
                id: fill
                anchors.bottom: parent.bottom
                anchors.left: parent.left
                anchors.right: parent.right
                height: parent.height * root.clampedValue
                radius: parent.radius
                opacity: root.muted ? 0.32 : (root.passive ? 0.55 : 1)
                gradient: Gradient {
                    GradientStop { position: 0.0; color: root.lit ? Theme.vermLit : Theme.vermDim }
                    GradientStop { position: 1.0; color: root.lit ? Theme.vermBurn : Theme.vermDimDeep }
                }
                Behavior on height { enabled: !dragArea.pressed; NumberAnimation { duration: Motion.fast } }
                Behavior on opacity { NumberAnimation { duration: Motion.fast } }
            }
        }

        Rectangle {
            id: tick
            anchors.horizontalCenter: parent.horizontalCenter
            y: Math.max(0, Math.min(root.trackH - height,
                (1 - root.clampedValue) * root.trackH - height / 2))
            width: 11 * root.s
            height: 2.5 * root.s
            radius: 2 * root.s
            color: root.muted ? Theme.mutedText : Theme.isLight ? Theme.cream : Theme.tickRest
            opacity: root.focused ? 0 : 1
            Behavior on opacity { NumberAnimation { duration: Motion.fast } }
            Behavior on y { enabled: !dragArea.pressed; NumberAnimation { duration: Motion.fast } }
        }

        MouseArea {
            id: dragArea
            objectName: "levelDragArea"
            anchors.fill: parent
            anchors.margins: -10 * root.s
            enabled: root.enabled
            hoverEnabled: true
            preventStealing: true
            cursorShape: root.enabled ? (pressed ? Qt.ClosedHandCursor : Qt.PointingHandCursor) : Qt.ArrowCursor
            function setFromY(my) {
                if (!root.enabled)
                    return;
                const v = 1 - Math.max(0, Math.min(1, (my - 10 * root.s) / root.trackH));
                root.moved(v);
            }
            onPressed: (e) => {
                root.pointerFocus = true;
                root.keyboardInteracting = false;
                root.forceActiveFocus(Qt.MouseFocusReason);
                setFromY(e.y);
            }
            onPositionChanged: (e) => { if (pressed) setFromY(e.y); }
            onReleased: if (root.enabled) root.committed(root.clampedValue)
        }
    }

    Text {
        id: readout
        objectName: "faderReadout"
        anchors.top: trackArea.bottom
        anchors.topMargin: 7 * root.s
        anchors.horizontalCenter: parent.horizontalCenter
        width: Math.max(0, parent.width - 4 * root.s)
        horizontalAlignment: Text.AlignHCenter
        elide: Text.ElideRight
        maximumLineCount: 1
        text: root.valueLabel
        textFormat: Text.PlainText
        color: root.lit ? Theme.primaryText : (root.muted ? Theme.mutedText : Theme.secondaryText)
        font.family: Theme.font
        font.pixelSize: root.readoutSize
        font.weight: Font.DemiBold
        font.features: { "tnum": 1 }
    }

    Item {
        id: iconBox
        anchors.top: readout.bottom
        anchors.topMargin: 3 * root.s
        anchors.horizontalCenter: parent.horizontalCenter
        width: 18 * root.s
        height: 18 * root.s

        GlyphIcon {
            anchors.fill: parent
            name: root.icon
            color: root.lit ? Theme.primaryText : (root.muted ? Theme.mutedText : Theme.iconDim)
            stroke: 1.7
        }
    }

    Text {
        id: primaryLabel
        visible: root.subLabel.length > 0
        opacity: root.subPersistent || root.lit ? 1 : 0.72
        anchors.top: iconBox.bottom
        anchors.topMargin: 1 * root.s
        anchors.horizontalCenter: parent.horizontalCenter
        width: Math.max(0, parent.width - 4 * root.s)
        text: root.subLabel
        textFormat: Text.PlainText
        horizontalAlignment: Text.AlignHCenter
        elide: Text.ElideRight
        maximumLineCount: 1
        color: root.lit ? Theme.primaryText : (root.subPersistent ? Theme.secondaryText : Theme.mutedText)
        font.family: Theme.font
        font.pixelSize: root.subSize
        font.weight: Font.DemiBold
        font.letterSpacing: 0.3 * root.s
        Behavior on opacity { NumberAnimation { duration: Motion.fast } }
    }

    Text {
        id: secLabel
        visible: root.secondaryLabel.length > 0
        anchors.top: primaryLabel.bottom
        anchors.topMargin: 0
        anchors.horizontalCenter: parent.horizontalCenter
        width: Math.max(0, parent.width - 4 * root.s)
        text: root.secondaryLabel
        textFormat: Text.PlainText
        horizontalAlignment: Text.AlignHCenter
        elide: Text.ElideRight
        maximumLineCount: 1
        color: Theme.mutedText
        font.family: Theme.font
        font.pixelSize: root.secSize
        font.weight: Font.Normal
    }

}
