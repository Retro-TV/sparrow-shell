pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "Singletons"

PillSurface {
    id: root

    // Set by the host Pill to its own screen connector.
    property string outputName: ""
    property bool actionPending: false
    property string feedback: ""

    mTop: 13
    mLeft: 14
    mRight: 14
    mBottom: 13
    implicitWidth: 340 * s
    implicitHeight: body.implicitHeight + (mTop + mBottom) * s

    onActiveChanged: if (active && !actionPending) feedback = ""

    function request(operation) {
        if (actionPending)
            return;
        actionPending = true;
        feedback = "Sending request…";
        operation(function(ok, message) {
            root.actionPending = false;
            root.feedback = ok ? "Request accepted by Niri." : message;
        });
    }

    ColumnLayout {
        id: body
        width: parent.width
        spacing: 8 * root.s

        RowLayout {
            Layout.fillWidth: true
            spacing: 8 * root.s

            LabelText {
                Layout.fillWidth: true
                text: Theme.studio ? "Screen share" : "SCREEN SHARE"
                font.pixelSize: Theme.px(Theme.styleHeadingSize, root.s, Theme.studio ? 11.5 : 9.5)
                font.weight: Font.DemiBold
                font.capitalization: Theme.styleHeadingCaps
                font.letterSpacing: Theme.styleHeadingTracking * root.s
                color: Theme.styleHeadingColor
            }

            StatusChip {
                visible: Casts.available
                s: root.s
                text: Casts.activeCount > 0 ? (Casts.activeCount + " active") : (Theme.studio ? "Idle" : "0 active")
                tone: Casts.sharing ? "accent" : "muted"
            }
        }

        Rectangle {
            visible: !Theme.studio
            Layout.fillWidth: true
            Layout.preferredHeight: 1
            color: Theme.hairSoft
        }

        LabelText {
            Layout.fillWidth: true
            visible: Casts.streams.length === 0
            text: Casts.available ? "No casts reported by Niri" : "Niri cast status unavailable"
        }

        Flickable {
            Layout.fillWidth: true
            Layout.preferredHeight: Math.min(cards.implicitHeight, 248 * root.s)
            visible: Casts.streams.length > 0
            contentHeight: cards.implicitHeight
            clip: true
            boundsBehavior: Flickable.StopAtBounds

            ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

            ColumnLayout {
                id: cards
                width: parent.width
                spacing: 6 * root.s

                Repeater {
                    model: Casts.streams
                    delegate: Rectangle {
                        id: card
                        required property var modelData
                        readonly property bool canStop: Niri.canStopCast(modelData.session_id)
                            && Casts.streams.find(cast => cast.kind === "PipeWire"
                                && cast.session_id === modelData.session_id)?.stream_id === modelData.stream_id
                        readonly property bool canRetarget: Niri.canRetargetCast(modelData.stream_id)
                        Layout.fillWidth: true
                        implicitHeight: details.implicitHeight + 16 * root.s
                        radius: (Theme.studio ? 11 : 8) * root.s
                        color: Theme.styleGroupBg
                        border.width: Theme.studio ? 0 : 1
                        border.color: Theme.hairSoft

                        ColumnLayout {
                            id: details
                            anchors.fill: parent
                            anchors.margins: 8 * root.s
                            spacing: 4 * root.s

                            LabelText {
                                Layout.fillWidth: true
                                text: Casts.targetLabel(card.modelData)
                                color: Theme.cream
                                font.weight: Font.DemiBold
                            }

                            LabelText {
                                Layout.fillWidth: true
                                text: Casts.streamCaption(card.modelData)
                            }

                            Flow {
                                Layout.fillWidth: true
                                visible: card.canStop || card.canRetarget
                                spacing: 4 * root.s

                                CastButton {
                                    visible: card.canRetarget
                                    enabled: !root.actionPending && Niri.focusedWindowId > 0
                                    text: "Focused window"
                                    onClicked: {
                                        var windowId = Niri.focusedWindowId;
                                        root.request(done => Niri.setCastWindow(windowId, done, card.modelData.stream_id));
                                    }
                                }

                                CastButton {
                                    visible: card.canRetarget
                                    enabled: !root.actionPending && Niri.outputByName(root.outputName)?.enabled === true
                                    text: "This display"
                                    onClicked: root.request(done => Niri.setCastMonitor(root.outputName, done, card.modelData.stream_id))
                                }

                                CastButton {
                                    visible: card.canStop
                                    enabled: !root.actionPending
                                    danger: true
                                    text: "Stop session"
                                    onClicked: root.request(done => Niri.stopCast(card.modelData.session_id, done))
                                }
                            }
                        }
                    }
                }
            }
        }

        LabelText {
            Layout.fillWidth: true
            visible: Niri.dynamicCasts.length > 1
            text: "Retargeting requires a single dynamic stream."
        }

        LabelText {
            Layout.fillWidth: true
            visible: root.feedback.length > 0
            text: root.feedback
        }

        CastButton {
            Layout.fillWidth: true
            visible: Casts.streams.length > 0
            text: "Silence toasts while sharing"
            checkable: true
            checked: Casts.quietWhileSharing
            onClicked: Casts.quietWhileSharing = checked
        }
    }

    component LabelText: Text {
        color: Theme.secondaryText
        font.family: Theme.font
        font.pixelSize: 10.5 * root.s
        elide: Text.ElideRight
    }

    component CastButton: Button {
        id: button
        property bool danger: false
        hoverEnabled: true
        activeFocusOnTab: true
        padding: 6 * root.s
        implicitHeight: 26 * root.s
        opacity: enabled ? 1 : 0.45
        Keys.onReturnPressed: event => { if (!event.isAutoRepeat) button.click(); }
        Keys.onEnterPressed: event => { if (!event.isAutoRepeat) button.click(); }

        contentItem: LabelText {
            text: button.text
            color: button.danger ? Theme.danger : Theme.cream
            horizontalAlignment: Text.AlignHCenter
            verticalAlignment: Text.AlignVCenter
            font.weight: Font.DemiBold
        }

        background: Rectangle {
            radius: 7 * root.s
            color: button.down || button.checked ? Qt.alpha(Theme.onGlow, 0.22)
                : button.hovered ? Theme.frameBg : "transparent"
            border.width: 1
            border.color: button.activeFocus || button.checked ? Theme.onGlow : Theme.hairSoft
        }
    }
}
