pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import "."

/**
 * Opt-in text clipboard history, held in memory only. Off unless
 * Flags.clipboardHistory is true; paused while the session is locked; turning
 * it off forgets everything. Nothing is written to disk or logged.
 *
 * Sensitive copies are dropped: only CLIPBOARD_STATE=data is accepted (so an
 * older wl-paste that does not report a state captures nothing), and the
 * password-manager MIME hint is checked again. An app that sets no hint cannot
 * be told apart from ordinary text.
 */
Singleton {
    id: root

    readonly property bool supported: Flags.clipboardHistory !== undefined
    readonly property bool enabled: Flags.clipboardHistory === true
    readonly property bool paused: ScreenLock.locked === true
    readonly property int limit: 50
    property var items: []
    property int serial: 0

    function initialize() {}

    onEnabledChanged: if (!enabled) clear()

    function add(text) {
        if (!root.enabled || root.paused || typeof text !== "string" || text.trim().length === 0)
            return;
        root.serial++;
        root.items = [{ id: root.serial, text: text }]
            .concat(root.items.filter(function(c) { return c.text !== text; }))
            .slice(0, root.limit);
    }

    function remove(id) {
        root.items = root.items.filter(function(c) { return c.id !== id; });
    }

    function clear() { root.items = []; }

    /** Text goes over stdin so it never shows up in a process list. */
    function copy(id) {
        var item = root.items.find(function(c) { return c.id === id; });
        if (!item || writer.running)
            return false;
        writer.pending = item.text;
        writer.stdinEnabled = true;
        writer.running = true;
        return true;
    }

    Process {
        id: writer
        property string pending: ""
        command: ["wl-copy", "--type", "text/plain;charset=utf-8"]
        onStarted: {
            write(pending);
            pending = "";
            stdinEnabled = false;
        }
    }

    // One JSON string per accepted copy; over 64 KiB is skipped, not truncated.
    readonly property string filter: [
        "import json, os, subprocess, sys",
        "data = sys.stdin.buffer.read(65537)",
        "if os.environ.get('CLIPBOARD_STATE') != 'data' or len(data) > 65536: sys.exit()",
        "types = subprocess.run(['wl-paste', '--list-types'], capture_output=True, timeout=2)",
        "if types.returncode or b'x-kde-passwordManagerHint' in types.stdout: sys.exit()",
        "try: print(json.dumps(data.decode('utf-8')), flush=True)",
        "except UnicodeDecodeError: pass"
    ].join("\n")

    Process {
        running: root.enabled && !root.paused
        command: ["wl-paste", "--type", "text", "--watch", "python3", "-I", "-c", root.filter]
        stdout: SplitParser {
            onRead: line => {
                try { root.add(JSON.parse(line)); } catch (e) {}
            }
        }
    }
}
