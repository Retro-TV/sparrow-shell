pragma ComponentBehavior: Bound

import QtQuick
import "Singletons"

/**
 * Compact transient Pill card for newly connected or mounted external removable storage
 * (or safe-eject busy feedback). Zero resting UI when no removable drive is
 * active. Uses `RemovableMedia` exclusively; never forces eject or unmount.
 */
Item {
    id: root

    property real s: 1
    property var drive: RemovableMedia.activeDrive
    property string iconName: "layers"

    signal dismissed()

    readonly property bool hasDrive: !!root.drive && !!root.drive.id
    readonly property string driveId: hasDrive ? String(root.drive.id) : ""
    readonly property string labelText: hasDrive ? String(root.drive.label || "Removable Drive") : "Removable Drive"
    readonly property string metaText: RemovableMedia.lastError.length > 0
        ? RemovableMedia.lastError
        : RemovableMedia.spaceSummary(root.drive)
    readonly property bool showError: RemovableMedia.lastError.length > 0
    readonly property bool busy: RemovableMedia.actionRunning
    readonly property string removalAction: !hasDrive ? ""
        : (root.drive.canEject ? "eject" : (root.drive.canUnmount ? "unmount" : ""))
    readonly property bool canEject: removalAction !== ""
    function requestRemoval(action, driveId) {
        // Use the exact operation selected on press, not a later capability change.
        if (action === "unmount")
            RemovableMedia.unmountDrive(driveId);
        else if (action === "eject")
            RemovableMedia.ejectDrive(driveId);
    }
    readonly property bool isMounted: hasDrive && !!root.drive.mounted
    readonly property bool canMount: hasDrive && !root.isMounted && !!root.drive.canMount

    implicitWidth: Math.round(320 * s)
    implicitHeight: Math.round(64 * s)

    Rectangle {
        anchors.fill: parent
        radius: Motion.rTile * root.s
        // The Pill is the frame already.
        color: "transparent"

        Row {
            anchors.fill: parent
            anchors.leftMargin: 6 * root.s
            anchors.rightMargin: 4 * root.s
            spacing: 8 * root.s

            Rectangle {
                id: storageIcon
                anchors.verticalCenter: parent.verticalCenter
                width: Math.round(34 * root.s)
                height: width
                radius: Theme.styleControlRadius * root.s
                color: root.showError ? Qt.alpha(Theme.danger, 0.16) : (Theme.studio ? Theme.styleGroupBg : Theme.tileBg)
                border.width: Theme.studio ? 0 : 1
                border.color: root.showError ? Qt.alpha(Theme.danger, 0.5) : Theme.hairSoft

                GlyphIcon {
                    anchors.centerIn: parent
                    width: Math.round(16 * root.s)
                    height: width
                    name: root.iconName
                    color: root.showError ? Theme.danger : Theme.accentText
                    stroke: 1.8
                }
            }

            Column {
                anchors.verticalCenter: parent.verticalCenter
                width: Math.max(0, parent.width - storageIcon.width - actionRow.implicitWidth - 2 * parent.spacing)
                spacing: 2 * root.s

                Text {
                    width: parent.width
                    text: root.labelText
                    textFormat: Text.PlainText
                    elide: Text.ElideRight
                    maximumLineCount: 1
                    color: Theme.primaryText
                    font.family: Theme.font
                    font.pixelSize: Theme.px(12, root.s, 10.5)
                    font.weight: Font.DemiBold
                }

                Text {
                    width: parent.width
                    text: root.metaText
                    textFormat: Text.PlainText
                    elide: Text.ElideRight
                    wrapMode: Text.WordWrap
                    maximumLineCount: root.showError ? 2 : 1
                    color: root.showError ? Theme.danger : Theme.mutedText
                    font.family: Theme.font
                    font.pixelSize: Theme.px(9.5, root.s, 9)
                    font.weight: Font.Medium
                    font.features: { "tnum": 1 }
                }
            }

            Row {
                id: actionRow
                anchors.verticalCenter: parent.verticalCenter
                spacing: 5 * root.s

                Rectangle {
                    id: openBtn
                    visible: root.isMounted || root.canMount
                    width: Math.max(Math.round(44 * root.s), openLbl.implicitWidth + 14 * root.s)
                    height: Math.round(24 * root.s)
                    radius: Motion.rSmall * root.s
                    color: openMA.pressed ? Qt.alpha(Theme.accentFill, 0.85)
                        : (openMA.containsMouse ? Theme.frameBg : Theme.tileBg)
                    border.width: activeFocus ? 1.5 : 1
                    border.color: activeFocus ? Theme.focusRing
                        : (openMA.containsMouse ? Theme.frameBorder : Theme.border)
                    activeFocusOnTab: true
                    enabled: !root.busy && (root.isMounted || root.canMount)
                    opacity: enabled ? 1 : 0.40

                    Text {
                        id: openLbl
                        anchors.centerIn: parent
                        text: root.isMounted ? "Open" : "Mount"
                        color: Theme.primaryText
                        font.family: Theme.font
                        font.pixelSize: Theme.px(10, root.s, 9.5)
                        font.weight: Font.DemiBold
                    }

                    MouseArea {
                        id: openMA
                        anchors.fill: parent
                        enabled: parent.enabled
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.isMounted ? RemovableMedia.openDrive(root.driveId) : RemovableMedia.mountDrive(root.driveId)
                    }

                    Keys.onPressed: (e) => {
                        if (e.key === Qt.Key_Return || e.key === Qt.Key_Enter || e.key === Qt.Key_Space) {
                            if (openBtn.enabled) {
                                if (root.isMounted)
                                    RemovableMedia.openDrive(root.driveId);
                                else
                                    RemovableMedia.mountDrive(root.driveId);
                            }
                            e.accepted = true;
                        }
                    }
                }

                Rectangle {
                    id: ejectBtn
                    objectName: "removableAction"
                    visible: root.canEject
                    width: Math.max(Math.round(44 * root.s), ejectLbl.implicitWidth + 14 * root.s)
                    height: Math.round(24 * root.s)
                    radius: Motion.rSmall * root.s
                    color: ejectMA.pressed ? Qt.alpha(Theme.accentFill, 0.85)
                        : (ejectMA.containsMouse ? Theme.accentContainer : Theme.accentFill)
                    border.width: activeFocus ? 1.5 : 0
                    border.color: Theme.focusRing
                    activeFocusOnTab: true
                    enabled: !root.busy && root.canEject
                    opacity: enabled ? 1 : 0.40

                    Text {
                        id: ejectLbl
                        anchors.centerIn: parent
                        text: root.busy ? "…" : (root.removalAction === "eject" ? "Eject" : "Unmount")
                        color: ejectMA.containsMouse ? Theme.accentContainerInk : Theme.accentFillInk
                        font.family: Theme.font
                        font.pixelSize: Theme.px(10, root.s, 9.5)
                        font.weight: Font.DemiBold
                    }

                    MouseArea {
                        id: ejectMA
                        anchors.fill: parent
                        enabled: parent.enabled
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        property string pressedAction: ""
                        property string pressedDriveId: ""
                        onPressed: {
                            pressedAction = root.removalAction;
                            pressedDriveId = root.driveId;
                        }
                        onClicked: root.requestRemoval(pressedAction, pressedDriveId)
                    }

                    Keys.onPressed: (e) => {
                        if (e.key === Qt.Key_Return || e.key === Qt.Key_Enter || e.key === Qt.Key_Space) {
                            if (ejectBtn.enabled)
                                root.requestRemoval(root.removalAction, root.driveId);
                            e.accepted = true;
                        }
                    }
                }

                Rectangle {
                    id: nextBtn
                    visible: RemovableMedia.detectedCount > 1
                    width: Math.round(22 * root.s)
                    height: width
                    radius: width / 2
                    color: nextMA.containsMouse ? Theme.frameBg : "transparent"
                    border.width: activeFocus ? 1.5 : 0
                    border.color: Theme.focusRing
                    enabled: !root.busy
                    activeFocusOnTab: true
                    GlyphIcon {
                        anchors.centerIn: parent
                        width: Math.round(12 * root.s)
                        height: width
                        name: "chevron-right"
                        color: Theme.primaryText
                        stroke: 1.9
                    }
                    MouseArea {
                        id: nextMA
                        anchors.fill: parent
                        enabled: nextBtn.enabled
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: RemovableMedia.showNext()
                    }
                    Keys.onPressed: (e) => {
                        if (nextBtn.enabled && (e.key === Qt.Key_Return || e.key === Qt.Key_Enter || e.key === Qt.Key_Space)) {
                            RemovableMedia.showNext();
                            e.accepted = true;
                        }
                    }
                }
                Rectangle {
                    id: closeBtn
                    width: Math.round(22 * root.s)
                    height: Math.round(22 * root.s)
                    radius: width / 2
                    color: closeMA.containsMouse ? Theme.frameBg : "transparent"
                    border.width: activeFocus ? 1.5 : 0
                    border.color: Theme.focusRing
                    activeFocusOnTab: true

                    GlyphIcon {
                        anchors.centerIn: parent
                        width: Math.round(11 * root.s)
                        height: width
                        name: "close"
                        color: closeMA.containsMouse ? Theme.primaryText : Theme.mutedText
                        stroke: 1.9
                    }

                    MouseArea {
                        id: closeMA
                        anchors.fill: parent
                        anchors.margins: -3 * root.s
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            RemovableMedia.dismissToast();
                            root.dismissed();
                        }
                    }

                    Keys.onPressed: (e) => {
                        if (e.key === Qt.Key_Return || e.key === Qt.Key_Enter || e.key === Qt.Key_Space) {
                            RemovableMedia.dismissToast();
                            root.dismissed();
                            e.accepted = true;
                        }
                    }
                }
            }
        }
    }
}
