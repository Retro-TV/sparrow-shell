pragma ComponentBehavior: Bound

import QtQuick
import "Singletons"

/**
 * FONT sub-surface: searchable list of installed font families with live
 * specimen preview, upgraded SparrowSearchField, overflow ScrollCue, and
 * high-contrast selected check state.
 */
SettingsSurface {
    id: root

    backSurface: "appearance"
    implicitHeight: content.implicitHeight
    rows: []

    property string query: ""
    property int focusIndex: 0
    property point lastPointer: Qt.point(-1, -1)

    readonly property string resetLabel: "Sparrow default (" + Theme.defaultFont + ")"
    readonly property real rowH: Math.round(32 * root.s)
    readonly property int maxVisibleRows: 7
    readonly property var notoKeep: ["Noto Sans", "Noto Serif", "Noto Sans Mono"]

    readonly property var families: {
        var seen = {};
        var out = [];
        var all = Theme.fontFamilies;
        for (var i = 0; i < all.length; i++) {
            var fam = all[i];
            if (!fam || fam.length === 0 || fam.charAt(0) === ".")
                continue;
            if (fam.indexOf("Noto ") === 0 && root.notoKeep.indexOf(fam) < 0)
                continue;
            if (seen[fam] === true)
                continue;
            seen[fam] = true;
            out.push(fam);
        }
        out.sort(function (a, b) { return a.toLowerCase() < b.toLowerCase() ? -1 : 1; });
        var q = root.query.trim().toLowerCase();
        var rows = [{ family: "", label: root.resetLabel, reset: true }];
        for (var k = 0; k < out.length; k++) {
            if (q.length === 0 || out[k].toLowerCase().indexOf(q) >= 0)
                rows.push({ family: out[k], label: out[k], reset: false });
        }
        return rows;
    }

    function pick(family) {
        Flags.uiFont = family;
    }

    function move(dir) {
        if (root.families.length === 0)
            return;
        root.focusIndex = Math.max(0, Math.min(root.families.length - 1, root.focusIndex + dir));
        list.positionViewAtIndex(root.focusIndex, ListView.Contain);
    }

    function activate() {
        if (root.focusIndex < 0 || root.focusIndex >= root.families.length)
            return;
        root.pick(root.families[root.focusIndex].family);
    }

    onActiveChanged: {
        if (active) {
            focusIndex = 0;
            Qt.callLater(searchField.input.forceActiveFocus);
        } else {
            query = "";
            searchField.text = "";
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
            title: "FONT"
            showBack: true
            showDivider: true
        }

        SparrowSearchField {
            id: searchField
            width: parent.width
            s: root.s
            placeholder: "Search fonts"
            counterText: String(root.families.length)
            onTextChanged: {
                root.query = text;
                root.focusIndex = 0;
            }
            onMoved: (d) => root.move(d)
            onAccepted: root.activate()
            onDismissed: root.goBack()
        }

        Rectangle {
            id: listFrame
            width: parent.width
            readonly property real maxListH: root.maxVisibleRows * root.rowH + (root.maxVisibleRows - 1) * list.spacing
            height: Math.min(list.contentHeight, maxListH) + (Theme.studio ? 8 * root.s : 0)
            radius: Theme.styleGroupRadius * root.s
            color: Theme.styleGroupBg
            border.width: 0

            ListView {
                id: list
                anchors.fill: parent
                anchors.margins: Theme.studio ? 4 * root.s : 0
                clip: true
                spacing: 2 * root.s
                boundsBehavior: Flickable.StopAtBounds
                model: root.families

                delegate: Item {
                    id: frow
                    required property int index
                    required property var modelData

                    readonly property bool isReset: frow.modelData.reset === true
                    readonly property bool selected: frow.isReset
                        ? Flags.uiFont.length === 0
                        : Flags.uiFont === frow.modelData.family
                    readonly property bool focused: root.focusIndex === frow.index

                    width: ListView.view.width
                    height: root.rowH

                    MouseArea {
                        id: rowArea
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onPositionChanged: (m) => {
                            var g = rowArea.mapToItem(null, m.x, m.y);
                            if (g.x !== root.lastPointer.x || g.y !== root.lastPointer.y) {
                                root.lastPointer = Qt.point(g.x, g.y);
                                root.focusIndex = frow.index;
                            }
                        }
                        onClicked: root.pick(frow.modelData.family)
                    }

                    Rectangle {
                        anchors.fill: parent
                        radius: Theme.styleControlRadius * root.s
                        color: frow.selected ? Theme.styleActiveBg
                            : (frow.focused ? Theme.styleHoverBg : "transparent")
                        border.width: frow.selected ? (Theme.studio ? 0 : 1) : (frow.focused ? 1 : 0)
                        border.color: frow.selected ? Theme.styleActiveBorder : Qt.alpha(Theme.focusRing, 0.55)
                        Behavior on color { ColorAnimation { duration: Motion.fast } }
                    }

                    Text {
                        anchors.left: parent.left
                        anchors.leftMargin: 10 * root.s
                        anchors.right: tick.left
                        anchors.rightMargin: 10 * root.s
                        anchors.verticalCenter: parent.verticalCenter
                        text: frow.modelData.label
                        textFormat: Text.PlainText
                        color: frow.selected ? Theme.styleActiveInk : Theme.primaryText
                        font.family: frow.isReset ? Theme.defaultFont : frow.modelData.family
                        font.pixelSize: Theme.px(12, root.s, 10.5)
                        font.weight: frow.selected ? Font.DemiBold : Font.Medium
                        elide: Text.ElideRight
                    }

                    GlyphIcon {
                        id: tick
                        anchors.right: parent.right
                        anchors.rightMargin: 10 * root.s
                        anchors.verticalCenter: parent.verticalCenter
                        visible: frow.selected
                        width: 14 * root.s
                        height: 14 * root.s
                        name: "check"
                        color: Theme.styleActiveInk
                        stroke: 2.2
                    }
                }
            }

            Rectangle {
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.bottom: parent.bottom
                height: 24 * root.s
                z: 5
                visible: list.contentHeight > list.height + 2
                    && (list.visibleArea.yPosition + list.visibleArea.heightRatio) < 0.99
                gradient: Gradient {
                    GradientStop { position: 0.0; color: "transparent" }
                    GradientStop { position: 1.0; color: Theme.cardBot }
                }
            }

            ScrollCue {
                flick: list
                s: root.s
            }

            WheelScroller {
                anchors.fill: parent
                s: root.s
                flick: list
            }
        }
    }
}
