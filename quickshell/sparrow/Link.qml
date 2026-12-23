pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import "Singletons"

/**
 * INBOX surface: the notification center. Grouped per app with critical
 * entries pinned above the fold, an inline clear-all, and a silence empty
 * state; opening marks all notifications seen after a short beat so unread
 * embers register first. Exposes `desiredW` for the pill's morph and docks Ame
 * as a seam at the focused row.
 */
PillSurface {
    id: root

    mTop: 13
    mLeft: 16
    mRight: 16
    mBottom: 13

    readonly property real desiredW: 360 * s

    /**
     * Row-soul focus registry. Each hoverable row reports itself here; the bead
     * docks as a glowing seam at the left edge of the focused row and hides
     * when nothing is focused.
     */
    property Item focusRowItem: null

    /**
     * Sticky: once a row has been focused the seam stays parked on it when the
     * pointer leaves, gliding to the next focused row instead of re-waking
     * from the pill centre on every hover. Cleared only when the surface
     * closes.
     */
    function reportRowHover(item, hovered) {
        if (hovered)
            focusRowItem = item;
    }

    readonly property bool rowFocused: focusRowItem !== null && active

    readonly property point rowPoint: {
        void root.width;
        void root.height;
        void mainCol.implicitHeight;
        void root.focusRowItem;
        if (!focusRowItem)
            return Qt.point(4 * s, root.height / 2);
        return focusRowItem.mapToItem(root, 4 * s, focusRowItem.height / 2);
    }

    ameForm: rowFocused ? "rowseam" : "off"
    amePoint: rowPoint

    implicitHeight: mainCol.implicitHeight

    onActiveChanged: {
        if (active) {
            seenTimer.restart();
        } else {
            seenTimer.stop();
            focusRowItem = null;
        }
    }

    Timer {
        id: seenTimer
        interval: 600
        repeat: false
        onTriggered: Notifs.markAllSeen()
    }

    /**
     * Ember mark: a small flame-glow dot over a soft halo, the unread marker
     * shared by the header badge and unread notification titles.
     */
    component Ember: Item {
        id: ember
        property real size: 4 * root.s

        width: size * 2.2
        height: size * 2.2

        Rectangle {
            anchors.centerIn: parent
            width: parent.width
            height: parent.height
            radius: width / 2
            color: Theme.flameGlow
            opacity: 0.22
        }

        Rectangle {
            anchors.centerIn: parent
            width: ember.size
            height: ember.size
            radius: width / 2
            color: Theme.flameGlow
        }
    }

    /**
     * Single inbox entry: icon tile or diamond, body text, ×N coalesce badge,
     * age label that cross-fades into a dismiss glyph on hover. Critical
     * entries gain a vermilion left hairline and cream emphasis.
     */
    component NotifRow: Rectangle {
        id: nrow

        required property var entry
        property bool critical: false
        readonly property var n: entry.n

        width: parent ? parent.width : 0
        height: textCol.implicitHeight + 10 * root.s
        radius: 7 * root.s
        color: nrowHover.hovered ? Theme.frameBg : "transparent"

        HoverHandler {
            id: nrowHover
            onHoveredChanged: root.reportRowHover(nrow, hovered)
        }

        MouseArea {
            anchors.fill: parent
            cursorShape: Qt.PointingHandCursor
            onClicked: {
                Notifs.activateEntry(nrow.entry);
                root.requestClose();
            }
        }

        /** "Snooze" opens into its two durations in place. */
        Row {
            id: snoozeRow
            property bool choosing: false
            z: 1
            anchors.right: parent.right
            anchors.rightMargin: 24 * root.s
            anchors.top: parent.top
            spacing: 4 * root.s
            visible: nrowHover.hovered && !nrow.n.transient
            onVisibleChanged: if (!visible) choosing = false

            ActionButton {
                s: root.s
                compact: true
                visible: !snoozeRow.choosing
                text: "Snooze"
                onClicked: snoozeRow.choosing = true
            }
            ActionButton {
                s: root.s
                compact: true
                visible: snoozeRow.choosing
                text: "15 min"
                onClicked: Notifs.snooze(nrow.n, 15)
            }
            ActionButton {
                s: root.s
                compact: true
                visible: snoozeRow.choosing
                text: "1 hour"
                onClicked: Notifs.snooze(nrow.n, 60)
            }
        }

        Rectangle {
            visible: nrow.critical
            anchors.left: parent.left
            anchors.leftMargin: 1 * root.s
            anchors.verticalCenter: parent.verticalCenter
            width: 2 * root.s
            height: parent.height - 10 * root.s
            radius: 999
            color: Theme.danger
        }

        Rectangle {
            id: nrowTile
            anchors.left: parent.left
            anchors.leftMargin: 8 * root.s
            anchors.verticalCenter: parent.verticalCenter
            width: 16 * root.s
            height: 16 * root.s
            radius: 5 * root.s
            color: Theme.tileBg
            border.width: 1
            border.color: Theme.border

            Image {
                id: nrowImg
                anchors.fill: parent
                anchors.margins: nrow.n.image ? 0 : 2 * root.s
                source: Notifs.iconFor(nrow.n)
                sourceSize.width: 40
                sourceSize.height: 40
                fillMode: Image.PreserveAspectCrop
                smooth: true
                visible: source.toString().length > 0
            }

            Rectangle {
                anchors.centerIn: parent
                visible: !nrowImg.visible
                width: 5 * root.s
                height: 5 * root.s
                radius: 1.5 * root.s
                rotation: 45
                color: nrow.critical ? Theme.vermLit : Theme.verm
            }
        }

        Column {
            id: textCol
            anchors.left: nrowTile.right
            anchors.leftMargin: 8 * root.s
            anchors.right: nrowRight.left
            anchors.rightMargin: (snoozeRow.visible ? snoozeRow.width + 4 * root.s : 0) + 8 * root.s
            anchors.verticalCenter: parent.verticalCenter
            spacing: 1 * root.s

            Text {
                width: parent.width
                text: nrow.n.summary.length > 0 ? nrow.n.summary : nrow.n.body
                color: Theme.primaryText
                font.family: Theme.font
                font.pixelSize: Theme.px(11, root.s, 10.5)
                font.weight: Font.DemiBold
                elide: Text.ElideRight
                maximumLineCount: 1
                textFormat: Text.PlainText
            }
            Text {
                width: parent.width
                visible: nrow.n.body.length > 0 && nrow.n.summary.length > 0
                text: nrow.n.body.replace(/\s+/g, " ")
                color: Theme.secondaryText
                font.family: Theme.font
                font.pixelSize: Theme.px(10.5, root.s, 10)
                elide: Text.ElideRight
                maximumLineCount: 1
                textFormat: Text.PlainText
            }
        }

        Row {
            id: nrowRight
            anchors.right: parent.right
            anchors.rightMargin: 8 * root.s
            anchors.verticalCenter: parent.verticalCenter
            spacing: 6 * root.s

            Ember {
                visible: nrow.entry.missed === true
                anchors.verticalCenter: parent.verticalCenter
                size: 5 * root.s
            }

            Text {
                visible: nrow.entry.count > 1
                anchors.verticalCenter: parent.verticalCenter
                text: "×" + nrow.entry.count
                color: nrow.critical ? Theme.danger : Theme.mutedText
                font.family: Theme.font
                font.pixelSize: Theme.px(9.5, root.s, 9)
                font.weight: Font.Bold
            }

            Item {
                anchors.verticalCenter: parent.verticalCenter
                width: Math.max(nrowAge.implicitWidth, nrowX.implicitWidth)
                height: Math.max(nrowAge.implicitHeight, nrowX.implicitHeight)

                Text {
                    id: nrowAge
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    opacity: nrowHover.hovered ? 0 : 1
                    text: Notifs.ageLabel(nrow.n)
                    color: Theme.mutedText
                    font.family: Theme.font
                    font.pixelSize: Theme.px(9.5, root.s, 9)
                    Behavior on opacity { NumberAnimation { duration: Motion.fast } }
                }

                GlyphIcon {
                    id: nrowX
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    width: 11 * root.s
                    height: 11 * root.s
                    opacity: nrowHover.hovered ? 1 : 0
                    name: "close"
                    color: nrowXArea.containsMouse ? Theme.cream : Theme.dim
                    stroke: 1.9
                    Behavior on opacity { NumberAnimation { duration: Motion.fast } }

                    MouseArea {
                        id: nrowXArea
                        anchors.fill: parent
                        anchors.margins: -6 * root.s
                        enabled: nrowHover.hovered
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: Notifs.dismissEntry(nrow.entry)
                    }
                }
            }
        }
    }

    Column {
        id: mainCol
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        spacing: 4 * root.s

        Item {
            width: parent.width
            height: 24 * root.s
            // Chip tooltips hang below the header, over the list.
            z: 2

            Row {
                anchors.left: parent.left
                anchors.verticalCenter: parent.verticalCenter
                spacing: 0
                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: "INBOX"
                    color: Theme.sectionText
                    font.family: Theme.font
                    font.pixelSize: Theme.px(10, root.s, 9.5)
                    font.weight: Font.DemiBold
                    font.capitalization: Font.AllUppercase
                    font.letterSpacing: 1.6 * root.s
                }
            }

            Row {
                x: parent.width - width
                anchors.verticalCenter: parent.verticalCenter
                spacing: 10 * root.s

                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    visible: Notifs.unread > 0
                    text: Notifs.unread + " NEW"
                    color: Theme.mutedText
                    font.family: Theme.font
                    font.pixelSize: Theme.px(9.5, root.s, 9)
                    font.weight: Font.Bold
                    font.letterSpacing: 1.2 * root.s
                }

                ActivityChip {
                    anchors.verticalCenter: parent.verticalCenter
                    visible: Notifs.missedCount > 0
                    s: root.s
                    interactive: true
                    item: ({ id: "inbox-missed", glyph: "check", label: Notifs.missedCount + " missed",
                        tone: "accent", action: "missed.clear",
                        title: Notifs.missedCount + " missed", hint: "Click to clear markers" })
                    onActivated: Activity.perform(item)
                }

                ActivityChip {
                    anchors.verticalCenter: parent.verticalCenter
                    s: root.s
                    interactive: true
                    item: ({ id: "inbox-dnd", glyph: "dnd", label: Flags.dnd ? "On" : "",
                        tone: Flags.dnd ? "accent" : "muted", action: "dnd.toggle",
                        title: Flags.dnd ? "Do Not Disturb is on" : "Do Not Disturb is off",
                        hint: Flags.dnd ? "Click to turn off" : "Click to turn on" })
                    onActivated: Activity.perform(item)
                }

                Item {
                    width: clearRow.implicitWidth
                    height: clearRow.implicitHeight
                    anchors.verticalCenter: parent.verticalCenter
                    visible: Notifs.count > 0

                    Row {
                        id: clearRow
                        spacing: 4 * root.s

                        GlyphIcon {
                            anchors.verticalCenter: parent.verticalCenter
                            width: 11 * root.s
                            height: 11 * root.s
                            name: "trash"
                            color: clearArea.containsMouse ? Theme.accentText : Theme.secondaryText
                            stroke: 1.8
                        }
                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: "CLEAR"
                            color: clearArea.containsMouse ? Theme.accentText : Theme.secondaryText
                            font.family: Theme.font
                            font.pixelSize: Theme.px(9.5, root.s, 9)
                            font.weight: Font.Bold
                            font.letterSpacing: 1.4 * root.s
                        }
                    }

                    MouseArea {
                        id: clearArea
                        anchors.fill: clearRow
                        anchors.margins: -5 * root.s
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: Notifs.clearAll()
                    }
                }
            }
        }
        ActionButton {
            id: snoozedToggle
            property bool checked: false
            s: root.s
            compact: true
            active: checked
            visible: Notifs.snoozed.length > 0
            onClicked: checked = !checked
            text: "Snoozed · " + Notifs.snoozed.length
        }

        Flickable {
            visible: snoozedToggle.visible && snoozedToggle.checked
            width: parent.width
            height: Math.min(sleepingRows.implicitHeight, 100 * root.s)
            contentHeight: sleepingRows.implicitHeight
            clip: true
            Column {
                id: sleepingRows
                width: parent.width
                Repeater {
                    model: Notifs.snoozed
                    ActionButton {
                        id: restoreSnoozed
                        required property var modelData
                        s: root.s
                        compact: true
                        width: sleepingRows.width
                        text: {
                            const label = String(modelData.snapshot.summary || modelData.snapshot.app);
                            return "Restore · " + Qt.formatTime(new Date(modelData.until), "HH:mm")
                                + " · " + (label.length > 28 ? label.slice(0, 27) + "…" : label);
                        }
                        onClicked: Notifs.wake(modelData.id)
                    }
                }
            }
        }

        Rectangle {
            width: parent.width
            height: 1
            color: Theme.hair
        }

        Item {
            visible: Notifs.count > 0
            width: parent.width
            height: notifFlick.height

            Flickable {
                id: notifFlick
                width: parent.width
                height: Math.min(notifCol.implicitHeight, 320 * root.s)
                contentHeight: notifCol.implicitHeight
                clip: true
                boundsBehavior: Flickable.StopAtBounds
                onContentHeightChanged: returnToBounds()

                Column {
                    id: notifCol
                    width: notifFlick.width
                    spacing: 6 * root.s

                    Repeater {
                        model: Notifs.groups

                        Column {
                            id: group
                            required property var modelData
                            readonly property bool expanded: Notifs.isExpanded(modelData)
                            width: notifCol.width
                            spacing: 2 * root.s

                            Rectangle {
                                id: groupHead
                                width: parent.width
                                height: 32 * root.s
                                radius: 8 * root.s
                                color: headHover.hovered ? Theme.frameBg : "transparent"

                                HoverHandler {
                                    id: headHover
                                    onHoveredChanged: root.reportRowHover(groupHead, hovered)
                                }

                                MouseArea {
                                    anchors.fill: parent
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: Notifs.toggleExpanded(group.modelData)
                                }

                                Rectangle {
                                    id: headTile
                                    anchors.left: parent.left
                                    anchors.leftMargin: 6 * root.s
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: 20 * root.s
                                    height: 20 * root.s
                                    radius: 6 * root.s
                                    color: Theme.tileBg
                                    border.width: 1
                                    border.color: Theme.border

                                    Image {
                                        id: headImg
                                        anchors.fill: parent
                                        anchors.margins: group.modelData.newest.image ? 0 : 3 * root.s
                                        source: Notifs.iconFor(group.modelData.newest)
                                        sourceSize.width: 40
                                        sourceSize.height: 40
                                        fillMode: Image.PreserveAspectCrop
                                        smooth: true
                                        visible: source.toString().length > 0
                                    }

                                    Rectangle {
                                        anchors.centerIn: parent
                                        visible: !headImg.visible
                                        width: 6 * root.s
                                        height: 6 * root.s
                                        radius: 2 * root.s
                                        rotation: 45
                                        color: Theme.verm
                                    }
                                }

                                Text {
                                    id: headName
                                    anchors.left: headTile.right
                                    anchors.leftMargin: 8 * root.s
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: Math.min(implicitWidth, 110 * root.s)
                                    text: group.modelData.app
                                    color: group.modelData.missed > 0 ? Theme.accentText : Theme.sectionText
                                    font.family: Theme.font
                                    font.pixelSize: Theme.px(9.5, root.s, 9)
                                    font.weight: Font.Bold
                                    font.capitalization: Font.AllUppercase
                                    font.letterSpacing: 1.2 * root.s
                                    elide: Text.ElideRight
                                    textFormat: Text.PlainText
                                }

                                Text {
                                    id: headCount
                                    anchors.left: headName.right
                                    anchors.leftMargin: 5 * root.s
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: "· " + group.modelData.count
                                    color: Theme.mutedText
                                    font.family: Theme.font
                                    font.pixelSize: Theme.px(9.5, root.s, 9)
                                }

                                Text {
                                    anchors.left: headCount.right
                                    anchors.leftMargin: 8 * root.s
                                    anchors.right: headX.left
                                    anchors.rightMargin: 8 * root.s
                                    anchors.verticalCenter: parent.verticalCenter
                                    visible: !group.expanded && group.modelData.entries.length > 0
                                    text: (group.modelData.preview.summary.length > 0
                                        ? group.modelData.preview.summary
                                        : group.modelData.preview.body).replace(/\s+/g, " ")
                                    color: Theme.secondaryText
                                    font.family: Theme.font
                                    font.pixelSize: Theme.px(10.5, root.s, 10)
                                    elide: Text.ElideRight
                                    maximumLineCount: 1
                                    textFormat: Text.PlainText
                                }

                                GlyphIcon {
                                    id: headChev
                                    anchors.right: parent.right
                                    anchors.rightMargin: 8 * root.s
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: 11 * root.s
                                    height: 11 * root.s
                                    name: group.expanded ? "chevron-down" : "chevron-right"
                                    color: Theme.mutedText
                                    stroke: 2
                                }

                                GlyphIcon {
                                    id: headX
                                    anchors.right: headChev.left
                                    anchors.rightMargin: 7 * root.s
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: 11 * root.s
                                    height: 11 * root.s
                                    opacity: headHover.hovered ? 1 : 0
                                    name: "close"
                                    color: headXArea.containsMouse ? Theme.cream : Theme.dim
                                    stroke: 1.9
                                    Behavior on opacity { NumberAnimation { duration: Motion.fast } }

                                    MouseArea {
                                        id: headXArea
                                        anchors.fill: parent
                                        anchors.margins: -6 * root.s
                                        enabled: headHover.hovered
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: Notifs.dismissApp(group.modelData.app)
                                    }
                                }
                            }

                            Repeater {
                                model: group.modelData.criticals

                                NotifRow {
                                    required property var modelData
                                    entry: modelData
                                    critical: true
                                }
                            }

                            Column {
                                visible: group.expanded
                                width: parent.width
                                spacing: 2 * root.s

                                Repeater {
                                    model: group.expanded ? group.modelData.entries : []

                                    NotifRow {
                                        required property var modelData
                                        entry: modelData
                                    }
                                }
                            }
                        }
                    }
                }
            }

            WheelScroller {
                anchors.fill: parent
                s: root.s
                flick: notifFlick
            }
        }

        Column {
            visible: Notifs.count === 0
            width: parent.width
            topPadding: 14 * root.s
            bottomPadding: 14 * root.s
            spacing: 4 * root.s

            GlyphIcon {
                anchors.horizontalCenter: parent.horizontalCenter
                width: 20 * root.s
                height: width
                name: Flags.dnd ? "dnd" : "inbox"
                color: Theme.mutedText
                stroke: 1.6
            }
            Text {
                anchors.horizontalCenter: parent.horizontalCenter
                text: "You're all caught up"
                color: Theme.primaryText
                font.family: Theme.font
                font.pixelSize: Theme.px(11.5, root.s, 10.5)
                font.weight: Font.DemiBold
            }
            Text {
                anchors.horizontalCenter: parent.horizontalCenter
                text: Flags.dnd ? "Do Not Disturb: only critical alerts pop up"
                    : "New notifications will appear here"
                color: Theme.mutedText
                font.family: Theme.font
                font.pixelSize: Theme.px(10, root.s, 9.5)
            }
        }
    }
}
