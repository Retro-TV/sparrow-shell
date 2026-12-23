import QtQuick
import "Singletons"

/**
 * Toggle switch: high-contrast accent fill when ON (`Theme.accentFill` +
 * `Theme.accentFillInk` knob), recessed matte tile when OFF, with hover,
 * press-stretch, focus ring, and disabled feedback.
 */
Rectangle {
    id: toggle

    property real s: 1
    property bool on: false
    signal toggled()

    readonly property bool hovered: area.containsMouse
    readonly property bool pressed: area.pressed

    activeFocusOnTab: enabled
    width: Math.round(32 * s)
    height: Math.round(18 * s)
    radius: height / 2
    color: on ? Theme.accentFill : (hovered && enabled ? Theme.frameBg : Theme.tileBg)
    border.width: activeFocus ? 1.5 : (on ? 0 : 1)
    border.color: activeFocus ? Theme.focusRing
        : (hovered && enabled ? Theme.frameBorder : Theme.border)
    opacity: enabled ? 1 : 0.42
    Behavior on color { ColorAnimation { duration: Motion.fast } }
    Behavior on border.color { ColorAnimation { duration: Motion.fast } }

    Accessible.role: Accessible.CheckBox
    Accessible.checked: on
    Accessible.focusable: enabled
    Accessible.onToggleAction: if (enabled) toggled()

    Keys.onPressed: (e) => {
        if (!enabled)
            return;
        if (e.key === Qt.Key_Return || e.key === Qt.Key_Enter || e.key === Qt.Key_Space) {
            if (!e.isAutoRepeat)
                toggled();
            e.accepted = true;
        }
    }

    Rectangle {
        id: knob
        readonly property real baseD: Math.round(12 * toggle.s)
        readonly property real pad: Math.round(3 * toggle.s)
        anchors.verticalCenter: parent.verticalCenter
        width: toggle.pressed && toggle.enabled ? baseD + Math.round(2 * toggle.s) : baseD
        height: baseD
        radius: height / 2
        color: toggle.on ? Theme.accentFillInk
            : (toggle.hovered && toggle.enabled ? Theme.primaryText : Theme.secondaryText)
        x: toggle.on ? toggle.width - width - pad : pad
        Behavior on x { NumberAnimation { duration: Motion.fast; easing.type: Motion.easeStandard } }
        Behavior on width { NumberAnimation { duration: Motion.fast; easing.type: Motion.easeStandard } }
        Behavior on color { ColorAnimation { duration: Motion.fast } }
    }

    MouseArea {
        id: area
        anchors.fill: parent
        anchors.margins: -4 * toggle.s
        enabled: toggle.enabled
        hoverEnabled: true
        cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
        onClicked: toggle.toggled()
    }
}
