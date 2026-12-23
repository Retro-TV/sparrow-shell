import QtQuick
import "Singletons"

/**
 * Compact Sparrow action button with semantic variants, hover/press/focus/disabled
 * states, and WCAG-safe contrast floors across light and dark dynamic palettes.
 */
Rectangle {
    id: btn

    property real s: 1
    property string text: ""
    property string glyph: ""
    /** "primary" | "secondary" | "danger" | "ghost" */
    property string variant: "secondary"
    property bool compact: false
    property bool active: false
    signal clicked()

    readonly property bool hovered: area.containsMouse
    readonly property bool pressed: area.pressed
    readonly property bool isPrimary: variant === "primary"
    readonly property bool isDanger: variant === "danger"
    readonly property bool isGhost: variant === "ghost"

    readonly property color fg: !enabled ? Theme.disabledText
        : isPrimary ? Theme.accentFillInk
        : isDanger ? Theme.danger
        : active ? Theme.styleActiveInk
        : isGhost ? (hovered ? Theme.primaryText : Theme.secondaryText)
        : Theme.primaryText

    readonly property color bgRest: !enabled ? Qt.alpha(Theme.tileBg, 0.7)
        : isPrimary ? Theme.accentFill
        : isDanger ? Qt.alpha(Theme.danger, Theme.studio ? 0.16 : 0.12)
        : active ? Theme.styleActiveBg
        : isGhost ? "transparent"
        : (Theme.studio ? Theme.styleGroupBg : "transparent")

    readonly property color borderRest: !enabled ? Theme.hairSoft
        : isPrimary ? "transparent"
        : isDanger ? (Theme.studio ? "transparent" : Qt.alpha(Theme.danger, 0.45))
        : active ? Theme.styleActiveBorder
        : isGhost ? "transparent"
        : (Theme.studio ? "transparent" : Theme.hair)

    activeFocusOnTab: enabled
    implicitHeight: Math.round((compact ? 24 : 28) * s)
    implicitWidth: Math.max(implicitHeight, row.implicitWidth + (compact ? 16 : 22) * s)
    radius: (compact ? Theme.styleControlRadius : (Theme.studio ? 9 : 8)) * s
    color: bgRest
    border.width: activeFocus ? 1.5 : (borderRest === "transparent" ? 0 : 1)
    border.color: activeFocus ? Theme.focusRing
        : (hovered && enabled ? (isDanger ? Theme.danger : Theme.frameBorder) : borderRest)
    opacity: enabled ? 1 : 0.48
    scale: pressed && enabled ? 0.97 : 1

    Behavior on color { ColorAnimation { duration: Motion.fast } }
    Behavior on border.color { ColorAnimation { duration: Motion.fast } }
    Behavior on scale { NumberAnimation { duration: Motion.fast; easing.type: Motion.easeStandard } }

    Accessible.role: Accessible.Button
    Accessible.name: text
    Accessible.focusable: enabled
    Accessible.onPressAction: if (enabled) clicked()

    Keys.onPressed: (e) => {
        if (!enabled)
            return;
        if (e.key === Qt.Key_Return || e.key === Qt.Key_Enter || e.key === Qt.Key_Space) {
            if (!e.isAutoRepeat)
                clicked();
            e.accepted = true;
        }
    }

    Rectangle {
        anchors.fill: parent
        radius: parent.radius
        color: !btn.enabled ? "transparent"
            : btn.pressed ? Qt.alpha(btn.fg, 0.16)
            : btn.hovered ? Qt.alpha(btn.fg, btn.isPrimary ? 0.10 : 0.08)
            : "transparent"
        Behavior on color { ColorAnimation { duration: Motion.fast } }
    }

    Row {
        id: row
        anchors.centerIn: parent
        spacing: 5 * btn.s

        GlyphIcon {
            visible: btn.glyph.length > 0
            anchors.verticalCenter: parent.verticalCenter
            width: (btn.compact ? 12 : 14) * btn.s
            height: width
            name: btn.glyph
            color: btn.fg
            stroke: 1.8
        }

        Text {
            visible: btn.text.length > 0
            anchors.verticalCenter: parent.verticalCenter
            text: btn.text
            textFormat: Text.PlainText
            color: btn.fg
            font.family: Theme.font
            font.pixelSize: Theme.px(btn.compact ? 10 : 10.5, btn.s, 9.5)
            font.weight: Font.DemiBold
            font.letterSpacing: 0.25 * btn.s
        }
    }

    MouseArea {
        id: area
        anchors.fill: parent
        anchors.margins: btn.compact ? -2 * btn.s : 0
        enabled: btn.enabled
        hoverEnabled: true
        cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
        onClicked: btn.clicked()
    }
}
