pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import Quickshell.Services.Notifications
import "Singletons"

/**
 * Toast content for the morphing pill body: icon tile, app eyebrow, summary
 * with critical ember dot, optional body text and action pills, dismiss glyph
 * on the right. Draws no background of its own; the pill body behind it
 * provides the washi material. Clicking the body jumps to the source app;
 * dismiss and action pills consume their clicks. Dragging the body up, left
 * or right drags the whole host pill along 1:1 into the mask wall; past half
 * the width (0.6 height going up) or on a quick flick it flings out, shorter
 * pulls spring back. Notification lifetime is managed centrally by Notifs.
 */
Item {
    id: root

    property real s: 1
    property bool live: true
    required property var notif
    required property Item host

    readonly property bool hasNotif: notif !== null && notif !== undefined
    readonly property bool critical: hasNotif && notif.urgency === NotificationUrgency.Critical
    readonly property var acts: hasNotif && notif.actions
        ? notif.actions.filter(function(a) { return a && a.text && a.text.length > 0; }) : []

    implicitHeight: Math.max(iconTile.height, col.implicitHeight)

    /**
     * Same Toast instance keeps showing the stack after a swipe, so the next
     * card enters from the side the last one left through.
     */
    property real enterX: 0
    property real enterY: 0
    onNotifChanged: {
        if (!hasNotif)
            return;
        if (enterX === 0 && enterY === 0)
            return;
        host.swipeX = enterX;
        host.swipeY = enterY;
        host.swipeFade = 0;
        enterX = 0;
        enterY = 0;
        settle.restart();
    }

    ParallelAnimation {
        id: settle
        NumberAnimation { target: root.host; property: "swipeX"; to: 0; duration: Motion.standard; easing.type: Easing.OutBack }
        NumberAnimation { target: root.host; property: "swipeY"; to: 0; duration: Motion.standard; easing.type: Easing.OutBack }
        NumberAnimation { target: root.host; property: "swipeFade"; to: 1; duration: Motion.standard; easing.type: Motion.easeStandard }
    }

    ParallelAnimation {
        id: fling
        property real toX: 0
        property real toY: 0
        NumberAnimation { target: root.host; property: "swipeX"; to: fling.toX; duration: Motion.fast; easing.type: Easing.InCubic }
        NumberAnimation { target: root.host; property: "swipeY"; to: fling.toY; duration: Motion.fast; easing.type: Easing.InCubic }
        NumberAnimation { target: root.host; property: "swipeFade"; to: 0; duration: Motion.fast; easing.type: Easing.InCubic }
        onFinished: {
            root.enterX = -fling.toX;
            root.enterY = -fling.toY;
            Notifs.dismissPopup(root.notif);
        }
    }

    /**
     * Pointer is tracked in window coords: the pill moves under the cursor
     * while dragging, so item-local deltas would collapse to zero.
     */
    MouseArea {
        id: swipe
        anchors.fill: parent
        cursorShape: Qt.PointingHandCursor
        preventStealing: true
        enabled: root.hasNotif

        property real px: 0
        property real py: 0
        property double pt: 0
        property string axis: ""

        readonly property real slack: 8 * root.s
        readonly property real farX: root.host.width / 2
        readonly property real farY: root.host.height * 0.6

        function fadeFor(moved, far) { return 1 - 0.6 * Math.min(1, moved / far); }

        onPressed: function(m) {
            settle.stop();
            const p = mapToItem(null, m.x, m.y);
            px = p.x;
            py = p.y;
            pt = Date.now();
            axis = "";
        }
        onPositionChanged: function(m) {
            const p = mapToItem(null, m.x, m.y);
            const dx = p.x - px;
            const dy = p.y - py;
            if (axis === "" && Math.max(Math.abs(dx), Math.abs(dy)) > slack)
                axis = Math.abs(dx) > Math.abs(dy) ? "x" : "y";
            if (axis === "x") {
                root.host.swipeX = dx;
                root.host.swipeFade = fadeFor(Math.abs(root.host.swipeX), farX);
            } else if (axis === "y") {
                root.host.swipeY = Math.min(0, dy);
                root.host.swipeFade = fadeFor(-root.host.swipeY, farY);
            }
        }
        onReleased: function(m) {
            if (axis === "") {
                if (!root.hasNotif) return;
                const n = root.notif;
                Notifs.dismissPopup(n);
                Notifs.activateNotif(n);
                return;
            }
            const h = root.host;
            const flick = Date.now() - pt < 250;
            const moved = axis === "x" ? Math.abs(h.swipeX) : -h.swipeY;
            const far = moved >= (axis === "x" ? farX : farY);
            if (far || (flick && moved > slack * 2)) {
                fling.toX = axis === "x" ? (h.swipeX < 0 ? -h.width : h.width) : 0;
                fling.toY = axis === "y" ? -h.height * 1.3 : 0;
                fling.restart();
            } else {
                settle.restart();
            }
        }
    }

    Rectangle {
        id: iconTile
        anchors.left: parent.left
        anchors.top: parent.top
        width: 28 * root.s
        height: 28 * root.s
        radius: 9 * root.s
        color: Theme.studio ? Theme.styleGroupBg : Theme.tileBg
        border.width: Theme.studio ? 0 : 1
        border.color: Theme.hairSoft

        Image {
            id: toastImg
            anchors.fill: parent
            anchors.margins: root.hasNotif && root.notif.image ? 0 : 6 * root.s
            source: Notifs.iconFor(root.notif)
            sourceSize.width: 56
            sourceSize.height: 56
            fillMode: Image.PreserveAspectCrop
            smooth: true
            visible: source.toString().length > 0
        }

        Rectangle {
            anchors.centerIn: parent
            visible: !toastImg.visible
            width: 7 * root.s
            height: 7 * root.s
            radius: 2 * root.s
            rotation: 45
            color: root.critical ? Theme.vermLit : Theme.verm
        }
    }

    Text {
        id: dismiss
        anchors.right: parent.right
        anchors.top: parent.top
        text: "✕"
        color: dismissArea.containsMouse ? Theme.cream : Theme.mutedText
        font.family: Theme.font
        font.pixelSize: Theme.px(11, root.s, 10)

        Behavior on color {
            ColorAnimation { duration: Motion.fast }
        }

        MouseArea {
            id: dismissArea
            anchors.fill: parent
            anchors.margins: -6 * root.s
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            enabled: root.hasNotif
            onClicked: Notifs.dismissPopup(root.notif)
        }
    }

    Column {
        id: col
        anchors.left: iconTile.right
        anchors.leftMargin: 10 * root.s
        anchors.right: dismiss.left
        anchors.rightMargin: 8 * root.s
        anchors.top: parent.top
        spacing: 3 * root.s

        Text {
            width: parent.width
            text: root.hasNotif && root.notif.appName && root.notif.appName.length ? root.notif.appName : "System"
            color: Theme.mutedText
            font.family: Theme.font
            font.pixelSize: Theme.px(9.5, root.s, 9)
            font.weight: Font.DemiBold
            font.capitalization: Font.AllUppercase
            font.letterSpacing: 1.4 * root.s
            elide: Text.ElideRight
            textFormat: Text.PlainText
        }

        Row {
            width: parent.width
            spacing: 5 * root.s

            Item {
                visible: root.critical
                anchors.verticalCenter: parent.verticalCenter
                width: 8 * root.s
                height: 8 * root.s

                Rectangle {
                    anchors.centerIn: parent
                    width: 8 * root.s
                    height: 8 * root.s
                    radius: 999
                    color: Theme.flameGlow
                    opacity: 0.3
                }
                Rectangle {
                    anchors.centerIn: parent
                    width: 4 * root.s
                    height: 4 * root.s
                    radius: 999
                    color: Theme.flameGlow
                }
            }

            Text {
                width: parent.width - (root.critical ? 13 * root.s : 0)
                text: root.hasNotif ? root.notif.summary : ""
                color: Theme.cream
                font.family: Theme.font
                font.pixelSize: Theme.px(12, root.s, 11)
                font.weight: Font.DemiBold
                maximumLineCount: 1
                elide: Text.ElideRight
                textFormat: Text.PlainText
            }
        }

        Text {
            width: parent.width
            visible: root.hasNotif && root.notif.body.length > 0
            text: root.hasNotif ? root.notif.body : ""
            color: Theme.secondaryText
            font.family: Theme.font
            font.pixelSize: Theme.px(10.5, root.s, 10)
            wrapMode: Text.Wrap
            maximumLineCount: 2
            elide: Text.ElideRight
            textFormat: Text.PlainText
        }

        Row {
            visible: root.acts.length > 0
            spacing: 6 * root.s
            topPadding: 4 * root.s

            Repeater {
                model: root.acts

                Rectangle {
                    id: actPill
                    required property var modelData
                    required property int index

                    height: 20 * root.s
                    width: actText.implicitWidth + 18 * root.s
                    radius: 999
                    color: actPill.index === 0 ? Theme.styleActiveBg : (Theme.studio ? Theme.styleGroupBg : Theme.tileBg)
                    border.width: Theme.studio ? 0 : 1
                    border.color: actPill.index === 0 ? Theme.styleActiveBorder : Theme.border

                    Text {
                        id: actText
                        anchors.centerIn: parent
                        text: actPill.modelData.text
                        color: actPill.index === 0 ? Theme.styleActiveInk : Theme.secondaryText
                        font.family: Theme.font
                        font.pixelSize: Theme.px(10, root.s, 9.5)
                        font.weight: Font.DemiBold
                        textFormat: Text.PlainText
                    }

                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        enabled: root.hasNotif
                        onClicked: {
                            const n = root.notif;
                            const action = actPill.modelData;
                            const raise = action.identifier === "default";
                            Notifs.dismissPopup(n);
                            action.invoke();
                            if (raise)
                                Notifs.raiseWindow(n);
                        }
                    }
                }
            }
        }
    }
}
