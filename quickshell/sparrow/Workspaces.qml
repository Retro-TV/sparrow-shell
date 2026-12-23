pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import "Singletons"

/**
 * Workspace dots for one Niri output.
 *
 * Keeps Ricelin's original workspace visuals and animations while sourcing
 * workspace state from Sparrow's Niri singleton.
 *
 * Niri workspace IDs are stable identities. Workspace idx values are only
 * their current positions on an output and may change as dynamic workspaces
 * are created and removed.
 */
Item {
    id: workspaces

    property string screenName: ""
    property real s: 1
    property real stickW: 17 * s
    property real dotW: 5 * s
    property real gap: 4 * s

    /*
     * Force reevaluation when Niri replaces its workspace array.
     *
     * We keep the complete workspace objects here rather than just idx values,
     * because actions should use the workspace's current idx while identity
     * remains tied to its stable id.
     */
    readonly property var range: {
        void Niri.workspaces;
        // Parking workspaces show as the pinned capsule, not as dots.
        return Niri.workspacesForOutput(screenName).filter(function(ws) {
            return !Parking.isParking(ws);
        });
    }

    readonly property var parkedSpace: {
        void Niri.workspaces;
        return Parking.spaceForOutput(screenName);
    }
    readonly property int parkedCount: {
        void Niri.windows;
        return parkedSpace ? Niri.windowsForWorkspace(parkedSpace.id).length : 0;
    }

    readonly property int activeWorkspaceId: {
        void Niri.workspaces;

        var ws = Niri.activeWorkspaceForOutput(screenName);
        return ws ? ws.id : -1;
    }

    property int hoverIndex: -1

    readonly property int activeIndex: {
        for (var i = 0; i < range.length; i++) {
            if (range[i].id === activeWorkspaceId)
                return i;
        }

        return -1;
    }

    /**
     * Centre x of a dot slot from target layout widths.
     * This is unchanged in spirit from Ricelin: the active workspace becomes
     * the wider stick while inactive workspaces remain dots.
     */
    function slotCenterX(idx) {
        let x = 0;

        for (let i = 0; i < idx; i++)
            x += (i === activeIndex ? stickW : dotW) + gap;

        return x + (idx === activeIndex ? stickW : dotW) / 2;
    }

    readonly property point activeDotPoint: {
        void workspaces.activeWorkspaceId;
        void workspaces.width;

        return Qt.point(
            slotCenterX(Math.max(0, activeIndex)),
            height / 2
        );
    }

    implicitWidth: row.implicitWidth + (parked.visible ? parked.width + gap : 0)
    implicitHeight: row.implicitHeight

    RowLayout {
        id: row

        anchors.left: parent.left
        anchors.verticalCenter: parent.verticalCenter
        spacing: workspaces.gap

        Repeater {
            model: workspaces.range

            delegate: Item {
                id: slot

                required property var modelData
                required property int index

                readonly property int wsId: modelData.id
                readonly property int wsIdx: modelData.idx
                readonly property bool isActive:
                    workspaces.activeWorkspaceId === wsId

                Layout.preferredWidth:
                    slot.isActive ? workspaces.stickW : workspaces.dotW

                Layout.preferredHeight: 22 * workspaces.s

                Behavior on Layout.preferredWidth {
                    NumberAnimation {
                        duration: Motion.fast
                        easing.type: Motion.easeStandard
                    }
                }

                Rectangle {
                    anchors.centerIn: parent

                    width: parent.width
                    height: workspaces.dotW
                    radius: height / 2

                    color:
                        slot.isActive ? Theme.vermLit : Theme.cream

                    opacity:
                        slot.isActive
                            ? 1.0
                            : (area.containsMouse ? 0.7 : 0.3)

                    Behavior on opacity {
                        NumberAnimation {
                            duration: Motion.fast
                        }
                    }
                }

                MouseArea {
                    id: area

                    anchors.fill: parent
                    anchors.leftMargin: -workspaces.gap / 2
                    anchors.rightMargin: -workspaces.gap / 2
                    anchors.topMargin: -8 * workspaces.s
                    anchors.bottomMargin: -8 * workspaces.s

                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor

                    onClicked:
                        Niri.focusWorkspace(slot.wsId)

                    onContainsMouseChanged: {
                        if (containsMouse)
                            workspaces.hoverIndex = slot.index;
                        else if (workspaces.hoverIndex === slot.index)
                            workspaces.hoverIndex = -1;
                    }
                }
            }
        }
    }

    Rectangle {
        id: parked
        readonly property bool showing: workspaces.parkedSpace !== null
            && workspaces.activeWorkspaceId === workspaces.parkedSpace.id

        anchors.left: row.right
        anchors.leftMargin: workspaces.gap
        anchors.verticalCenter: parent.verticalCenter
        visible: workspaces.parkedCount > 0
        width: parkedRow.implicitWidth + 10 * workspaces.s
        height: 18 * workspaces.s
        radius: height / 2
        color: showing ? Theme.accentContainer : "transparent"
        border.width: 1
        border.color: parkedArea.containsMouse ? Theme.focusRing : Theme.hair
        Accessible.role: Accessible.Button
        Accessible.name: workspaces.parkedCount + " parked windows. Show them"

        Row {
            id: parkedRow
            anchors.centerIn: parent
            spacing: 3 * workspaces.s
            GlyphIcon {
                anchors.verticalCenter: parent.verticalCenter
                width: 10 * workspaces.s
                height: width
                name: "layers"
                color: parked.showing ? Theme.accentContainerInk : Theme.secondaryText
                stroke: 1.8
            }
            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: workspaces.parkedCount
                color: parked.showing ? Theme.accentContainerInk : Theme.secondaryText
                font.family: Theme.font
                font.pixelSize: Theme.px(10, workspaces.s, 9)
                font.weight: Font.DemiBold
                font.features: { "tnum": 1 }
            }
        }

        MouseArea {
            id: parkedArea
            anchors.fill: parent
            anchors.margins: -4 * workspaces.s
            hoverEnabled: true
            acceptedButtons: Qt.LeftButton | Qt.RightButton
            cursorShape: Qt.PointingHandCursor
            onClicked: (e) => {
                if (e.button === Qt.RightButton) {
                    const list = Parking.windowsForOutput(workspaces.screenName);
                    if (list.length)
                        Parking.restore(list[list.length - 1].id);
                } else {
                    Niri.focusWorkspace(workspaces.parkedSpace.id);
                }
            }
        }

        Tooltip {
            s: workspaces.s
            placement: "below"
            title: workspaces.parkedCount + " parked"
            desc: "Click to show · right-click to return one"
            show: parkedArea.containsMouse
        }
    }
}
