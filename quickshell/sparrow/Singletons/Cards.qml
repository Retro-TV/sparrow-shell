pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io

Singleton {
    id: root

    property var current: null
    property int serial: 0
    property bool hovered: false
    property string feedback: ""
    property var inspection: null
    readonly property bool busy: captureAction.running
    signal openInbox()

    function offer(item) {
        if (item.kind === "recap" && current && current.kind !== "recap")
            return;
        feedback = "";
        hovered = false;
        current = Object.assign({}, item, { id: ++serial });
        deadline.interval = item.kind === "recap" ? 4000 : 5000;
        deadline.restart();
    }

    function dismiss(id) {
        if (current && current.id === id) {
            deadline.stop();
            current = null;
            hovered = false;
        }
    }

    function inspect(kind, path, directory) {
        if (!path || !directory || validator.running)
            return;
        inspection = {kind: kind, path: path, directory: directory};
        validator.running = true;
    }

    function act(action) {
        if (!current || busy)
            return;
        if (current.kind === "recap" && action === "open") {
            dismiss(current.id);
            openInbox();
            return;
        }
        if (current.kind === "recap" || (action !== "open" && action !== "copy"))
            return;
        captureAction.cardId = current.id;
        captureAction.command = ["python3", Quickshell.shellPath("scripts/capture_card.py"),
            action, current.kind, current.path, current.directory];
        captureAction.running = true;
    }

    Timer {
        id: deadline
        onTriggered: {
            if (root.current && (root.hovered || root.busy))
                restart();
            else if (root.current)
                root.dismiss(root.current.id);
        }
    }

    Process {
        id: validator
        command: root.inspection ? ["python3", Quickshell.shellPath("scripts/capture_card.py"),
            "inspect", root.inspection.kind, root.inspection.path, root.inspection.directory] : []
        stdout: StdioCollector { id: validated }
        onExited: code => {
            if (code !== 0)
                return;
            try {
                root.offer(Object.assign(JSON.parse(validated.text), {directory: root.inspection.directory}));
            } catch (error) {}
        }
    }

    Process {
        id: captureAction
        property int cardId: -1
        onExited: code => {
            if (root.current && root.current.id === cardId)
                root.feedback = code !== 0 ? "Capture unavailable"
                    : command[2] === "copy" ? "File copied" : "Opened";
        }
    }

    Connections {
        target: ScreenRec
        function onLastCaptureChanged() {
            const capture = ScreenRec.lastCapture;
            if (capture)
                root.inspect("recording", capture.path, capture.directory);
        }
    }

    Connections {
        target: Notifs
        function onCaptureNotice(path) {
            const pictures = Quickshell.env("XDG_PICTURES_DIR")
                || Quickshell.env("HOME") + "/Pictures";
            root.inspect("screenshot", path, Quickshell.env("RISHOT_SAVEDIR") || pictures + "/Screenshots");
        }
        function onRecapRequested(count) {
            root.offer({kind: "recap", count: count});
        }
    }
}
