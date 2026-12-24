pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io

/**
 * Optional, disabled-by-default backend for the local Paseo daemon.
 * With the panel closed it polls counts only, at most once a minute. While a
 * panel is open it also reads agents, pending approvals and usage; opening a
 * panel on old quota asks the providers once, then every five minutes while
 * visible, with at least a minute between requests. Actions run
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
    readonly property int usageAutoIntervalMs: 300000
    property double usageAutoDueAt: 0
    property int usageRequestGeneration: 0
    // A detail poll begun before a newer usage result must not overwrite it.
    property int usageRevision: 0
    property int pollUsageRevision: 0
    /** Set by a closed-to-open change until the cached reading has arrived. */
    property bool usageCheckPending: false
    property alias usageRefreshing: usageProc.running
    property int openViewers: 0
    readonly property bool wantsDetail: enabled && !locked && viewers > 0

    property bool available: false
    property bool ok: false
    property int running: 0
    property int waiting: 0
    /** Jobs observed outside Paseo, already deduplicated by the helper. */
    property int nativeRunning: 0
    property int nativeWaiting: 0
    /** Display-only rows for native jobs; detail polls only, never openable. */
    property var nativeJobs: []
    property int nativeJobsOmitted: 0
    readonly property var nativeNames: ({ claude: "Claude Code", codex: "Codex", antigravity: "Antigravity" })
    // Catalog mirrors native-activity.py; synthetic tests enforce equality.
    readonly property var nativeModelCatalog: ({
      "codex": {
        "gpt-6.3-astra": "GPT-6.3 Astra",
        "gpt-6.2-astra": "GPT-6.2 Astra",
        "gpt-6.2-sol": "GPT-6.2 Sol",
        "gpt-6.1-terra": "GPT-6.1 Terra",
        "gpt-6.1-sol": "GPT-6.1 Sol",
        "gpt-6-astra": "GPT-6 Astra",
        "gpt-6-sol": "GPT-6 Sol",
        "gpt-6-luna": "GPT-6 Luna",
        "gpt-5.6-luna": "GPT-5.6 Luna"
      },
      "antigravity": {
        "gemini-4-neon": "Gemini 4 Neon",
        "gemini-4-neon-low": "Gemini 4 Neon (low)",
        "gemini-4-neon-medium": "Gemini 4 Neon (medium)",
        "gemini-4-neon-high": "Gemini 4 Neon (high)",
        "gemini-4-neon-xhigh": "Gemini 4 Neon (xhigh)",
        "gemini-4-carbon": "Gemini 4 Carbon",
        "gemini-4-carbon-low": "Gemini 4 Carbon (low)",
        "gemini-4-carbon-medium": "Gemini 4 Carbon (medium)",
        "gemini-4-carbon-high": "Gemini 4 Carbon (high)",
        "gemini-helium": "Gemini Helium",
        "gemini-helium-low": "Gemini Helium (low)",
        "gemini-helium-medium": "Gemini Helium (medium)",
        "gemini-helium-high": "Gemini Helium (high)",
        "gemini-helium-xhigh": "Gemini Helium (xhigh)",
        "gemini-4-hydrogen": "Gemini 4 Hydrogen",
        "gemini-4-hydrogen-low": "Gemini 4 Hydrogen (low)",
        "gemini-4-hydrogen-medium": "Gemini 4 Hydrogen (medium)",
        "gemini-4-hydrogen-high": "Gemini 4 Hydrogen (high)",
        "gemini-4-hydrogen-xhigh": "Gemini 4 Hydrogen (xhigh)",
        "gemini-pro-orchestrator-neon": "Gemini Pro Orchestrator Neon",
        "gemini-pro-orchestrator": "Gemini Pro Orchestrator",
        "claude-opus-5-5": "Claude Opus 5.5",
        "claude-opus-5-5-low": "Claude Opus 5.5 (low)",
        "claude-opus-5-5-medium": "Claude Opus 5.5 (medium)",
        "claude-opus-5-5-high": "Claude Opus 5.5 (high)",
        "claude-sonnet-5-5": "Claude Sonnet 5.5",
        "claude-sonnet-5-5-low": "Claude Sonnet 5.5 (low)",
        "claude-sonnet-5-5-medium": "Claude Sonnet 5.5 (medium)",
        "claude-sonnet-5-5-high": "Claude Sonnet 5.5 (high)",
        "gemini-3.6-flash-medium": "Gemini 3.6 Flash (medium)"
      }
    })
    property int idle: 0
    property int failed: 0
    property int unknown: 0
    property int localRunning: 0
    property int remoteRunning: 0
    property bool remotePartial: false
    /** Up to two {model, role, count} groups of running jobs; detail polls only. */
    property var activityJobs: []
    property int activityJobsOmitted: 0
    property bool activityDetailsPartial: false
    property bool ledgerPartial: false
    property bool nativeScopeLimited: false
    property bool nativeObservationIssue: false
    property var nativeCoverage: []
    property int remoteHosts: 0
    property bool partial: false
    readonly property string scopeLabel: partial ? "Partial coverage"
        : (remoteHosts > 0 ? "Local + " + remoteHosts + " remote" : "Local daemon only")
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

    property bool opening: false
    property string openError: ""
    signal chatOpened()

    /** The one approval being read: {serverId, agentId, requestId, model, phase, data, seen}. */
    property var review: null
    /** A decision is in flight; nothing else may be sent until its helper exits. */
    property bool responding: false
    property bool revalidating: false
    property int reviewSerial: 0

    property bool refreshQueued: false
    property int detailGeneration: 0
    property int pollGeneration: 0

    readonly property int activeCount: running + waiting + nativeRunning + nativeWaiting
    readonly property bool hasBadge: enabled && !locked && available && ok && activeCount > 0

    /** False until the first answer, so "not asked yet" differs from "failed". */
    property bool polled: false
    readonly property bool known: enabled && available && ok
    readonly property string summary: !known
        ? (polled ? "Paseo status unavailable" : "Checking Paseo…")
        : (waiting + nativeWaiting) + " waiting · " + (running + nativeRunning) + " running · "
            + idle + " local idle · " + scopeLabel
    readonly property string badgeLabel: !enabled ? ""
        : (known ? (partial ? (activeCount > 0 ? activeCount + "+?" : "?") : String(activeCount)) : (polled ? "?" : "…"))

    /** Activity descriptor: present on the resting and hovered Pill while enabled. */
    readonly property var activityItem: enabled && !locked ? ({
        id: "paseo-status",
        glyph: "activity",
        label: badgeLabel,
        tone: known && waiting + nativeWaiting > 0 ? "accent" : (known && running + nativeRunning > 0 ? "active" : "muted"),
        dim: !known || activeCount === 0,
        priority: hasBadge && waiting + nativeWaiting > 0 ? 50 : 25,
        action: "paseo.open",
        title: summary,
        hint: "Open agent panel",
        tooltip: false,
        ambient: true,
        peek: true
    }) : null

    function clearDetail() {
        detailed = false;
        host = "";
        agents = [];
        moreAgents = 0;
        activityJobs = [];
        activityJobsOmitted = 0;
        activityDetailsPartial = false;
        ledgerPartial = false;
        nativeScopeLimited = false;
        nativeObservationIssue = false;
        nativeCoverage = [];
        nativeJobs = [];
        nativeJobsOmitted = 0;
        permissions = [];
        morePermissions = 0;
        usageError = "";
        openError = "";
        endReview();
    }

    function resetState() {
        detailGeneration++;
        polled = false;
        ok = false;
        running = 0;
        waiting = 0;
        nativeRunning = 0;
        nativeWaiting = 0;
        idle = 0;
        failed = 0;
        unknown = 0;
        localRunning = 0;
        remoteRunning = 0;
        remotePartial = false;
        remoteHosts = 0;
        partial = false;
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
        if (wantsDetail) {
            usageCheckPending = true;
            usageAutoDueAt = Date.now() + usageAutoIntervalMs;
            refresh();
        } else {
            usageCheckPending = false;
            usageAutoDueAt = 0;
            if (usageProc.running)
                usageProc.running = false;
            clearDetail();
        }
    }

    function refresh() {
        if (!enabled || locked)
            return;
        if (statusProc.running) {
            refreshQueued = true;
            return;
        }
        const clamped = Math.max(1, Math.min(15, Math.round(timeoutSeconds)));
        const command = ["python3", helperPath, "snapshot", "--native", "--timeout", String(clamped)];
        if (wantsDetail)
            command.push("--detail");
        pollGeneration = detailGeneration;
        pollUsageRevision = usageRevision;
        statusProc.command = command;
        statusProc.running = true;
    }

    /** A failed or older reading never replaces a good one; it only marks it. */
    function mergeUsage(next, listFailed) {
        const merged = next.map(report => {
            const old = usage.find(r => r.source === report.source);
            if (!old || !(old.windows || []).length)
                return report;
            const oldTime = Date.parse(old.fetchedAt);
            const newTime = Date.parse(report.fetchedAt);
            if (Number.isFinite(oldTime) && Number.isFinite(newTime) && newTime < oldTime)
                return old;
            if (report.status !== "available" || !(report.windows || []).length)
                return Object.assign({}, old, { status: report.status === "available" ? "unknown" : report.status,
                    lastKnown: old.status === "available" || old.lastKnown === true });
            return Number.isFinite(oldTime) && !Number.isFinite(newTime) ? old : report;
        });
        // A partial/failed refresh should not discard a last-known provider.
        for (const old of usage) {
            if (!next.some(r => r.source === old.source))
                merged.push(Object.assign({}, old, { status: listFailed ? "error" : "unknown",
                    lastKnown: old.status === "available" || old.lastKnown === true }));
        }
        return merged;
    }

    function usageIsOld() {
        return usage.length === 0 || usage.some(r => r.status !== "available"
            || !(Date.now() - Date.parse(r.fetchedAt) <= usageCooldownMs));
    }

    function refreshUsage(now) {
        if (now === undefined)
            now = Date.now();
        if (!wantsDetail || usageProc.running || now - lastUsageRefresh < usageCooldownMs)
            return false;
        lastUsageRefresh = now;
        usageAutoDueAt = now + usageAutoIntervalMs;
        usageRequestGeneration = detailGeneration;
        usageProc.command = ["python3", helperPath, "usage", "--timeout", String(usageTimeoutSeconds)];
        usageProc.running = true;
        return true;
    }

    // Piggyback the existing detail timer. A single shared singleton owns the
    // cadence regardless of how many displays have a pinned panel.
    function refreshUsageDue(now) {
        if (!wantsDetail || usageAutoDueAt <= 0 || now < usageAutoDueAt)
            return false;
        return refreshUsage(now);
    }

    function applyUsage(text) {
        let data = null;
        try {
            data = JSON.parse(text);
        } catch (err) {}
        if (!wantsDetail)
            return;
        const good = !!(data && data.ok);
        usage = mergeUsage(good && Array.isArray(data.usage) ? data.usage : [], !good);
        usageRevision++;
    }

    /** One helper process per call, so a late reply can only reach its own callback. */
    function call(args, done) {
        const process = callComponent.createObject(root, {
            command: ["python3", helperPath].concat(args), done: done });
        process.running = true;
    }

    function parse(text) {
        try {
            return JSON.parse(text) || {};
        } catch (err) {
            return {};
        }
    }

    /** Open exactly this chat; the panel closes only once the helper confirms it. */
    function openAgent(serverId, agentId) {
        if (!wantsDetail || !ok || !detailed || opening || !serverId || !agentId)
            return false;
        const generation = detailGeneration;
        opening = true;
        openError = "";
        call(["open", "--server", serverId, "--agent", agentId], text => {
            opening = false;
            if (generation !== detailGeneration)
                return;
            if (parse(text).ok === true) {
                focusApp();
                chatOpened();
            } else {
                openError = "Couldn't open chat";
            }
        });
        return true;
    }

    function setReview(changes) {
        review = Object.assign({}, review, changes);
    }

    function endReview() {
        reviewSerial++;
        revalidating = false;
        review = null;
    }

    function reviewArgs(command, target, requestId) {
        const args = [command, "--server", target.serverId, "--agent", target.agentId];
        return requestId ? args.concat(["--request", requestId]) : args;
    }

    function startReview(serverId, agentId, model, requestId, seen) {
        if (!wantsDetail || !ok || !detailed || responding || !serverId || !agentId)
            return false;
        endReview();
        openError = "";
        const serial = reviewSerial;
        review = { serverId: serverId, agentId: agentId, model: model || "unknown",
            requestId: requestId || "", phase: "loading", data: null, seen: seen || [] };
        call(reviewArgs("review", review, requestId), text => {
            if (serial !== reviewSerial || !review)
                return;
            const data = parse(text);
            if (data.ok !== true || !data.requestId || (requestId && data.requestId !== requestId))
                setReview({ phase: "error", data: data.ok === true ? null : data });
            else
                setReview({ phase: "ready", requestId: data.requestId, data: data,
                    seen: review.seen.concat([data.requestId]) });
        });
        return true;
    }

    /** Runs on each poll: a request that moved on or expired loses its buttons. */
    function revalidate() {
        if (!review || review.phase !== "ready" || revalidating)
            return;
        const serial = reviewSerial;
        const old = review.data;
        revalidating = true;
        call(reviewArgs("review", review, old.requestId), text => {
            if (serial !== reviewSerial || !review)
                return;
            revalidating = false;
            if (review.phase !== "ready")
                return;
            const data = parse(text);
            if (data.ok !== true || data.requestId !== old.requestId || data.fingerprint !== old.fingerprint)
                setReview({ phase: "changed" });
            else if (JSON.stringify(data) !== JSON.stringify(old))
                setReview({ data: data });
        });
    }

    /** Sent once and never retried; an unclear outcome is only reported. */
    function respond(decision) {
        if (!wantsDetail || responding || !review || review.phase !== "ready")
            return false;
        const data = review.data;
        if (!data.fingerprint || (decision === "accept" ? data.canAccept !== true
                : decision !== "deny" || data.canDeny !== true))
            return false;
        const serial = reviewSerial;
        const args = reviewArgs("respond", review, data.requestId)
            .concat(["--fingerprint", data.fingerprint, "--decision", decision]);
        responding = true;
        setReview({ phase: "sending" });
        call(args, text => {
            responding = false;
            const sent = parse(text).ok === true;
            refresh();
            if (serial !== reviewSerial || !review)
                return;
            if (sent)
                endReview();
            else
                setReview({ phase: "unconfirmed" });
        });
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

    function checkReview() {
        if (!review || review.phase === "sending")
            return;
        const job = activityJobs.find(j => j.serverId === review.serverId && j.agentId === review.agentId);
        if (running + waiting === 0 || (job ? job.state !== "waiting"
                : activityJobsOmitted === 0 && !activityDetailsPartial))
            endReview();
        else
            revalidate();
    }

    function count(value) {
        return Math.max(0, parseInt(value || 0, 10) || 0);
    }

    function applyPayload(text, usageRevisionAtStart) {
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
        nativeRunning = ok ? count(data.activity?.nativeRunning) : 0;
        nativeWaiting = ok ? count(data.activity?.nativeWaiting) : 0;
        idle = count(data.idle);
        failed = count(data.failed);
        unknown = count(data.unknown);
        localRunning = count(data.localRunning ?? data.running);
        remoteRunning = count(data.remoteRunning);
        remotePartial = !!data.remotePartial;
        remoteHosts = count(data.remoteHosts);
        // A known active native job can be withheld when its Paseo identity
        // cannot be checked. Never display that lower bound as an exact count.
        partial = !!data.partial || count(data.activity?.nativeWithheld) > 0;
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
            const jobs = running + waiting > 0 && Array.isArray(data.activityJobs)
                ? data.activityJobs.filter(j => j && (j.state === "running" || j.state === "waiting")) : [];
            const listed = jobs.slice(0, 50).map(j => ({ model: String(j.model || "unknown"),
                role: String(j.role || ""), origin: j.origin === "remote" ? "remote" : "local", state: j.state,
                serverId: String(j.target?.serverId || ""), agentId: String(j.target?.agentId || "") }));
            // Unchanged rows keep their delegates, so focus and hover survive a poll.
            if (JSON.stringify(listed) !== JSON.stringify(activityJobs))
                activityJobs = listed;
            activityJobsOmitted = running + waiting > 0
                ? count(data.activityJobsOmitted) + Math.max(0, jobs.length - 50) : 0;
            const native = (Array.isArray(data.activity?.nativeJobs) ? data.activity.nativeJobs : [])
                .filter(j => j && nativeNames.hasOwnProperty(j.provider)
                    && (j.state === "running" || j.state === "waiting"));
            // Revalidate the provider-specific ID/label pair, not arbitrary alphanumeric text.
            const nativeLabel = j => {
                const catalog = nativeModelCatalog[j.provider];
                const id = j.modelId;
                return catalog && typeof id === "string"
                    && Object.prototype.hasOwnProperty.call(catalog, id)
                    && catalog[id] === j.modelLabel ? catalog[id] : nativeNames[j.provider];
            };
            const rows = native.slice(0, 50).map(j => ({ model: nativeLabel(j) + " (native)",
                role: "", origin: "local", state: j.state, serverId: "", agentId: "",
                device: ["Desktop", "Laptop"].indexOf(j.deviceLabel) >= 0 ? j.deviceLabel : "Local" }));
            if (JSON.stringify(rows) !== JSON.stringify(nativeJobs))
                nativeJobs = rows;
            nativeJobsOmitted = count(data.activity?.nativeJobsOmitted) + Math.max(0, native.length - 50);
            activityDetailsPartial = !!data.activityDetailsPartial || !!data.remotePartial
                || activityJobs.length + activityJobsOmitted !== running + waiting;
            ledgerPartial = activityDetailsPartial || !!data.activity?.nativePeerUnavailable
                || count(data.activity?.nativeWithheld) > 0
                || nativeJobs.length + nativeJobsOmitted !== nativeRunning + nativeWaiting;
            nativeScopeLimited = !!data.activity?.partial;
            const coverageReasons = {
                surfaces_unverified: "Other surfaces unverified",
                no_hook_data: "No hook observations",
                not_installed: "Source not installed",
                source_unavailable: "Source unavailable",
                stale_observation: "Observation stale",
                historical_stale_observation: "Historical stale observation",
                paseo_identity_unverified: "Paseo identity unverified",
                no_remote_feed: "No native feed"
            };
            const coverage = Array.isArray(data.activity?.coverage) ? data.activity.coverage : [];
            const coverageRows = coverage.slice(0, 18).filter(c => c
                && Object.prototype.hasOwnProperty.call(coverageReasons, c.reason)
                && Object.prototype.hasOwnProperty.call(nativeNames, c.provider));
            nativeObservationIssue = !!data.activity?.nativePeerUnavailable || coverageRows.some(c =>
                c.reason === "source_unavailable" || c.reason === "stale_observation");
            nativeCoverage = coverageRows.map(c => {
                const device = ["Desktop", "Laptop", "Remote"].includes(c.device) ? c.device : "This device";
                return device + " · " + nativeNames[c.provider] + ": " + coverageReasons[c.reason];
            });
            permissions = data.permissions || [];
            morePermissions = count(data.morePermissions);
            if (usageRevisionAtStart === undefined || usageRevisionAtStart === usageRevision) {
                usageError = data.usageError || "";
                usage = mergeUsage(Array.isArray(data.usage) ? data.usage : [], usageError !== "");
            }
            detailed = true;
            checkReview();
            if (usageCheckPending) {
                usageCheckPending = false;
                if (usageIsOld())
                    refreshUsage();
            }
        }
    }

    Process {
        id: statusProc
        running: false
        stdout: StdioCollector {
            onStreamFinished: if (root.enabled && !root.locked && root.pollGeneration === root.detailGeneration)
                root.applyPayload(this.text, root.pollUsageRevision)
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
            onStreamFinished: if (root.usageRequestGeneration === root.detailGeneration) root.applyUsage(this.text)
        }
    }

    Component {
        id: callComponent

        Process {
            id: process
            property var done
            property bool finished: false
            function finish() {
                if (finished)
                    return;
                finished = true;
                done(collector.text);
                destroy();
            }
            stdout: StdioCollector {
                id: collector
                onStreamFinished: process.finish()
            }
            // Also covers a helper that never started.
            onRunningChanged: if (!running) Qt.callLater(() => { if (process) process.finish(); })
        }
    }

    Timer {
        interval: root.wantsDetail ? Math.max(5000, root.detailIntervalMs)
            : Math.max(60000, root.pollIntervalMs)
        running: root.enabled && !root.locked
        repeat: true
        onTriggered: {
            root.refresh();
            root.refreshUsageDue(Date.now());
        }
    }
}
