pragma ComponentBehavior: Bound

import QtQuick
import "Singletons"

/**
 * Recessed segmented choice control. `options` is a list of `{ label, value }`;
 * the selected option fills with `Theme.accentContainer` + crisp accent border
 * and `Theme.accentContainerInk` text for high legibility across light and dark
 * dynamic palettes.
 */
Rectangle {
    id: seg

    property real s: 1
    property var options: []
    property var value
    signal picked(var value)

    /**
     * When `flushLeft`, the control shifts left slightly so the first option
     * aligns optically with the label column above it.
     */
    property bool flushLeft: false

    readonly property real pad: 1
    readonly property real edgePad: seg.pad + 9 * seg.s

    x: seg.flushLeft ? -seg.edgePad : 0
    width: pills.implicitWidth + 2 * pad
    height: pills.implicitHeight + 2 * pad
    radius: 9 * seg.s
    color: "transparent"

    Row {
        id: pills
        anchors.centerIn: parent
        spacing: 2 * seg.s

        Repeater {
            model: seg.options

            Rectangle {
                id: opt
                required property var modelData
                readonly property bool current: seg.value === modelData.value
                readonly property bool optionEnabled: seg.enabled && modelData.enabled !== false
                property bool hovered: false

                width: optLabel.implicitWidth + 18 * seg.s
                height: optLabel.implicitHeight + 12 * seg.s
                radius: 8 * seg.s
                color: opt.current ? Qt.alpha(Theme.onGlow, 0.16) : (opt.hovered && opt.optionEnabled ? Theme.frameBg : "transparent")
                scale: optArea.pressed && opt.optionEnabled ? 0.97 : 1
                Behavior on color { ColorAnimation { duration: Motion.fast } }
                Behavior on scale { NumberAnimation { duration: Motion.fast; easing.type: Motion.easeStandard } }

                Accessible.role: Accessible.RadioButton
                Accessible.name: opt.modelData.label
                Accessible.checked: opt.current

                Text {
                    id: optLabel
                    anchors.centerIn: parent
                    text: opt.modelData.label
                    textFormat: Text.PlainText
                    color: !opt.optionEnabled ? Theme.disabledText
                        : (opt.current ? Theme.cream : Theme.isLight ? Theme.secondaryText : Theme.subtle)
                    font.family: Theme.font
                    font.pixelSize: 10.5 * seg.s
                    font.weight: Font.Bold
                    font.letterSpacing: 0.3 * seg.s
                }

                MouseArea {
                    id: optArea
                    anchors.fill: parent
                    hoverEnabled: true
                    enabled: opt.optionEnabled
                    cursorShape: opt.optionEnabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                    onEntered: opt.hovered = true
                    onExited: opt.hovered = false
                    onClicked: seg.picked(opt.modelData.value)
                }
            }
        }
    }
}
