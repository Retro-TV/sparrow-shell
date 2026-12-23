pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io

/**
 * Optional, disabled-by-default backend for the local Paseo daemon.
 * With the panel closed it polls counts only, at most once a minute. While a
 * panel is open it also reads agents, pending approvals and usage; opening a
 * panel on old quota asks the providers once, at most once a minute. Actions run
 * only on an explicit click. Nothing is read in detail, kept or
 * controllable while the session is locked.
 */
Singleton {
    id: root

    readonly property string helperPath: Quickshell.shellPath("scripts/paseo-status.py")

    /** Opt-in: bound to Flags.paseoEnabled. */
    property bool enabled: false
    property bool locked: false
    /** Number of open panels; each one holds a reference. */
    property int viewers: 0
    /** Enforced floor for background polling: never more often than 60 seconds. */
    property int pollIntervalMs: 60000
    property int detailIntervalMs: 10000
    property int timeoutSeconds: 5
    /** Minimum gap between forced quota reads, and the age that warrants one. */
    property int usageCooldownMs: 60000
    property int usageTimeoutSeconds: 30
    property double lastUsageRefresh: 0
    /** Set by a closed-to-open change until the cached reading has arrived. */
    property bool usageCheckPending: false
    property alias usageRefreshing: usageProc.running
    property int openViewers: 0
    readonly property bool wantsDetail: enabled && !locked && viewers > 0

    property bool available: false
    property bool ok: false
    property int running: 0
    property int waiting: 0
    property int idle: 0
    property int failed: 0
    property int unknown: 0
    property string error: ""
    property string permitsError: ""
    property double lastUpdated: 0

    property bool detailed: false
    property string host: ""
    property var agents: []
    property int moreAgents: 0
    property var permissions: []
    property int morePermissions: 0
    property var usage: []
    property string usageError: ""

    property string actionError: ""
    readonly property bool acting: actionProc.running
    property bool refreshQueued: false
    property int detailGeneration: 0
    property int pollGeneration: 0

    readonly property int activeCount: running + waiting
    readonly property bool hasBadge: enabled && !locked && available && ok && activeCount > 0

    /** False until the first answer, so "not asked yet" differs from "failed". */
    property bool polled: false
    readonly property bool known: enabled && available && ok
    readonly property string summary: !known
        ? (polled ? "Paseo status unavailable" : "Checking Paseo…")
        : waiting + " waiting · " + running + " running · " + idle + " idle"
    readonly property string badgeLabel: !enabled ? ""
        : (known ? String(activeCount) : (polled ? "?" : "…"))

    /** Activity descriptor: present on the resting and hovered Pill while enabled. */
    readonly property var activityItem: enabled && !locked ? ({
        id: "paseo-status",
        glyph: "activity",
        label: badgeLabel,
        tone: known && waiting > 0 ? "accent" : (known && running > 0 ? "active" : "muted"),
        dim: !known || activeCount === 0,
        priority: hasBadge && waiting > 0 ? 50 : 25,
        action: "paseo.open",
        title: summary,
        hint: "Open agent panel",
        ambient: true,
        peek: true
    }) : null

    function clearDetail() {
        detailed = false;
        host = "";
        agents = [];
        moreAgents = 0;
        permissions = [];
        morePermissions = 0;
        usageError = "";
        actionError = "";
    }

    function resetState() {
        detailGeneration++;
        polled = false;
        ok = false;
        running = 0;
        waiting = 0;
        idle = 0;
        failed = 0;
        unknown = 0;
        error = "";
        permitsError = "";
        usage = [];
        usageCheckPending = false;
        clearDetail();
    }

    onEnabledChanged: {
        if (enabled)
            refresh();
        else
            resetState();
    }

    onLockedChanged: {
        if (locked)
            resetState();
        else
            refresh();
    }

    // Shared across displays: only the first panel to open counts.
    onViewersChanged: {
        if (viewers <= 0)
            usageCheckPending = false;
        else if (openViewers <= 0)
            usageCheckPending = enabled && !locked;
        openViewers = viewers;
    }

    onWantsDetailChanged: {
        detailGeneration++;
        if (wantsDetail)
            refresh();
        else
            clearDetail();
    }

    function refresh() {
        if (!enabled || locked)
            return;
        if (statusProc.running) {
            refreshQueued = true;
            return;
        }
        const clamped = Math.max(1, Math.min(15, Math.round(timeoutSeconds)));
        const command = ["python3", helperPath, "snapshot", "--timeout", String(clamped)];
        if (wantsDetail)
            command.push("--detail");
        pollGeneration = detailGeneration;
        statusProc.command = command;
        statusProc.running = true;
    }

    /** A failed or older reading never replaces a good one; it only marks it. */
    function mergeUsage(next, listFailed) {
        if (listFailed && next.length === 0)
            return usage.map(r => Object.assign({}, r, { status: "error" }));
        return next.map(report => {
            const old = usage.find(r => r.source === report.source);
            if (!old || !(old.windows || []).length)
                return report;
            if (!(report.windows || []).length)
                return Object.assign({}, old, { status: report.status });
            return Date.parse(report.fetchedAt) < Date.parse(old.fetchedAt) ? old : report;
        });
    }

    function usageIsOld() {
        return usage.length === 0 || usage.some(r => r.status !== "available"
            || !(Date.now() - Date.parse(r.fetchedAt) <= usageCooldownMs));
    }

    function refreshUsage() {
        if (!wantsDetail || usageProc.running || Date.now() - lastUsageRefresh < usageCooldownMs)
            return false;
        lastUsageRefresh = Date.now();
        usageProc.command = ["python3", helperPath, "usage", "--timeout", String(usageTimeoutSeconds)];
        usageProc.running = true;
        return true;
    }

    function applyUsage(text) {
        let data = null;
        try {
            data = JSON.parse(text);
        } catch (err) {}
        if (!wantsDetail)
            return;
        const good = !!(data && data.ok);
        usage = mergeUsage(good ? (data.usage || []) : [], !good);
    }

    function openAgent(agentId) {
        if (!wantsDetail || !ok || !detailed || actionProc.running || !agentId)
            return false;
        const command = ["python3", helperPath, "open", "--agent", agentId];
        actionError = "";
        actionProc.command = command;
        actionProc.running = true;
        return true;
    }

    /** Focus the Paseo desktop app using existing native Niri integration only. */
    function focusApp() {
        return enabled && !locked && Niri.focusApplicationWindow("paseo", "Paseo");
    }

    /** Focus the running app, or start it from its installed desktop entry. */
    function openApp() {
        if (!enabled || locked || focusApp())
            return;
        const entry = DesktopEntries.heuristicLookup("paseo");
        if (entry)
            entry.execute();
    }

    function count(value) {
        return Math.max(0, parseInt(value || 0, 10) || 0);
    }

    function applyPayload(text) {
        polled = true;
        let data = null;
        try {
            data = JSON.parse(text);
        } catch (err) {}
        if (!data) {
            data = { available: available, error: "invalid_output" };
        }
        available = !!data.available;
        ok = !!data.ok;
        running = count(data.running);
        waiting = count(data.waiting);
        idle = count(data.idle);
        failed = count(data.failed);
        unknown = count(data.unknown);
        error = data.error ? String(data.error) : "";
        permitsError = data.permitsError ? String(data.permitsError) : "";
        if (ok)
            lastUpdated = Date.now();
        // Never leave stale rows or controls behind a failed poll.
        if (!ok)
            clearDetail();
        else if (data.detail && wantsDetail) {
            host = data.host || "";
            agents = data.agents || [];
            moreAgents = count(data.moreAgents);
            permissions = data.permissions || [];
            morePermissions = count(data.morePermissions);
            usageError = data.usageError || "";
            usage = mergeUsage(data.usage || [], usageError !== "");
            detailed = true;
            if (usageCheckPending) {
                usageCheckPending = false;
                if (usageIsOld())
                    refreshUsage();
            }
        }
    }

    function applyAction(text) {
        let data = null;
        try {
            data = JSON.parse(text);
        } catch (err) {}
        if (wantsDetail)
            actionError = data && data.ok ? "" : ((data && data.error) || "unconfirmed");
        refresh();
    }

    Process {
        id: statusProc
        running: false
        stdout: StdioCollector {
            onStreamFinished: if (root.enabled && !root.locked && root.pollGeneration === root.detailGeneration) root.applyPayload(this.text)
        }
        onRunningChanged: if (!running && root.refreshQueued) {
            root.refreshQueued = false;
            Qt.callLater(root.refresh);
        }
    }

    Process {
        id: usageProc
        running: false
        stdout: StdioCollector {
            onStreamFinished: root.applyUsage(this.text)
        }
    }

    Process {
        id: actionProc
        running: false
        stdout: StdioCollector {
            onStreamFinished: root.applyAction(this.text)
        }
    }

    Timer {
        interval: root.wantsDetail ? Math.max(5000, root.detailIntervalMs)
            : Math.max(60000, root.pollIntervalMs)
        running: root.enabled && !root.locked
        repeat: true
        onTriggered: root.refresh()
    }
}
