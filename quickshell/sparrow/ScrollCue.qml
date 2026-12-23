import QtQuick
import "Singletons"

/**
 * Lightweight overflow scrollbar cue for Flickable / ListView containers.
 * Invisible when content fits; fades in cleanly when overflowing and brightens
 * while actively scrolling or hovered.
 */
Item {
    id: cue

    required property Flickable flick
    property real s: 1
    property real inset: 2 * s

    readonly property bool overflowing: flick && flick.contentHeight > flick.height + 2
    readonly property real ratio: overflowing
        ? Math.max(0.14, Math.min(1, flick.visibleArea.heightRatio)) : 1
    readonly property real pos: overflowing
        ? Math.max(0, Math.min(1 - ratio, flick.visibleArea.yPosition)) : 0
    readonly property bool active: flick && (flick.moving || cueHover.hovered)

    anchors.top: flick ? flick.top : undefined
    anchors.bottom: flick ? flick.bottom : undefined
    anchors.right: flick ? flick.right : undefined
    anchors.topMargin: inset
    anchors.bottomMargin: inset
    anchors.rightMargin: inset
    width: Math.max(3, Math.round(3.5 * s))
    z: 10
    visible: overflowing

    HoverHandler { id: cueHover }

    Rectangle {
        x: 0
        width: parent.width
        height: Math.max(18 * cue.s, parent.height * cue.ratio)
        y: Math.max(0, Math.min(parent.height - height, parent.height * cue.pos))
        radius: width / 2
        color: cue.active ? Theme.accentText : Theme.mutedText
        opacity: cue.active ? 0.78 : 0.32
        Behavior on opacity { NumberAnimation { duration: Motion.fast } }
        Behavior on color { ColorAnimation { duration: Motion.fast } }
    }
}
