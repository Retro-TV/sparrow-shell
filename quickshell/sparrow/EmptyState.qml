import QtQuick
import "Singletons"

/**
 * Structured empty/unavailable state card for hardware and data surfaces.
 * Keeps copy concise and pairs an optional real action CTA when applicable.
 */
Rectangle {
    id: empty

    property real s: 1
    property string glyph: ""
    property string title: ""
    property string subtitle: ""
    property string actionLabel: ""
    property string actionVariant: "secondary"
    property bool compact: false
    signal actionTriggered()

    width: parent ? parent.width : 0
    implicitHeight: col.implicitHeight + (compact ? 20 : 26) * s
    radius: Theme.styleGroupRadius * s
    color: Theme.styleGroupBg
    border.width: 0

    Column {
        id: col
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter
        anchors.leftMargin: 14 * empty.s
        anchors.rightMargin: 14 * empty.s
        spacing: (empty.compact ? 5 : 7) * empty.s

        Rectangle {
            visible: empty.glyph.length > 0
            anchors.horizontalCenter: parent.horizontalCenter
            width: (empty.compact ? 28 : 34) * empty.s
            height: width
            radius: 9 * empty.s
            color: Theme.studio ? Theme.styleHoverBg : "transparent"
            border.width: 0

            GlyphIcon {
                anchors.centerIn: parent
                width: (empty.compact ? 14 : 17) * empty.s
                height: width
                name: empty.glyph
                color: Theme.iconDim
                stroke: 1.8
            }
        }

        Text {
            visible: empty.title.length > 0
            width: parent.width
            horizontalAlignment: Text.AlignHCenter
            text: empty.title
            textFormat: Text.PlainText
            color: Theme.primaryText
            font.family: Theme.font
            font.pixelSize: Theme.px(empty.compact ? 11 : 12, empty.s, 10.5)
            font.weight: Font.DemiBold
            wrapMode: Text.WordWrap
        }

        Text {
            visible: empty.subtitle.length > 0
            width: parent.width
            horizontalAlignment: Text.AlignHCenter
            text: empty.subtitle
            textFormat: Text.PlainText
            color: Theme.secondaryText
            font.family: Theme.font
            font.pixelSize: Theme.px(10, empty.s, 9.5)
            font.weight: Font.Normal
            wrapMode: Text.WordWrap
            lineHeight: 1.25
        }

        ActionButton {
            visible: empty.actionLabel.length > 0
            anchors.horizontalCenter: parent.horizontalCenter
            s: empty.s
            compact: true
            text: empty.actionLabel
            variant: empty.actionVariant
            onClicked: empty.actionTriggered()
        }
    }
}
