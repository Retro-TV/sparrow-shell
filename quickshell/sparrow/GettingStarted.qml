pragma ComponentBehavior: Bound

import QtQuick
import Quickshell.Io
import "lib/keybind-catalog.js" as Catalog
import "Singletons"

PillSurface {
    id: root

    mTop: 14
    mLeft: 18
    mRight: 18
    mBottom: 14
    implicitHeight: content.implicitHeight

    signal requestSurface(string name)

    readonly property var effectiveKeys: {
        var result = ({});
        for (var i = 0; i < Catalog.entries.length; i++)
            result[Catalog.entries[i].id] = Catalog.entries[i].key;

        var lines = bindsFile.text().split("\n");
        for (var j = 0; j < lines.length; j++) {
            var match = lines[j].match(/^\s*\/\/ override: ([a-z0-9-]+) = (.+)$/);
            if (match)
                result[match[1]] = match[2];
        }
        return result;
    }

    function shortcut(id) {
        return effectiveKeys[id] || "—";
    }

    function activateAction(name) {
        if (name === "done") {
            requestClose();
            return;
        }
        if (name.length > 0)
            requestSurface(name);
    }

    onActiveChanged: if (active) bindsFile.reload()

    FileView {
        id: bindsFile
        path: Niri.configPath.replace(/\/config\.kdl$/, "/sparrow/user-binds.kdl")
        blockLoading: true
        watchChanges: true
        printErrors: false
        onFileChanged: reload()
    }

    Column {
        id: content
        width: parent.width
        spacing: 0

        SettingsHeader {
            s: root.s
            title: "GETTING STARTED"
            showBack: true
            showDivider: true
        }

        Item { width: 1; height: 12 * root.s }

        Text {
            text: "Welcome to Sparrow"
            textFormat: Text.PlainText
            color: Theme.primaryText
            font.family: Theme.font
            font.pixelSize: Theme.px(18, root.s, 14.5)
            font.weight: Font.Bold
        }

        Item { width: 1; height: 4 * root.s }

        Text {
            width: parent.width
            text: "Your Niri desktop, gathered in one morphing Pill."
            textFormat: Text.PlainText
            color: Theme.secondaryText
            font.family: Theme.font
            font.pixelSize: Theme.px(11, root.s, 10)
            wrapMode: Text.WordWrap
        }

        Item { width: 1; height: 14 * root.s }

        Text {
            text: "START HERE"
            textFormat: Text.PlainText
            color: Theme.sectionText
            font.family: Theme.font
            font.pixelSize: Theme.px(9.5, root.s, 9)
            font.weight: Font.Bold
            font.letterSpacing: 1.2 * root.s
        }

        Item { width: 1; height: 7 * root.s }

        Grid {
            id: actions
            width: parent.width
            columns: 2
            rowSpacing: 8 * root.s
            columnSpacing: 8 * root.s

            Repeater {
                model: [
                    { id: "launcher", title: "Launcher", detail: "Find and open apps", icon: "app-window", action: "launcher" },
                    { id: "wallpaper-picker", title: "Wallpaper", detail: "Choose your scene", icon: "monitor", action: "wallpaper" },
                    { id: "keybinds", title: "Keybinds", detail: "View or edit shortcuts", icon: "keyboard", action: "keybinds" },
                    { id: "recorder", title: "Recorder", detail: "Capture your screen", icon: "video", action: "recorder" }
                ]

                delegate: Rectangle {
                    id: actionCard
                    required property var modelData
                    width: (actions.width - actions.columnSpacing) / 2
                    height: 68 * root.s
                    readonly property string shortcutLabel: root.shortcut(modelData.id)
                    radius: 11 * root.s
                    color: cardMouse.containsMouse ? Theme.frameBg : Theme.tileBg
                    border.width: 1
                    border.color: cardMouse.containsMouse ? Qt.alpha(Theme.onGlow, 0.45) : Theme.hairSoft
                    scale: cardMouse.pressed ? 0.985 : 1
                    Behavior on color { ColorAnimation { duration: Motion.fast } }
                    Behavior on border.color { ColorAnimation { duration: Motion.fast } }
                    Behavior on scale { NumberAnimation { duration: Motion.fast } }

                    Rectangle {
                        id: cardIconBox
                        anchors.left: parent.left
                        anchors.leftMargin: 10 * root.s
                        anchors.top: parent.top
                        anchors.topMargin: 10 * root.s
                        width: 24 * root.s
                        height: 24 * root.s
                        radius: 7 * root.s
                        color: cardMouse.containsMouse ? Qt.alpha(Theme.onGlow, 0.16) : Theme.frameBg

                        GlyphIcon {
                            anchors.centerIn: parent
                            width: 14 * root.s
                            height: 14 * root.s
                            name: actionCard.modelData.icon
                            color: Theme.accentText
                            stroke: 1.8
                        }
                    }

                    Rectangle {
                        id: keycap
                        anchors.right: parent.right
                        anchors.rightMargin: 9 * root.s
                        anchors.verticalCenter: cardIconBox.verticalCenter
                        visible: actionCard.shortcutLabel !== "—"
                        width: visible ? keyText.implicitWidth + 10 * root.s : 0
                        height: Math.max(18, Math.round(19 * root.s))
                        radius: 5 * root.s
                        color: Theme.frameBg
                        border.width: 1
                        border.color: Theme.hairSoft

                        Text {
                            id: keyText
                            anchors.centerIn: parent
                            text: actionCard.shortcutLabel
                            textFormat: Text.PlainText
                            color: Theme.secondaryText
                            font.family: Theme.font
                            font.pixelSize: Theme.px(9, root.s, 9)
                            font.weight: Font.DemiBold
                        }
                    }

                    Column {
                        anchors.left: parent.left
                        anchors.leftMargin: 10 * root.s
                        anchors.right: parent.right
                        anchors.rightMargin: 10 * root.s
                        anchors.bottom: parent.bottom
                        anchors.bottomMargin: 9 * root.s
                        spacing: 1 * root.s

                        Text {
                            width: parent.width
                            text: actionCard.modelData.title
                            textFormat: Text.PlainText
                            color: Theme.primaryText
                            font.family: Theme.font
                            font.pixelSize: Theme.px(11, root.s, 10)
                            font.weight: Font.DemiBold
                            elide: Text.ElideRight
                        }

                        Text {
                            width: parent.width
                            text: actionCard.modelData.detail
                            textFormat: Text.PlainText
                            color: Theme.secondaryText
                            font.family: Theme.font
                            font.pixelSize: Theme.px(9.5, root.s, 9)
                            elide: Text.ElideRight
                        }
                    }

                    MouseArea {
                        id: cardMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.activateAction(actionCard.modelData.action)
                    }
                }
            }
        }

        Item { width: 1; height: 10 * root.s }

        Rectangle {
            width: parent.width
            implicitHeight: tipsCol.implicitHeight + 16 * root.s
            radius: 10 * root.s
            color: Theme.tileBg
            border.width: 1
            border.color: Theme.hairSoft

            Column {
                id: tipsCol
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                anchors.leftMargin: 11 * root.s
                anchors.rightMargin: 11 * root.s
                spacing: 8 * root.s

                Item {
                    width: parent.width
                    height: 18 * root.s

                    Row {
                        anchors.left: parent.left
                        anchors.right: pillTipHint.left
                        anchors.rightMargin: 8 * root.s
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 8 * root.s

                        GlyphIcon {
                            anchors.verticalCenter: parent.verticalCenter
                            width: 14 * root.s
                            height: 14 * root.s
                            name: "pill"
                            color: Theme.accentText
                            stroke: 1.8
                        }

                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: "Reveal & pin the Pill"
                            textFormat: Text.PlainText
                            color: Theme.primaryText
                            font.family: Theme.font
                            font.pixelSize: Theme.px(10, root.s, 9.5)
                            font.weight: Font.DemiBold
                        }
                    }

                    Text {
                        id: pillTipHint
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        text: "Top edge · Click to pin"
                        textFormat: Text.PlainText
                        color: Theme.secondaryText
                        font.family: Theme.font
                        font.pixelSize: Theme.px(9.5, root.s, 9)
                        font.weight: Font.Medium
                    }
                }

                Rectangle { width: parent.width; height: 1; color: Theme.hairSoft }

                Item {
                    width: parent.width
                    height: 18 * root.s

                    Row {
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 8 * root.s

                        GlyphIcon {
                            anchors.verticalCenter: parent.verticalCenter
                            width: 14 * root.s
                            height: 14 * root.s
                            name: "lock"
                            color: Theme.iconDim
                            stroke: 1.8
                        }

                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: "Lock your session"
                            textFormat: Text.PlainText
                            color: Theme.secondaryText
                            font.family: Theme.font
                            font.pixelSize: Theme.px(10, root.s, 9.5)
                        }
                    }

                    StatusChip {
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        s: root.s
                        text: root.shortcut("lock")
                        tone: "neutral"
                    }
                }
            }
        }

        Item { width: 1; height: 9 * root.s }

        ActionButton {
            s: root.s
            compact: true
            glyph: "sparkles"
            text: "Optional AI setup"
            onClicked: root.activateAction("ai-setup")
        }

        Item { width: 1; height: 9 * root.s }

        Text {
            width: parent.width
            text: "Open the gear for settings. Wallpaper colors adapt automatically across the shell."
            textFormat: Text.PlainText
            color: Theme.mutedText
            font.family: Theme.font
            font.pixelSize: Theme.px(9.5, root.s, 9)
            wrapMode: Text.WordWrap
        }
    }
}
