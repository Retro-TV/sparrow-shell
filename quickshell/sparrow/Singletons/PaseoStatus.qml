pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io

/**
 * Optional, disabled-by-default Paseo agent count badge backend.
 * Runs `scripts/paseo-status.py` at most once every 60 seconds with a hard
 * timeout. Strictly counts-only: never receives or exposes agent names,
 * workspace paths, IDs, or prompts, and performs zero agent-control actions.
 */
Singleton {
    id: root

    readonly property string helperPath: Quickshell.shellPath("scripts/paseo-status.py")

    /** Opt-in: bind to Flags.paseoEnabled once added by integrator. */
    property bool enabled: false
    /** Enforced floor: never poll more often than every 60 seconds. */
    property int pollIntervalMs: 60000
    property int timeoutSeconds: 5

    property bool available: false
    property bool ok: false
    property int running: 0
    property int waiting: 0
    property int idle: 0
    property string error: ""
    property double lastUpdated: 0

    readonly property int activeCount: running + waiting
    readonly property bool hasBadge: enabled && available && ok && activeCount > 0

    /** False until the first answer, so "not asked yet" differs from "failed". */
    property bool polled: false
    readonly property bool known: enabled && available && ok
    readonly property string summary: !known
        ? (polled ? "Paseo status unavailable" : "Checking Paseo…")
        : waiting + " waiting · " + running + " running · " + idle + " idle"
    readonly property string badgeLabel: !enabled ? ""
        : (known ? String(activeCount) : (polled ? "?" : "…"))

    /** Activity descriptor: present on the resting and hovered Pill while enabled. */
    readonly property var activityItem: enabled ? ({
        id: "paseo-status",
        glyph: "activity",
        label: badgeLabel,
        tone: known && waiting > 0 ? "accent" : (known && running > 0 ? "active" : "muted"),
        dim: !known || activeCount === 0,
        priority: hasBadge && waiting > 0 ? 50 : 25,
        action: "paseo.open",
        title: summary,
        hint: "Open agent counts",
        ambient: true,
        peek: true
    }) : null

    function resetState() {
        polled = false;
        ok = false;
        running = 0;
        waiting = 0;
        idle = 0;
        error = "";
    }

    onEnabledChanged: {
        if (enabled)
            refresh();
        else
            resetState();
    }

    function refresh() {
        if (!enabled || statusProc.running)
            return;
        var clamped = Math.max(1, Math.min(15, Math.round(timeoutSeconds)));
        statusProc.command = ["python3", helperPath, "--timeout", String(clamped)];
        statusProc.running = true;
    }

    /** Focus the Paseo desktop app using existing native Niri integration only. */
    function focusApp() {
        return Niri.focusApplicationWindow("paseo", "Paseo");
    }

    function applyPayload(text) {
        polled = true;
        var data;
        try {
            data = JSON.parse(text || "{}");
        } catch (err) {
            ok = false;
            running = 0;
            waiting = 0;
            idle = 0;
            error = "invalid_output";
            return;
        }
        available = !!(data && data.available);
        ok = !!(data && data.ok);
        running = Math.max(0, parseInt((data && data.running) || 0, 10) || 0);
        waiting = Math.max(0, parseInt((data && data.waiting) || 0, 10) || 0);
        idle = Math.max(0, parseInt((data && data.idle) || 0, 10) || 0);
        error = (data && data.error) ? String(data.error) : "";
        if (ok)
            lastUpdated = Date.now();
    }

    Process {
        id: statusProc
        running: false
        stdout: StdioCollector {
            onStreamFinished: root.applyPayload(this.text)
        }
    }

    Timer {
        interval: Math.max(60000, root.pollIntervalMs)
        running: root.enabled
        repeat: true
        onTriggered: root.refresh()
    }
}
