pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io

/**
 * External removable USB/media owner for Sparrow Shell.
 * Delegates discovery and safe non-forced mount/open/eject to
 * `scripts/removable-media.py` (Gio VolumeMonitor / gvfs / udisks2).
 * Never forces unmount or eject and never touches internal disks.
 */
Singleton {
    id: root

    readonly property string helperPath: Quickshell.shellPath("scripts/removable-media.py")

    property bool monitoring: true
    property int pollIntervalMs: 15000
    property bool available: true
    property bool initialized: false
    property var drives: []
    property var knownMountedIds: ({})
    property string activeDriveId: ""
    property bool toastVisible: false
    property bool busy: false
    property string lastError: ""
    property string lastAction: ""
    property bool actionRunning: false

    readonly property int mountedCount: {
        var n = 0;
        for (var i = 0; i < drives.length; i++) {
            if (drives[i] && drives[i].mounted)
                n++;
        }
        return n;
    }
    readonly property bool hasDrives: drives.length > 0

    readonly property var activeDrive: {
        for (var i = 0; i < drives.length; i++) {
            if (drives[i] && drives[i].id === activeDriveId)
                return drives[i];
        }
        for (var j = 0; j < drives.length; j++) {
            if (drives[j] && drives[j].mounted)
                return drives[j];
        }
        return drives.length > 0 ? drives[0] : null;
    }

    /** Optional Activity.qml registration descriptor (zero idle chrome when unmounted). */
    readonly property var activityItem: mountedCount > 0 ? ({
        id: "removable-media",
        glyph: "usb",
        label: mountedCount === 1 ? "USB" : (mountedCount + " USB"),
        tone: busy ? "danger" : "muted",
        priority: 35,
        action: "storage.open",
        title: mountedCount === 1 ? "Removable drive mounted" : (mountedCount + " removable drives mounted"),
        hint: "Open or safely eject",
        ambient: false,
        peek: true
    }) : null

    function formatBytes(bytes) {
        var b = Number(bytes) || 0;
        if (b <= 0)
            return "";
        var units = ["B", "KB", "MB", "GB", "TB"];
        var idx = 0;
        while (b >= 1024 && idx < units.length - 1) {
            b /= 1024;
            idx++;
        }
        var digits = idx >= 3 ? 1 : 0;
        return b.toFixed(digits) + " " + units[idx];
    }

    function spaceSummary(drive) {
        if (!drive || !drive.mounted)
            return "Not mounted";
        var total = formatBytes(drive.totalBytes);
        var free = formatBytes(drive.freeBytes);
        if (free && total)
            return free + " free of " + total;
        if (total)
            return total;
        return "Mounted";
    }

    function refresh() {
        if (!listProc.running)
            listProc.running = true;
    }

    /** Bring the card up; each further call moves on to the next mounted drive. */
    function showNext() {
        var mounted = drives.filter(function(d) { return d && d.mounted; });
        if (!mounted.length)
            return;
        var at = mounted.findIndex(function(d) { return d.id === activeDriveId; });
        if (at < 0 || toastVisible)
            activeDriveId = mounted[(at + 1) % mounted.length].id;
        clearError();
        toastVisible = true;
    }

    function dismissToast() {
        toastVisible = false;
    }

    function clearError() {
        lastError = "";
        busy = false;
    }

    function _runAction(actionName, driveId) {
        if (!driveId || actionProc.running)
            return false;
        lastAction = actionName;
        lastError = "";
        busy = false;
        actionRunning = true;
        actionProc.command = ["python3", helperPath, actionName, "--id", String(driveId)];
        actionProc.running = true;
        return true;
    }

    function openDrive(driveId) {
        return _runAction("open", driveId);
    }

    function ejectDrive(driveId) {
        return _runAction("eject", driveId);
    }

    function mountDrive(driveId) {
        return _runAction("mount", driveId);
    }

    function applyListPayload(text) {
        var data;
        try {
            data = JSON.parse(text || "{}");
        } catch (err) {
            lastError = "invalid_output";
            return;
        }
        if (!data || data.ok !== true) {
            if (data && data.error === "gio_unavailable")
                available = false;
            lastError = (data && data.error) ? String(data.error) : "list_failed";
            drives = [];
            return;
        }
        available = true;
        var nextDrives = Array.isArray(data.drives) ? data.drives : [];
        var nextMounted = ({});
        var newlyMounted = "";
        for (var i = 0; i < nextDrives.length; i++) {
            var d = nextDrives[i];
            if (d && d.mounted && d.id) {
                nextMounted[d.id] = true;
                if (initialized && !knownMountedIds[d.id] && !newlyMounted)
                    newlyMounted = d.id;
            }
        }
        drives = nextDrives;
        knownMountedIds = nextMounted;
        if (!initialized) {
            initialized = true;
        } else if (newlyMounted.length > 0) {
            activeDriveId = newlyMounted;
            busy = false;
            lastError = "";
            toastVisible = true;
        } else if (activeDriveId.length > 0 && !nextMounted[activeDriveId]) {
            toastVisible = false;
            activeDriveId = "";
        }
    }

    function applyActionPayload(text) {
        actionRunning = false;
        var data;
        try {
            data = JSON.parse(text || "{}");
        } catch (err) {
            busy = false;
            lastError = "Action returned invalid output";
            return;
        }
        if (data && data.ok === true) {
            busy = false;
            lastError = "";
            if (data.action === "eject") {
                toastVisible = false;
                if (data.id === activeDriveId)
                    activeDriveId = "";
            }
            refresh();
            return;
        }
        busy = !!(data && data.busy);
        lastError = (data && data.error)
            ? String(data.error)
            : (busy ? "Drive in use — finish file transfer" : "Drive action failed");
        if (busy && data && data.id) {
            activeDriveId = String(data.id);
            toastVisible = true;
        }
    }

    Process {
        id: listProc
        command: ["python3", root.helperPath, "list"]
        running: false
        stdout: StdioCollector {
            onStreamFinished: root.applyListPayload(this.text)
        }
    }

    Process {
        id: actionProc
        running: false
        stdout: StdioCollector {
            onStreamFinished: root.applyActionPayload(this.text)
        }
    }

    Timer {
        interval: Math.max(5000, root.pollIntervalMs)
        running: root.monitoring && root.available
        repeat: true
        onTriggered: root.refresh()
    }

    Component.onCompleted: {
        if (monitoring)
            refresh();
    }
}
