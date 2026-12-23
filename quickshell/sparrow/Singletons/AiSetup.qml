pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io

/**
 * State for the optional AI setup wizard. Its own file records which wizard
 * version was offered and dismissed, plus the page and choices. Detection is
 * read-only and runs only when asked. Nothing here enables the Paseo badge,
 * installs, signs in or opens an app by itself.
 */
Singleton {
    id: root

    /** Raise only when the wizard changes enough to be worth offering again. */
    readonly property int version: 1
    property bool stateReady: false
    readonly property bool autoPending: stateReady && adapter.seenVersion < version
        && adapter.dismissedVersion < version

    readonly property alias page: adapter.page
    readonly property alias skipped: adapter.skipped
    readonly property alias seenVersion: adapter.seenVersion
    readonly property alias dismissedVersion: adapter.dismissedVersion

    /** Last detection result; null until the first check answers. */
    property var report: null
    property bool failed: false
    readonly property bool checking: detectProc.running
    /** "" | "checking" | a short result line. */
    property string quota: ""

    function claimAutoShow() {
        if (!autoPending)
            return false;
        adapter.seenVersion = version;
        file.writeAdapter();
        return true;
    }

    function dismiss() {
        if (!stateReady)
            return;
        adapter.seenVersion = version;
        adapter.dismissedVersion = version;
        file.writeAdapter();
    }

    function setPage(index) {
        adapter.page = Math.max(0, Math.min(4, index));
        file.writeAdapter();
    }

    function isSkipped(id) {
        return adapter.skipped.indexOf(id) >= 0;
    }

    function toggleSkipped(id) {
        adapter.skipped = isSkipped(id) ? adapter.skipped.filter(x => x !== id)
            : adapter.skipped.concat([id]);
        file.writeAdapter();
    }

    function check() {
        if (detectProc.running)
            return;
        failed = false;
        detectProc.running = true;
    }

    function applyReport(text) {
        let data = null;
        try {
            data = JSON.parse(text);
        } catch (err) {}
        failed = !data || !data.paseo;
        if (!failed)
            report = data;
    }

    /** One explicit account-quota read through Paseo. No model is run. */
    function checkQuota() {
        if (quotaProc.running)
            return;
        quota = "checking";
        quotaProc.running = true;
    }

    function applyQuota(text) {
        let data = null;
        try {
            data = JSON.parse(text);
        } catch (err) {}
        if (!data || !data.ok) {
            quota = "No answer from Paseo. Start it, then retry.";
            return;
        }
        const live = (data.usage || []).filter(r => r.status === "available").map(r => r.source);
        quota = live.length ? "Reporting: " + live.join(", ") : "No provider reports quota yet.";
    }

    /** Explicit click only: focus the running app, else its desktop entry. */
    function openPaseo() {
        if (Niri.focusApplicationWindow("paseo", "Paseo"))
            return;
        const entry = DesktopEntries.heuristicLookup("paseo");
        if (entry)
            entry.execute();
    }

    Process {
        id: detectProc
        command: ["python3", Quickshell.shellPath("scripts/ai-setup.py")]
        stdout: StdioCollector {
            onStreamFinished: root.applyReport(this.text)
        }
    }

    Process {
        id: quotaProc
        command: ["python3", Quickshell.shellPath("scripts/paseo-status.py"), "usage", "--timeout", "30"]
        stdout: StdioCollector {
            onStreamFinished: root.applyQuota(this.text)
        }
    }

    FileView {
        id: file
        path: (Quickshell.env("XDG_STATE_HOME") || (Quickshell.env("HOME") + "/.local/state"))
            + "/sparrow-shell/ai-setup.json"
        blockLoading: true
        printErrors: false
        onLoaded: root.stateReady = true
        onLoadFailed: function(error) {
            if (error === FileViewError.FileNotFound)
                root.stateReady = true;
        }

        JsonAdapter {
            id: adapter
            property int seenVersion: 0
            property int dismissedVersion: 0
            property int page: 0
            property var skipped: []
        }
    }
}
