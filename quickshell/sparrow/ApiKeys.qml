pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import Quickshell
import Quickshell.Io
import "Singletons"

/** Per-user provider credentials. Secrets stay in private XDG state, not flags.json. */
SettingsSurface {
    id: root

    backSurface: "settings"
    implicitHeight: content.implicitHeight
    readonly property string helper: Quickshell.shellPath("scripts/wallhaven-key.py")

    property string draft: ""
    property string note: ""
    property bool configured: false
    property bool busy: false
    property bool reveal: false

    function refresh() {
        if (statusProc.running)
            return;
        statusProc.running = true;
    }

    function saveKey() {
        if (busy || !draft.length)
            return;
        busy = true;
        note = "Saving…";
        saveProc.running = true;
    }

    function clearKey() {
        if (busy || !configured)
            return;
        busy = true;
        note = "Removing…";
        removeProc.running = true;
    }

    onOpenChanged: if (open) refresh()
    Component.onCompleted: if (open) refresh()

    Process {
        id: statusProc
        command: ["python3", root.helper, "status"]
        stdout: StdioCollector { id: statusOutput }
        onExited: function(exitCode) {
            if (exitCode !== 0) {
                root.note = "Could not read key status";
                return;
            }
            try {
                root.configured = Boolean(JSON.parse(statusOutput.text).configured);
                if (!root.busy)
                    root.note = root.configured ? "Key saved on this device" : "No key saved";
            } catch (error) {
                root.note = "Could not read key status";
            }
        }
    }

    Process {
        id: saveProc
        command: ["python3", root.helper, "set"]
        stdinEnabled: true
        stdout: StdioCollector { id: saveOutput }
        onStarted: {
            write(root.draft + "\n");
            root.draft = "";
            keyField.clear();
        }
        onExited: function(exitCode) {
            root.busy = false;
            if (exitCode !== 0) {
                root.note = "Could not save key";
                return;
            }
            root.configured = true;
            root.draft = "";
            keyField.clear();
            root.note = "Key saved on this device";
        }
    }

    Process {
        id: removeProc
        command: ["python3", root.helper, "remove"]
        stdout: StdioCollector { id: removeOutput }
        onExited: function(exitCode) {
            root.busy = false;
            if (exitCode !== 0) {
                root.note = "Could not remove key";
                return;
            }
            root.configured = false;
            root.draft = "";
            keyField.clear();
            root.note = "Key removed";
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
            title: "API KEYS"
            showBack: true
            showDivider: true
        }

        Rectangle {
            width: parent.width
            implicitHeight: cardCol.implicitHeight + 22 * root.s
            radius: Motion.rTile * root.s
            color: Theme.tileBg
            border.width: 1
            border.color: Theme.hairSoft

            Column {
                id: cardCol
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.margins: 11 * root.s
                spacing: 9 * root.s

                Item {
                    width: parent.width
                    height: 22 * root.s

                    Text {
                        anchors.left: parent.left
                        anchors.verticalCenter: parent.verticalCenter
                        text: "Wallhaven"
                        textFormat: Text.PlainText
                        color: Theme.primaryText
                        font.family: Theme.font
                        font.pixelSize: Theme.px(12.5, root.s, 11)
                        font.weight: Font.DemiBold
                    }

                    StatusChip {
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        s: root.s
                        text: root.configured ? "Configured" : "Not set"
                        tone: root.configured ? "accent" : "muted"
                    }
                }

                Rectangle {
                    width: parent.width
                    height: 34 * root.s
                    radius: 8 * root.s
                    color: Theme.frameBg
                    border.width: keyField.activeFocus ? 1.5 : 1
                    border.color: keyField.activeFocus ? Theme.focusRing : Theme.hairSoft

                    TextField {
                        id: keyField
                        anchors.left: parent.left
                        anchors.leftMargin: 10 * root.s
                        anchors.right: revealBtn.left
                        anchors.rightMargin: 8 * root.s
                        anchors.verticalCenter: parent.verticalCenter
                        background: null
                        padding: 0
                        color: Theme.primaryText
                        font.family: Theme.font
                        font.pixelSize: Theme.px(11.5, root.s, 10.5)
                        placeholderText: root.configured ? "Enter a replacement key" : "Paste API key"
                        placeholderTextColor: Theme.mutedText
                        selectByMouse: true
                        selectionColor: Theme.accentContainer
                        selectedTextColor: Theme.accentContainerInk
                        maximumLength: 512
                        echoMode: root.reveal ? TextInput.Normal : TextInput.Password
                        enabled: !root.busy
                        onTextEdited: root.draft = text
                        onAccepted: root.saveKey()
                    }

                    ActionButton {
                        id: revealBtn
                        anchors.right: parent.right
                        anchors.rightMargin: 5 * root.s
                        anchors.verticalCenter: parent.verticalCenter
                        s: root.s
                        compact: true
                        text: root.reveal ? "Hide" : "Show"
                        variant: "ghost"
                        onClicked: root.reveal = !root.reveal
                    }
                }

                Row {
                    width: parent.width
                    spacing: 7 * root.s

                    ActionButton {
                        s: root.s
                        text: "Save key"
                        variant: "primary"
                        enabled: !root.busy && root.draft.length > 0
                        onClicked: root.saveKey()
                    }

                    ActionButton {
                        s: root.s
                        text: "Remove"
                        variant: "danger"
                        enabled: root.configured && !root.busy
                        onClicked: root.clearKey()
                    }

                    Text {
                        width: Math.max(0, parent.width - 170 * root.s)
                        anchors.verticalCenter: parent.verticalCenter
                        elide: Text.ElideRight
                        text: root.note
                        textFormat: Text.PlainText
                        color: Theme.secondaryText
                        font.family: Theme.font
                        font.pixelSize: Theme.px(9.5, root.s, 9)
                    }
                }

                Text {
                    width: parent.width
                    text: "Stored privately in local user state — never written to portable config."
                    textFormat: Text.PlainText
                    color: Theme.mutedText
                    font.family: Theme.font
                    font.pixelSize: Theme.px(9.5, root.s, 9)
                    wrapMode: Text.WordWrap
                }
            }
        }
    }
}
