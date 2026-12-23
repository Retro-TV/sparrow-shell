import QtQuick
import "Singletons"

/**
 * One Activity item: a glyph or live dot, plus a short label when it has one.
 * With an action it is a button: hover, press and focus states, a tooltip that
 * says what a click does, and Enter/Space. The host performs the action.
 */
Rectangle {
    id: chip

    required property var item
    property real s: 1
    property bool interactive: false
    signal activated()

    readonly property bool actionable: interactive && !!item.action
    readonly property string title: item.title || item.label
    readonly property string hint: item.hint || ""
    readonly property bool hovered: area.containsMouse
    readonly property bool pressed: area.pressed

    function activate() {
        if (actionable)
            activated();
    }

    objectName: "activityChip:" + (item.id || "")
    activeFocusOnTab: actionable
    scale: pressed ? 0.94 : 1
    Behavior on scale { NumberAnimation { duration: Motion.fast } }

    Accessible.role: actionable ? Accessible.Button : Accessible.StaticText
    Accessible.name: hint.length > 0 && actionable ? title + ". " + hint : title
    Accessible.focusable: actionable
    Accessible.onPressAction: activate()

    Keys.onPressed: (e) => {
        if (e.key !== Qt.Key_Return && e.key !== Qt.Key_Enter && e.key !== Qt.Key_Space)
            return;
        if (!e.isAutoRepeat)
            activate();
        e.accepted = actionable;
    }

    readonly property bool danger: item.tone === "danger"
    readonly property bool accent: item.tone === "accent"
    readonly property color ink: danger ? Theme.danger
        : (accent ? Theme.accentContainerInk : (item.tone === "active" ? Theme.primaryText : Theme.secondaryText))

    implicitHeight: Math.round(20 * s)
    implicitWidth: Math.max(implicitHeight, content.implicitWidth + 12 * s)
    radius: height / 2
    color: accent ? Theme.accentContainer : Theme.styleGroupBg
    border.width: activeFocus ? 2 : 1
    border.color: hovered || activeFocus ? Theme.focusRing : (danger ? Theme.danger : "transparent")

    Rectangle {
        anchors.fill: parent
        radius: parent.radius
        color: chip.pressed ? Qt.alpha(chip.ink, 0.22)
            : (chip.hovered ? Qt.alpha(chip.ink, 0.11) : "transparent")
    }

    Row {
        id: content
        opacity: chip.item.dim ? 0.6 : 1
        anchors.centerIn: parent
        spacing: 4 * chip.s

        Rectangle {
            visible: chip.danger
            anchors.verticalCenter: parent.verticalCenter
            width: 7 * chip.s
            height: width
            radius: width / 2
            color: Theme.danger
        }

        GlyphIcon {
            visible: chip.item.glyph.length > 0
            anchors.verticalCenter: parent.verticalCenter
            width: 12 * chip.s
            height: width
            name: chip.item.glyph
            color: chip.ink
            stroke: 1.8
        }

        Text {
            visible: text.length > 0
            anchors.verticalCenter: parent.verticalCenter
            text: chip.item.label
            textFormat: Text.PlainText
            color: chip.ink
            font.family: Theme.font
            font.pixelSize: Theme.px(10, chip.s, 9)
            font.weight: Font.DemiBold
            font.features: { "tnum": 1 }
        }
    }

    MouseArea {
        id: area
        anchors.fill: parent
        anchors.margins: -4 * chip.s
        enabled: chip.actionable
        hoverEnabled: enabled
        cursorShape: Qt.PointingHandCursor
        onClicked: chip.activate()
    }

    Tooltip {
        s: chip.s
        placement: "below"
        title: chip.title
        desc: chip.hint
        show: chip.item.tooltip !== false && chip.actionable && (chip.hovered || chip.activeFocus)
    }
}
