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
    // Automatic connection notifications never acquire a modal backdrop.
    // Only the user's USB chip or next-volume click opens the interactive card.
    property bool interactiveOpen: false
    property bool busy: false
    property string lastError: ""
    property bool listFailed: false
    property string discoveryError: ""
    property bool refreshPending: false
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
    readonly property int detectedCount: drives.length
    readonly property bool hasDrives: detectedCount > 0
    readonly property string detectionSummary: !initialized ? "Checking…"
        : (detectedCount === 0 ? "None detected" : detectedCount + (detectedCount === 1 ? " volume · " : " volumes · ") + mountedCount + " mounted")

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

    /** Optional Activity.qml registration descriptor (zero idle chrome when disconnected). */
    readonly property var activityItem: hasDrives ? ({
        id: "removable-media",
        glyph: "usb",
        label: "USB",
        tone: busy ? "danger" : "muted",
        priority: 35,
        action: "storage.open",
        title: detectedCount + " removable " + (detectedCount === 1 ? "volume" : "volumes") + " · " + mountedCount + " mounted",
        hint: "View removable media",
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

    function refresh(queueIfRunning) {
        if (!listProc.running)
            listProc.running = true;
        else if (queueIfRunning)
            refreshPending = true;
    }

    /** Each explicit click can navigate to a mounted or unmounted volume. */
    function showNext() {
        if (!hasDrives || actionRunning)
            return;
        var at = drives.findIndex(function(d) { return d && d.id === activeDriveId; });
        if (at < 0 || toastVisible)
            activeDriveId = drives[(at + 1) % detectedCount].id;
        clearError();
        interactiveOpen = true;
        toastVisible = true;
    }

    function dismissToast() {
        interactiveOpen = false;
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

    function unmountDrive(driveId) {
        return _runAction("unmount", driveId);
    }

    function mountDrive(driveId) {
        return _runAction("mount", driveId);
    }

    function applyListFailure(error, unsupported) {
        listFailed = true;
        if (unsupported)
            available = false;
        discoveryError = error;
        drives = [];
        activeDriveId = "";
        dismissToast();
    }

    function applyListPayload(text) {
        var data;
        try {
            data = JSON.parse(text || "{}");
        } catch (err) {
            applyListFailure("invalid_output", false);
            return;
        }
        if (!data || data.ok !== true) {
            applyListFailure((data && data.error) ? String(data.error) : "list_failed",
                !!(data && data.error === "gio_unavailable"));
            return;
        }
        available = true;
        if (listFailed) {
            listFailed = false;
            discoveryError = "";
            // The previous scan was unknown. Do not replay connection popups.
            initialized = false;
        }
        var nextDrives = Array.isArray(data.drives) ? data.drives : [];
        var nextMounted = ({});
        var newlyMounted = "";
        var newlyDetected = "";
        var previousIds = ({});
        for (var j = 0; j < drives.length; j++)
            if (drives[j] && drives[j].id)
                previousIds[drives[j].id] = true;
        for (var i = 0; i < nextDrives.length; i++) {
            var d = nextDrives[i];
            if (d && d.id && initialized && !previousIds[d.id] && !newlyDetected)
                newlyDetected = d.id;
            if (d && d.mounted && d.id) {
                nextMounted[d.id] = true;
                if (initialized && !knownMountedIds[d.id] && !newlyMounted)
                    newlyMounted = d.id;
            }
        }
        drives = nextDrives;
        knownMountedIds = nextMounted;
        var selectedStillPresent = nextDrives.some(function(d) { return d && d.id === activeDriveId; });
        if (!initialized) {
            initialized = true;
        } else if (interactiveOpen && selectedStillPresent) {
            // Do not jump the user's selected volume or change the action
            // under their pointer when another volume is connected/mounted.
        } else if (!actionRunning && !lastError && (newlyMounted.length > 0 || newlyDetected.length > 0)) {
            interactiveOpen = false;
            activeDriveId = newlyMounted || newlyDetected;
            toastVisible = true;
        } else if (activeDriveId.length > 0 && !selectedStillPresent) {
            dismissToast();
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
            if (data.action === "eject" || data.action === "unmount") {
                dismissToast();
                if (data.id === activeDriveId)
                    activeDriveId = "";
            }
            refresh(true);
            return;
        }
        busy = !!(data && data.busy);
        lastError = (data && data.error)
            ? String(data.error)
            : (busy ? "Drive in use — finish file transfer" : "Drive action failed");
        if (data && data.refresh === true)
            refresh(true);
        if (busy && data && data.id) {
            activeDriveId = String(data.id);
            toastVisible = true;
        }
    }

    Process {
        id: listProc
        objectName: "removableListProcess"
        onRunningChanged: {
            if (!running && root.refreshPending) {
                root.refreshPending = false;
                Qt.callLater(() => root.refresh(true));
            }
        }
        command: ["python3", root.helperPath, "list"]
        running: false
        stdout: StdioCollector {
            onStreamFinished: root.applyListPayload(this.text)
        }
    }

    Process {
        id: actionProc
        objectName: "removableActionProcess"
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
