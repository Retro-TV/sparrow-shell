import QtQuick
import "Singletons"

/**
 * Compact status/metadata pill for surface headers, badges, and inline tags.
 */
Rectangle {
    id: chip

    property real s: 1
    property string text: ""
    property string glyph: ""
    /** "neutral" | "accent" | "danger" | "muted" */
    property string tone: "neutral"
    property bool showDot: false
    property bool uppercase: false

    readonly property bool isAccent: tone === "accent"
    readonly property bool isDanger: tone === "danger"
    readonly property bool isMuted: tone === "muted"

    readonly property color ink: isAccent ? Theme.styleActiveInk
        : isDanger ? Theme.danger
        : isMuted ? Theme.mutedText
        : Theme.secondaryText

    implicitHeight: Math.max(18, Math.round(20 * s))
    implicitWidth: Math.max(implicitHeight, row.implicitWidth + 12 * s)
    radius: height / 2
    color: isAccent ? Theme.styleActiveBg
        : isDanger ? Qt.alpha(Theme.danger, Theme.studio ? 0.16 : 0.14)
        : (Theme.studio ? Theme.styleGroupBg : "transparent")
    border.width: Theme.studio ? 0 : (isAccent || isDanger ? 1 : 0)
    border.color: isAccent ? Theme.styleActiveBorder
        : isDanger ? Qt.alpha(Theme.danger, 0.45)
        : "transparent"

    Row {
        id: row
        anchors.centerIn: parent
        spacing: 4 * chip.s

        Rectangle {
            visible: chip.showDot
            anchors.verticalCenter: parent.verticalCenter
            width: Math.max(4, 5 * chip.s)
            height: width
            radius: width / 2
            color: chip.isDanger ? Theme.danger : Theme.onGlow
        }

        GlyphIcon {
            visible: chip.glyph.length > 0
            anchors.verticalCenter: parent.verticalCenter
            width: Math.max(10, 11 * chip.s)
            height: width
            name: chip.glyph
            color: chip.ink
            stroke: 1.8
        }

        Text {
            visible: chip.text.length > 0
            anchors.verticalCenter: parent.verticalCenter
            text: chip.text
            textFormat: Text.PlainText
            color: chip.ink
            font.family: Theme.font
            font.pixelSize: Theme.px(9.5, chip.s, 9)
            font.weight: Font.DemiBold
            font.capitalization: chip.uppercase ? Font.AllUppercase : Font.MixedCase
            font.letterSpacing: (chip.uppercase ? 0.8 : 0.2) * chip.s
            font.features: { "tnum": 1 }
        }
    }
}
