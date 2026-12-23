pragma ComponentBehavior: Bound

import QtQuick
import "Singletons"

/**
 * IDLE / LOCK sub-surface: live Keep-awake toggle (same `Flags.keepAwake`
 * owner as Mixer) paired with auto-lock, screen-off, and suspend timeout
 * controls watched live by Sparrow's IdleMonitor service.
 */
SettingsSurface {
    id: root

    backSurface: "settings"
    implicitHeight: content.implicitHeight

    readonly property var lockOptions: [
        { label: "Off", value: 0 }, { label: "1m", value: 1 }, { label: "3m", value: 3 },
        { label: "5m", value: 5 }, { label: "10m", value: 10 }, { label: "15m", value: 15 }
    ]
    readonly property var screenOptions: [
        { label: "Off", value: 0 }, { label: "3m", value: 3 }, { label: "5m", value: 5 },
        { label: "10m", value: 10 }, { label: "15m", value: 15 }
    ]
    readonly property var suspendOptions: [
        { label: "Off", value: 0 }, { label: "15m", value: 15 },
        { label: "30m", value: 30 }, { label: "60m", value: 60 }
    ]

    rows: [
        { item: awakeRow, kind: "toggle", get: function () { return Flags.keepAwake; }, set: function (v) { Flags.keepAwake = v; } },
        { item: lockRow, kind: "seg", vals: root.lockOptions.map(function (o) { return o.value; }), get: function () { return Flags.idleLockMin; }, set: function (v) { Flags.idleLockMin = v; } },
        { item: screenRow, kind: "seg", vals: root.screenOptions.map(function (o) { return o.value; }), get: function () { return Flags.idleScreenOffMin; }, set: function (v) { Flags.idleScreenOffMin = v; } },
        { item: suspendRow, kind: "seg", vals: root.suspendOptions.map(function (o) { return o.value; }), get: function () { return Flags.idleSuspendMin; }, set: function (v) { Flags.idleSuspendMin = v; } }
    ]

    component IdleRow: Item {
        id: irow
        property string name: ""
        property bool last: false
        default property alias seg: segSlot.data
        readonly property real s: root.s
        readonly property bool focused: root.focusRowItem === irow

        width: parent ? parent.width : 0
        height: col.implicitHeight + 18 * irow.s

        HoverHandler {
            id: ih
            onHoveredChanged: root.reportRowHover(irow, hovered)
        }

        Rectangle {
            anchors.fill: parent
            anchors.topMargin: 2 * irow.s
            anchors.bottomMargin: 2 * irow.s
            radius: 9 * irow.s
            color: (ih.hovered || irow.focused) ? Theme.frameBg : "transparent"
            border.width: irow.focused ? 1 : 0
            border.color: Qt.alpha(Theme.focusRing, 0.45)
            Behavior on color { ColorAnimation { duration: Motion.fast } }
        }

        Column {
            id: col
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.leftMargin: 10 * irow.s
            anchors.rightMargin: 10 * irow.s
            anchors.verticalCenter: parent.verticalCenter
            spacing: 7 * irow.s

            Item {
                width: parent.width
                height: labelText.implicitHeight

                Text {
                    id: labelText
                    anchors.left: parent.left
                    anchors.verticalCenter: parent.verticalCenter
                    text: irow.name
                    textFormat: Text.PlainText
                    color: Theme.primaryText
                    font.family: Theme.font
                    font.pixelSize: Theme.px(12, irow.s, 10.5)
                    font.weight: Font.DemiBold
                }

                StatusChip {
                    visible: Flags.keepAwake
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    s: irow.s
                    text: "Paused"
                    tone: "accent"
                }
            }

            Item {
                id: segSlot
                width: childrenRect.width
                height: childrenRect.height
            }
        }

        Rectangle {
            anchors.bottom: parent.bottom
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.leftMargin: 10 * irow.s
            anchors.rightMargin: 10 * irow.s
            height: 1
            color: Theme.hairSoft
            visible: !irow.last
        }
    }

    Column {
        id: content
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        spacing: 10 * root.s

        SettingsHeader {
            s: root.s
            title: "IDLE / LOCK"
            showBack: true
            showDivider: true
        }

        Rectangle {
            width: parent.width
            height: awakeRow.height + 6 * root.s
            radius: 11 * root.s
            color: Flags.keepAwake ? Qt.alpha(Theme.accentContainer, 0.45) : Theme.tileBg
            border.width: 1
            border.color: Flags.keepAwake ? Qt.alpha(Theme.onGlow, 0.48) : Theme.hairSoft
            Behavior on color { ColorAnimation { duration: Motion.fast } }
            Behavior on border.color { ColorAnimation { duration: Motion.fast } }

            SettingsRow {
                id: awakeRow
                anchors.verticalCenter: parent.verticalCenter
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.leftMargin: 3 * root.s
                anchors.rightMargin: 3 * root.s
                surface: root
                compact: true
                icon: "awake"
                name: "Keep awake"
                sub: Flags.keepAwake ? "All idle timers are paused" : "Pause lock, screen-off and suspend"
                last: true

                LinkToggle {
                    s: root.s
                    on: Flags.keepAwake
                    onToggled: Flags.keepAwake = !Flags.keepAwake
                }
            }
        }

        Rectangle {
            width: parent.width
            implicitHeight: timersCol.implicitHeight + 8 * root.s
            radius: 11 * root.s
            color: Theme.tileBg
            border.width: 1
            border.color: Theme.hairSoft
            opacity: Flags.keepAwake ? 0.72 : 1
            Behavior on opacity { NumberAnimation { duration: Motion.fast } }

            Column {
                id: timersCol
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.margins: 4 * root.s
                spacing: 0

                IdleRow {
                    id: lockRow
                    name: "Auto-lock"

                    SettingsSeg {
                        s: root.s
                        flushLeft: true
                        options: root.lockOptions
                        value: Flags.idleLockMin
                        onPicked: (v) => { Flags.idleLockMin = v; }
                    }
                }

                IdleRow {
                    id: screenRow
                    name: "Screen off"

                    SettingsSeg {
                        s: root.s
                        flushLeft: true
                        options: root.screenOptions
                        value: Flags.idleScreenOffMin
                        onPicked: (v) => { Flags.idleScreenOffMin = v; }
                    }
                }

                IdleRow {
                    id: suspendRow
                    name: "Suspend"
                    last: true

                    SettingsSeg {
                        s: root.s
                        flushLeft: true
                        options: root.suspendOptions
                        value: Flags.idleSuspendMin
                        onPicked: (v) => { Flags.idleSuspendMin = v; }
                    }
                }
            }
        }
    }
}
