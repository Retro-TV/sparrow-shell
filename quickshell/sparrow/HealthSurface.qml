pragma ComponentBehavior: Bound

import QtQuick
import "Singletons"

/**
 * Compact read-only diagnostics and session health surface.
 * Reads `Health.rows` (derived from existing singletons only), provides
 * contextual retry actions on eligible rows, and copies a strict allowlisted
 * plain-text report with zero paths, serials, SSIDs, or secrets.
 */
PillSurface {
    id: root

    mTop: 14
    mLeft: 16
    mRight: 16
    mBottom: 14

    property bool copiedFeedback: false
    implicitWidth: Math.round(392 * root.s)
    implicitHeight: content.implicitHeight

    Timer {
        id: copiedTimer
        interval: 1800
        onTriggered: root.copiedFeedback = false
    }

    Column {
        id: content
        width: parent.width
        spacing: 10 * root.s

        Item {
            width: parent.width
            height: Math.round(24 * root.s)

            Text {
                anchors.left: parent.left
                anchors.verticalCenter: parent.verticalCenter
                text: Theme.studio ? "Diagnostics" : "DIAGNOSTICS"
                color: Theme.styleHeadingColor
                font.family: Theme.font
                font.pixelSize: Theme.px(Theme.styleHeadingSize, root.s, Theme.studio ? 11.5 : 9.5)
                font.weight: Font.DemiBold
                font.capitalization: Theme.styleHeadingCaps
                font.letterSpacing: Theme.styleHeadingTracking * root.s
            }

            Row {
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                spacing: 6 * root.s

                Rectangle {
                    anchors.verticalCenter: parent.verticalCenter
                    width: Math.round(6 * root.s)
                    height: width
                    radius: width / 2
                    color: Health.hasIssues ? Theme.danger : Theme.accentFill
                }

                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: Health.summaryText
                    textFormat: Text.PlainText
                    color: Health.hasIssues ? Theme.danger : Theme.secondaryText
                    font.family: Theme.font
                    font.pixelSize: Theme.px(10, root.s, 9.5)
                    font.weight: Font.Medium
                }

                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    visible: Health.buildId !== "unknown"
                    text: "· " + Health.buildId
                    textFormat: Text.PlainText
                    elide: Text.ElideRight
                    maximumLineCount: 1
                    color: Theme.mutedText
                    font.family: Theme.font
                    font.pixelSize: Theme.px(9.5, root.s, 9)
                    font.weight: Font.Medium
                    font.features: { "tnum": 1 }
                }
            }
        }

        Rectangle {
            visible: !Theme.studio
            width: parent.width
            height: 1
            color: Theme.hair
        }

        Rectangle {
            width: parent.width
            implicitHeight: rowsCol.implicitHeight + (Theme.studio ? 8 * root.s : 0)
            radius: Theme.styleGroupRadius * root.s
            color: Theme.styleGroupBg
            border.width: 0

            Column {
                id: rowsCol
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.leftMargin: Theme.studio ? 6 * root.s : 0
                anchors.rightMargin: Theme.studio ? 6 * root.s : 0
                anchors.topMargin: Theme.studio ? 4 * root.s : 0
                spacing: 0

                Repeater {
                    model: Health.rows

                    Item {
                        id: rowItem
                        required property int index
                        required property var modelData
                        readonly property string status: String(modelData.status || "muted")
                        readonly property bool isDegraded: status === "degraded"
                        readonly property bool isOk: status === "ok"
                        readonly property bool hasRetry: String(modelData.retryLabel || "").length > 0
                        readonly property bool isLast: index === Health.rows.length - 1

                        width: parent.width
                        height: Math.round((Theme.studio ? 30 : 28) * root.s)

                        Row {
                            anchors.fill: parent
                            anchors.leftMargin: 6 * root.s
                            anchors.rightMargin: 6 * root.s
                            spacing: 8 * root.s

                            Rectangle {
                                anchors.verticalCenter: parent.verticalCenter
                                width: Math.round(6 * root.s)
                                height: width
                                radius: width / 2
                                color: rowItem.isDegraded ? Theme.danger
                                    : (rowItem.isOk ? Theme.accentFill : Theme.mutedText)
                            }

                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                width: Math.round(122 * root.s)
                                text: String(rowItem.modelData.label || "")
                                textFormat: Text.PlainText
                                elide: Text.ElideRight
                                maximumLineCount: 1
                                color: Theme.primaryText
                                font.family: Theme.font
                                font.pixelSize: Theme.px(11.5, root.s, 10.5)
                                font.weight: Font.Medium
                            }

                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                width: Math.max(0, parent.width - (rowItem.hasRetry ? 198 : 140) * root.s)
                                text: String(rowItem.modelData.detail || "")
                                textFormat: Text.PlainText
                                elide: Text.ElideRight
                                maximumLineCount: 1
                                horizontalAlignment: Text.AlignRight
                                color: rowItem.isDegraded ? Theme.danger : Theme.secondaryText
                                font.family: Theme.font
                                font.pixelSize: Theme.px(10.5, root.s, 9.5)
                                font.weight: Font.Normal
                                font.features: { "tnum": 1 }
                            }

                            Rectangle {
                                visible: rowItem.hasRetry
                                anchors.verticalCenter: parent.verticalCenter
                                width: Math.max(Math.round(46 * root.s), retryLbl.implicitWidth + 12 * root.s)
                                height: Math.round(21 * root.s)
                                radius: Theme.styleControlRadius * root.s
                                color: retryMA.containsMouse ? Theme.styleHoverBg
                                    : (Theme.studio ? Theme.styleWellBg : "transparent")
                                border.width: activeFocus ? 1.5 : (Theme.studio ? 0 : 1)
                                border.color: activeFocus ? Theme.focusRing
                                    : (retryMA.containsMouse ? Theme.frameBorder : Theme.hair)
                                activeFocusOnTab: rowItem.hasRetry

                                Text {
                                    id: retryLbl
                                    anchors.centerIn: parent
                                    text: String(rowItem.modelData.retryLabel || "")
                                    color: Theme.primaryText
                                    font.family: Theme.font
                                    font.pixelSize: Theme.px(9.5, root.s, 9)
                                    font.weight: Font.Medium
                                }

                                MouseArea {
                                    id: retryMA
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: Health.retry(String(rowItem.modelData.id || ""))
                                }

                                Keys.onPressed: (e) => {
                                    if (e.key === Qt.Key_Return || e.key === Qt.Key_Enter || e.key === Qt.Key_Space) {
                                        Health.retry(String(rowItem.modelData.id || ""));
                                        e.accepted = true;
                                    }
                                }
                            }
                        }

                        Rectangle {
                            visible: !rowItem.isLast
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.leftMargin: 6 * root.s
                            anchors.rightMargin: 6 * root.s
                            anchors.bottom: parent.bottom
                            height: 1
                            color: Theme.styleRowDivider
                        }
                    }
                }
            }
        }

        Item {
            width: parent.width
            height: Math.round(28 * root.s)

            Text {
                anchors.left: parent.left
                anchors.verticalCenter: parent.verticalCenter
                width: Math.max(0, parent.width - 122 * root.s)
                text: "Allowlisted status · no private paths"
                elide: Text.ElideRight
                maximumLineCount: 1
                color: Theme.mutedText
                font.family: Theme.font
                font.pixelSize: Theme.px(9.5, root.s, 9)
                font.weight: Font.Normal
            }

            Rectangle {
                id: copyBtn
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                width: Math.max(Math.round(98 * root.s), copyLbl.implicitWidth + 18 * root.s)
                height: Math.round(25 * root.s)
                radius: Theme.styleControlRadius * root.s
                color: copyMA.pressed ? Qt.alpha(Theme.accentFill, 0.85)
                    : (copyMA.containsMouse ? Theme.accentContainer : Theme.accentFill)
                border.width: activeFocus ? 1.5 : 0
                border.color: Theme.focusRing
                activeFocusOnTab: true

                Text {
                    id: copyLbl
                    anchors.centerIn: parent
                    text: root.copiedFeedback ? "Copied" : "Copy report"
                    color: copyMA.containsMouse ? Theme.accentContainerInk : Theme.accentFillInk
                    font.family: Theme.font
                    font.pixelSize: Theme.px(10, root.s, 9.5)
                    font.weight: Font.DemiBold
                }

                MouseArea {
                    id: copyMA
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        Health.copyDiagnostics();
                        root.copiedFeedback = true;
                        copiedTimer.restart();
                    }
                }

                Keys.onPressed: (e) => {
                    if (e.key === Qt.Key_Return || e.key === Qt.Key_Enter || e.key === Qt.Key_Space) {
                        Health.copyDiagnostics();
                        root.copiedFeedback = true;
                        copiedTimer.restart();
                        e.accepted = true;
                    }
                }
            }
        }
    }
}
