pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Services.SystemTray
import "Singletons"

// The menu is drawn in the owning Pill window, above its controls.
Item {
    id: tray

    property real s: 1
    property Item popupLayer
    property Item pillBody
    property bool menuOpen: false
    property Item menuAnchor: null
    property int menuRevision: 0
    signal requestMenu()
    signal dismissMenu()

    Component.onDestruction: if (menuOpen) dismissMenu()

    property bool allowed: true
    visible: allowed && SystemTray.items.values.length > 0
    onAllowedChanged: if (!allowed && menuOpen) dismissMenu()
    implicitWidth: visible ? row.implicitWidth : 0
    implicitHeight: 24 * tray.s

    function showMenu(item, anchorItem) {
        if (!item || !item.hasMenu || !item.menu || !popupLayer || !pillBody)
            return;
        ++menuRevision;
        card.expandedIdx = -1;
        menuAnchor = anchorItem;
        opener.menu = item.menu;
        requestMenu();
        if (menuOpen) {
            menu.forceActiveFocus();
        } else {
            opener.menu = null;
            menuAnchor = null;
        }
    }

    function containsMenuPoint(point) {
        return menu.visible && card.contains(popupLayer.mapToItem(card, point.x, point.y));
    }

    onMenuOpenChanged: if (!menuOpen) {
        card.expandedIdx = -1;
        opener.menu = null;
        menuAnchor = null;
    }
    onMenuAnchorChanged: if (menuOpen && !menuAnchor) dismissMenu()

    Rectangle {
        anchors.fill: parent
        radius: height / 2
        color: Theme.styleGroupBg
        border.color: Theme.studio ? Theme.styleGroupBorder : "transparent"
    }

    QsMenuOpener {
        id: opener
    }

    RowLayout {
        id: row
        anchors.fill: parent
        spacing: 2 * tray.s

        Repeater {
            model: SystemTray.items

            delegate: Item {
                id: slot

                required property var modelData
                readonly property var itemData: modelData !== null && modelData !== undefined
                    && typeof modelData === "object" ? modelData : null
                readonly property var safeItemData: itemData || ({
                    icon: "",
                    tooltipTitle: "",
                    title: "",
                    id: ""
                })

                Layout.preferredWidth: 24 * tray.s
                Layout.preferredHeight: 24 * tray.s

                Rectangle {
                    anchors.fill: parent
                    anchors.margins: 1 * tray.s
                    radius: 6 * tray.s
                    color: area.containsMouse || area.pressed ? Theme.frameBg : "transparent"
                    border.width: 1
                    border.color: tray.menuAnchor === slot ? Theme.focusRing : "transparent"
                    scale: area.pressed ? 0.92 : 1
                    Behavior on color { ColorAnimation { duration: Motion.fast } }
                    Behavior on border.color { ColorAnimation { duration: Motion.fast } }
                    Behavior on scale { NumberAnimation { duration: Motion.fast } }
                }

                Image {
                    anchors.centerIn: parent
                    source: slot.safeItemData.icon
                    sourceSize.width: 32
                    sourceSize.height: 32
                    width: 16 * tray.s
                    height: 16 * tray.s
                    fillMode: Image.PreserveAspectFit
                    smooth: true
                    cache: true
                    // Icon providers build QPixmaps; doing that on the loader thread crashes Quickshell.
                    asynchronous: String(source).indexOf("image://") !== 0
                }

                Component.onDestruction: if (tray.menuAnchor === slot) tray.dismissMenu()

                MouseArea {
                    id: area
                    objectName: "trayIcon:" + slot.safeItemData.id
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    acceptedButtons: Qt.LeftButton | Qt.RightButton | Qt.MiddleButton
                    onClicked: (mouse) => {
                        const item = slot.itemData;
                        if (!item)
                            return;
                        if (mouse.button === Qt.MiddleButton) {
                            item.secondaryActivate();
                        } else if (mouse.button === Qt.RightButton) {
                            tray.showMenu(item, slot);
                        } else if (item.onlyMenu) {
                            tray.showMenu(item, slot);
                        } else {
                            item.activate();
                        }
                    }
                    onWheel: (wheel) => {
                        const item = slot.itemData;
                        if (item)
                            item.scroll(wheel.angleDelta.y, false);
                    }
                }

                Tooltip {
                    s: tray.s
                    placement: "below"
                    title: slot.safeItemData.tooltipTitle || slot.safeItemData.title || slot.safeItemData.id
                    show: area.containsMouse && !tray.menuOpen
                }
            }
        }
    }

    /**
     * One menu line: separator, or a row with optional checkbox/radio state,
     * icon, label and a submenu chevron that rotates when expanded. Used for
     * both top-level entries and indented submenu children.
     */
    component MenuRow: Item {
        id: mrow

        property var entryData
        property real indent: 0
        property bool expanded: false
        readonly property bool validEntry: entryData !== null && entryData !== undefined
            && typeof entryData === "object"
        // A plain-value copy: a var holding the menu entry itself reads null as
        // soon as the entry is destroyed, before any guard binding re-runs.
        readonly property var safeEntryData: {
            const e = validEntry ? entryData : null;
            return {
                isSeparator: e?.isSeparator ?? false,
                icon: e?.icon ?? "",
                text: e?.text ?? "",
                enabled: e?.enabled ?? false,
                hasChildren: e?.hasChildren ?? false,
                buttonType: e?.buttonType ?? QsMenuButtonType.None,
                checkState: e?.checkState ?? Qt.Unchecked
            };
        }
        signal activated()

        readonly property bool actionable: visible && !safeEntryData.isSeparator && safeEntryData.enabled
        readonly property bool highlighted: activeFocus || mrowArea.containsMouse
        activeFocusOnTab: actionable
        Accessible.role: Accessible.MenuItem
        Accessible.name: safeEntryData.text
        Accessible.focusable: actionable

        Keys.onPressed: event => {
            if (actionable && (event.key === Qt.Key_Return || event.key === Qt.Key_Enter
                    || event.key === Qt.Key_Space)) {
                if (!event.isAutoRepeat)
                    activated();
                event.accepted = true;
            }
        }

        visible: validEntry
        height: !validEntry ? 0 : (safeEntryData.isSeparator ? 9 * tray.s : 32 * tray.s)

        Rectangle {
            visible: mrow.safeEntryData.isSeparator === true
            anchors.verticalCenter: parent.verticalCenter
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.leftMargin: 8 * tray.s + mrow.indent
            anchors.rightMargin: 8 * tray.s
            height: 1
            color: Theme.hair
        }

        Rectangle {
            visible: !mrow.safeEntryData.isSeparator
            anchors.fill: parent
            anchors.leftMargin: mrow.indent
            radius: 8 * tray.s
            color: mrowArea.pressed ? Theme.accentContainer
                : mrow.highlighted && mrow.actionable ? Theme.frameBg : "transparent"
            border.color: mrow.activeFocus ? Theme.focusRing : "transparent"

            Rectangle {
                anchors.left: parent.left
                anchors.verticalCenter: parent.verticalCenter
                anchors.leftMargin: 6 * tray.s
                width: 2.5 * tray.s
                height: parent.height * 0.46
                radius: width / 2
                color: Theme.vermLit
                opacity: mrow.highlighted && mrow.actionable ? 1 : 0
                Behavior on opacity { NumberAnimation { duration: Motion.fast } }
            }

            Rectangle {
                id: stateBox
                anchors.left: parent.left
                anchors.verticalCenter: parent.verticalCenter
                anchors.leftMargin: 16 * tray.s
                readonly property bool isCheck: mrow.safeEntryData.buttonType === QsMenuButtonType.CheckBox
                readonly property bool isRadio: mrow.safeEntryData.buttonType === QsMenuButtonType.RadioButton
                readonly property bool present: isCheck || isRadio
                readonly property bool checked: mrow.safeEntryData.checkState === Qt.Checked
                visible: present
                width: present ? 11 * tray.s : 0
                height: 11 * tray.s
                radius: isRadio ? width / 2 : 3 * tray.s
                color: "transparent"
                border.width: 1
                border.color: checked ? Theme.vermLit : Theme.border

                Rectangle {
                    anchors.centerIn: parent
                    visible: stateBox.checked
                    width: 5 * tray.s
                    height: 5 * tray.s
                    radius: stateBox.isRadio ? width / 2 : 1.5 * tray.s
                    color: Theme.vermLit
                }
            }

            Image {
                id: entryIcon
                anchors.left: stateBox.right
                anchors.verticalCenter: parent.verticalCenter
                anchors.leftMargin: stateBox.present ? 8 * tray.s : 0
                width: mrow.safeEntryData.icon ? 15 * tray.s : 0
                height: 15 * tray.s
                source: mrow.safeEntryData.icon || ""
                sourceSize.width: 30
                sourceSize.height: 30
                fillMode: Image.PreserveAspectFit
                smooth: true
                cache: true
                visible: !!mrow.safeEntryData.icon
            }

            Text {
                anchors.left: entryIcon.right
                anchors.leftMargin: mrow.safeEntryData.icon ? 9 * tray.s : 0
                anchors.verticalCenter: parent.verticalCenter
                anchors.right: chevron.visible ? chevron.left : parent.right
                anchors.rightMargin: 14 * tray.s
                text: mrow.safeEntryData.text
                textFormat: Text.PlainText
                color: !mrow.safeEntryData.enabled ? Theme.disabledText
                    : (mrow.highlighted ? Theme.primaryText : Theme.secondaryText)
                font.family: Theme.font
                font.pixelSize: Theme.px(12.5, tray.s, 11)
                font.weight: Font.Medium
                elide: Text.ElideRight
            }

            GlyphIcon {
                id: chevron
                anchors.right: parent.right
                anchors.rightMargin: 10 * tray.s
                anchors.verticalCenter: parent.verticalCenter
                visible: mrow.safeEntryData.hasChildren === true
                width: 10 * tray.s
                height: 10 * tray.s
                name: "chevron-right"
                color: mrow.expanded ? Theme.vermLit : Theme.iconDim
                stroke: 2
                rotation: mrow.expanded ? 90 : 0
                Behavior on rotation { NumberAnimation { duration: Motion.fast } }
            }

            MouseArea {
                id: mrowArea
                anchors.fill: parent
                hoverEnabled: true
                enabled: mrow.actionable
                cursorShape: Qt.PointingHandCursor
                onClicked: mrow.activated()
            }
        }
    }

    FocusScope {
        id: menu
        objectName: "trayMenu"
        parent: tray.popupLayer
        z: 10
        anchors.fill: parent
        visible: tray.menuOpen && tray.menuAnchor !== null

        Keys.onEscapePressed: event => {
            if (!event.isAutoRepeat)
                tray.dismissMenu();
        }

        // Compute in output-local Qt logical coordinates. A screen's global
        // origin and devicePixelRatio are irrelevant within this same window.
        Rectangle {
            id: card

            objectName: "trayMenuCard"
            // Re-evaluate the mapped point when the Pill or tray relayouts.
            readonly property real edge: Math.min(8 * tray.s,
                Math.min(menu.width, menu.height) / 2)
            readonly property point anchorPoint: {
                const anchor = tray.menuAnchor;
                const body = tray.pillBody;
                if (!anchor || !body)
                    return Qt.point(0, 0);
                // mapToItem does not subscribe to the ancestor transforms.
                for (let item = anchor; item && item !== menu.parent; item = item.parent) {
                    void item.x;
                    void item.y;
                }
                const icon = anchor.mapToItem(menu, anchor.width / 2, 0);
                const bottom = body.mapToItem(menu, 0, body.height);
                return Qt.point(icon.x, bottom.y);
            }
            x: Math.max(edge, Math.min(anchorPoint.x - width / 2, menu.width - width - edge))
            y: Math.max(edge, Math.min(anchorPoint.y + 6 * tray.s,
                menu.height - edge - Math.min(implicitHeight, 48 * tray.s)))
            width: Math.max(0, Math.min(192 * tray.s, menu.width - 2 * edge))
            radius: (Theme.studio ? 13 : 10) * tray.s
            clip: true
            color: Theme.cardBot
            border.width: 1
            border.color: Theme.hair

            property int expandedIdx: -1

            implicitHeight: col.implicitHeight + 12 * tray.s
            height: Math.max(0, Math.min(implicitHeight, menu.height - y - edge))

            Rectangle {
                anchors.top: parent.top
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.topMargin: 1
                anchors.leftMargin: 10 * tray.s
                anchors.rightMargin: 10 * tray.s
                height: 1
                color: Theme.sheen
            }

            MouseArea {
                anchors.fill: parent
                acceptedButtons: Qt.AllButtons
            }

            Flickable {
                id: list
                anchors.fill: parent
                anchors.margins: 6 * tray.s
                contentHeight: col.implicitHeight
                contentWidth: width
                boundsBehavior: Flickable.StopAtBounds
                clip: true
                interactive: contentHeight > height
                onVisibleChanged: if (!visible) contentY = 0

                Column {
                    id: col
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: parent.top
                    spacing: 0

                    Repeater {
                        model: opener.children ? opener.children.values : []

                        delegate: Column {
                            id: entry

                            required property var modelData
                            required property int index
                            readonly property bool validEntry: modelData !== null
                                && modelData !== undefined && typeof modelData === "object"
                            readonly property bool expanded: card.expandedIdx === index

                            width: col.width
                            visible: validEntry
                            height: validEntry ? implicitHeight : 0

                            MenuRow {
                                width: parent.width
                                entryData: entry.validEntry ? entry.modelData : null
                                expanded: entry.expanded
                                onActivated: {
                                    if (!entry.validEntry)
                                        return;

                                    if (entry.modelData.hasChildren) {
                                        card.expandedIdx = entry.expanded ? -1 : entry.index;
                                    } else {
                                        entry.modelData.triggered();
                                        tray.dismissMenu();
                                    }
                                }
                            }

                            QsMenuOpener {
                                id: childOpener
                                menu: entry.validEntry && entry.expanded ? entry.modelData : null
                            }

                            Repeater {
                                model: childOpener.children ? childOpener.children.values : []

                                delegate: MenuRow {
                                    required property var modelData
                                    width: entry.width
                                    indent: 14 * tray.s
                                    entryData: modelData
                                    onActivated: {
                                        if (validEntry && !safeEntryData.hasChildren) {
                                            entryData.triggered();
                                            tray.dismissMenu();
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
