import QtQuick
import "Singletons"

/**
 * Settings surface header: its uppercase title on the left, with a cog at the
 * index or a back chevron on a sub-surface at the right, plus an optional
 * trailing slot for contextual actions. The header strip is the back target,
 * but the click is handled at the pill level, so the chevron is a pure visual.
 */
Item {
    id: head

    property real s: 1
    property string title: ""
    property bool showBack: false
    property bool showDivider: false
    default property alias trailing: rightSlot.data

    width: parent ? parent.width : 0
    height: (Theme.settingsHeaderHeight + (showDivider ? 8 : 0)) * head.s

    Item {
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        height: Theme.settingsHeaderHeight * head.s

        Text {
            anchors.left: parent.left
            anchors.right: rightSlot.left
            anchors.verticalCenter: parent.verticalCenter
            text: head.title
            textFormat: Text.PlainText
            elide: Text.ElideRight
            color: Theme.isLight ? Theme.secondaryText : Theme.subtle
            font.family: Theme.font
            font.pixelSize: Theme.headingSize * head.s
            font.weight: Theme.headingWeight
            font.capitalization: Font.AllUppercase
            font.letterSpacing: Theme.headingTracking * head.s
        }

        Item {
            id: rightSlot
            anchors.right: cog.left
            anchors.rightMargin: width > 0 ? 10 * head.s : 0
            anchors.verticalCenter: parent.verticalCenter
            width: childrenRect.width
            height: childrenRect.height
        }

        GlyphIcon {
            id: cog
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            width: 16 * head.s
            height: 16 * head.s
            name: head.showBack ? "chevron-left" : "cog"
            color: Theme.iconDim
            stroke: head.showBack ? 2.2 : 1.7
        }
    }
}
