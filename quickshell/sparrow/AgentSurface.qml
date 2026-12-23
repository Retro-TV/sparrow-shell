pragma ComponentBehavior: Bound

import QtQuick
import "Singletons"

/**
 * Optional, counts-only Paseo agent status surface.
 * Displays ONLY integer counts (`running`, `waiting`, `idle`) from the local
 * `PaseoStatus` singleton. Never displays names, workspace paths, or prompts,
 * and never performs send/stop/create actions. Clicking Focus uses existing
 * native Niri window focusing.
 */
PillSurface {
    id: root

    mTop: 15
    mLeft: 19
    mRight: 19
    mBottom: 14

    property string iconName: "bolt"

    implicitWidth: Math.round(320 * root.s)
    implicitHeight: content.implicitHeight

    readonly property string stateLabel: !PaseoStatus.enabled ? "Disabled"
        : (!PaseoStatus.polled ? "Checking…"
            : (!PaseoStatus.available ? "CLI absent" : (!PaseoStatus.ok ? "Unavailable" : "Local CLI")))

    Column {
        id: content
        width: parent.width
        spacing: 10 * root.s

        Item {
            width: parent.width
            height: Theme.settingsHeaderHeight * root.s

            Text {
                anchors.left: parent.left
                anchors.verticalCenter: parent.verticalCenter
                text: "AGENTS"
                color: Theme.isLight ? Theme.secondaryText : Theme.subtle
                font.family: Theme.font
                font.pixelSize: Theme.headingSize * root.s
                font.weight: Theme.headingWeight
                font.letterSpacing: Theme.headingTracking * root.s
            }

            Text {
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                text: root.stateLabel
                textFormat: Text.PlainText
                color: PaseoStatus.enabled && PaseoStatus.polled && !PaseoStatus.ok
                    ? Theme.danger : Theme.mutedText
                font.family: Theme.font
                font.pixelSize: Theme.px(9.5, root.s, 9)
                font.weight: Font.Bold
            }
        }

        Row {
            width: parent.width
            spacing: 6 * root.s

            Repeater {
                model: [
                    { label: "Running", count: PaseoStatus.running, tone: "accent" },
                    { label: "Waiting", count: PaseoStatus.waiting, tone: "accent" },
                    { label: "Idle", count: PaseoStatus.idle, tone: "muted" }
                ]

                Rectangle {
                    id: statCard
                    required property var modelData
                    readonly property bool activeCount: Number(modelData.count) > 0
                    readonly property color dotColor: modelData.tone === "danger"
                        ? Theme.danger
                        : (modelData.tone === "accent" ? Theme.accentFill : Theme.mutedText)

                    width: (parent.width - 12 * root.s) / 3
                    height: Math.round(58 * root.s)
                    radius: Motion.rTile * root.s
                    color: "transparent"
                    border.width: 1
                    border.color: activeCount && modelData.tone === "danger"
                        ? Qt.alpha(Theme.danger, 0.5)
                        : Theme.border

                    Column {
                        anchors.centerIn: parent
                        spacing: 4 * root.s

                        Row {
                            anchors.horizontalCenter: parent.horizontalCenter
                            spacing: 5 * root.s

                            Rectangle {
                                anchors.verticalCenter: parent.verticalCenter
                                width: Math.round(6 * root.s)
                                height: width
                                radius: width / 2
                                color: statCard.activeCount ? statCard.dotColor : Theme.mutedText
                                opacity: statCard.activeCount ? 1 : 0.45
                            }

                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: PaseoStatus.enabled && PaseoStatus.ok
                                    ? String(statCard.modelData.count)
                                    : "—"
                                textFormat: Text.PlainText
                                color: Theme.primaryText
                                font.family: Theme.font
                                font.pixelSize: Theme.px(20, root.s, 16)
                                font.weight: Font.ExtraBold
                                font.features: { "tnum": 1 }
                            }
                        }

                        Text {
                            anchors.horizontalCenter: parent.horizontalCenter
                            text: String(statCard.modelData.label)
                            color: Theme.mutedText
                            font.family: Theme.font
                            font.pixelSize: Theme.px(9.5, root.s, 9)
                            font.weight: Font.Medium
                        }
                    }
                }
            }
        }

        Item {
            width: parent.width
            height: Math.round(26 * root.s)

            Text {
                anchors.left: parent.left
                anchors.verticalCenter: parent.verticalCenter
                width: Math.max(0, parent.width - 116 * root.s)
                text: "Counts only · max 1/min"
                elide: Text.ElideRight
                maximumLineCount: 1
                color: Theme.mutedText
                font.family: Theme.font
                font.pixelSize: Theme.px(9.5, root.s, 9)
                font.weight: Font.Medium
            }

            Rectangle {
                id: focusBtn
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                width: Math.max(Math.round(92 * root.s), focusLbl.implicitWidth + 16 * root.s)
                height: Math.round(24 * root.s)
                radius: Motion.rSmall * root.s
                color: focusMA.pressed ? Qt.alpha(Theme.accentFill, 0.85)
                    : (focusMA.containsMouse ? Theme.frameBg : Theme.tileBg)
                border.width: activeFocus ? 1.5 : 1
                border.color: activeFocus ? Theme.focusRing
                    : (focusMA.containsMouse ? Theme.frameBorder : Theme.border)
                activeFocusOnTab: true
                enabled: PaseoStatus.available
                opacity: enabled ? 1 : 0.40

                Text {
                    id: focusLbl
                    anchors.centerIn: parent
                    text: "Focus Paseo"
                    color: Theme.primaryText
                    font.family: Theme.font
                    font.pixelSize: Theme.px(10, root.s, 9.5)
                    font.weight: Font.DemiBold
                }

                MouseArea {
                    id: focusMA
                    anchors.fill: parent
                    enabled: parent.enabled
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: PaseoStatus.focusApp()
                }

                Keys.onPressed: (e) => {
                    if (e.key === Qt.Key_Return || e.key === Qt.Key_Enter || e.key === Qt.Key_Space) {
                        if (parent.enabled)
                            PaseoStatus.focusApp();
                        e.accepted = true;
                    }
                }
            }
        }
    }
}
