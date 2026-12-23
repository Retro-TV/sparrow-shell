pragma ComponentBehavior: Bound

import QtQuick
import "Singletons"

Row {
    id: root
    property real s: 1
    property bool live: true
    readonly property var item: Cards.current
    readonly property bool recap: item?.kind === "recap"
    spacing: 10 * s
    onLiveChanged: if (!live) Cards.hovered = false
    Component.onDestruction: if (live) Cards.hovered = false

    HoverHandler {
        enabled: root.live
        onHoveredChanged: Cards.hovered = hovered
    }

    Rectangle {
        visible: !!root.item && !root.recap
        width: 58 * root.s
        height: 46 * root.s
        radius: 7 * root.s
        color: Theme.frameBg
        border.color: Theme.frameBorder
        clip: true
        Image {
            anchors.fill: parent
            visible: root.item?.kind === "screenshot"
            source: visible ? root.item.url : ""
            asynchronous: true
            fillMode: Image.PreserveAspectCrop
            sourceSize: Qt.size(256, 192)
        }
        GlyphIcon {
            visible: root.item?.kind === "recording"
            anchors.centerIn: parent
            width: 19 * root.s
            height: width
            name: "video"
            color: Theme.onGlow
        }
    }

    Column {
        visible: !!root.item
        width: Math.max(0, root.width - (root.recap ? 0 : 68 * root.s))
        spacing: 3 * root.s
        Text {
            width: parent.width
            text: !root.item ? "" : root.recap
                ? root.item.count + (root.item.count === 1 ? " missed notification" : " missed notifications")
                : root.item.kind === "screenshot" ? "Screenshot saved" : "Recording saved"
            color: Theme.primaryText
            elide: Text.ElideRight
            font.family: Theme.font
            font.pixelSize: Math.max(11, 12 * root.s)
        }
        Text {
            width: parent.width
            visible: !root.recap && !!root.item
            text: Cards.feedback || root.item?.name || ""
            color: Theme.secondaryText
            elide: Text.ElideRight
            font.family: Theme.font
            font.pixelSize: Math.max(9, 10 * root.s)
        }
        Row {
            spacing: 4 * root.s
            ActionButton { s: root.s; compact: true; text: "Open"; enabled: root.live && !Cards.busy; onClicked: Cards.act("open") }
            ActionButton {
                s: root.s
                compact: true
                visible: !root.recap
                text: "Copy file"
                enabled: root.live && !Cards.busy
                onClicked: Cards.act("copy")
            }
            ActionButton {
                s: root.s
                compact: true
                text: "Dismiss"
                enabled: root.live && !!root.item
                onClicked: if (root.item) Cards.dismiss(root.item.id)
            }
        }
    }
}
