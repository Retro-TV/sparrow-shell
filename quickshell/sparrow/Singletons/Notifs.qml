pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Services.Notifications
import "../lib/notif-route.js" as Route

/**
 * Sole notification server. Owns lifetime, which output draws each toast, and
 * the unread/missed accounting. History and flags live in memory only:
 * notification text is never written to disk.
 */
Singleton {
    id: root

    property var arrivalMs: ({})
    /** {id: {seen, presented, acknowledged}} for notifications still tracked. */
    property var flagsById: ({})
    /** Toasts in flight: {id, critical, output, n, arrivedAt}. */
    property var popups: []
    /** Published by shell.qml: {name, number, presentable, busy} per output. */
    property var outputs: []
    property string focusedOutput: ""
    property bool inboxOpen: false
    property int tick: 0
    property var expandedApps: ({})
    property var history: []
    property var userDismissed: ({})
    property var expireAt: ({})
    property var hookedIds: ({})

    readonly property double nextExpiry: {
        var next = 0;
        var deadlines = expireAt;
        for (var id in deadlines) {
            var deadline = deadlines[id];
            if (deadline > 0 && (!next || deadline < next))
                next = deadline;
        }
        return next;
    }

    property var snoozed: []
    property int snoozeSerial: 0
    signal captureNotice(string path)
    signal recapRequested(int count)

    readonly property double nextWake: snoozed.reduce(
        (next, entry) => next === 0 ? entry.until : Math.min(next, entry.until), 0)

    function isSnoozed(id) {
        return snoozed.some(entry => entry.liveId === id);
    }

    function snooze(n, minutes) {
        if (!n || n.transient || isSnoozed(n.id) || snoozed.length >= 24
                || (minutes !== 15 && minutes !== 60))
            return false;
        const live = tracked.some(item => item === n);
        if (!live && !history.includes(n))
            return false;
        const id = "snoozed-" + (++snoozeSerial);
        const snapshot = { id: id, app: n.appName || n.app || "System",
            summary: String(n.summary || "").slice(0, 256),
            body: String(n.body || "").slice(0, 2048), urgency: n.urgency };
        snoozed = snoozed.concat([{ id: id, liveId: live ? n.id : null,
            until: Date.now() + minutes * 60000, snapshot: snapshot }]);
        if (live)
            removePopup(n);
        else
            history = history.filter(item => item !== n);
        return true;
    }

    function wake(id) {
        const entry = snoozed.find(item => item.id === id);
        if (!entry)
            return;
        snoozed = snoozed.filter(item => item.id !== id);
        const live = tracked.find(item => item.id === entry.liveId);
        if (live) {
            offer(live);
        } else {
            history = [Object.assign({}, entry.snapshot, {ts: Date.now(),
                seen: inboxOpen, presented: inboxOpen, acknowledged: false})]
                .concat(history).slice(0, 50);
        }
    }

    Timer {
        interval: Math.max(1, root.nextWake - Date.now())
        running: root.nextWake > 0
        repeat: false
        onTriggered: {
            const now = Date.now();
            root.snoozed.filter(item => item.until <= now).forEach(item => root.wake(item.id));
            if (root.nextWake > 0)
                restart();
        }
    }

    readonly property var tracked: server.trackedNotifications.values
    readonly property var inboxTracked: tracked.filter(item => !isSnoozed(item.id))
    readonly property int count: inboxTracked.length + history.length

    readonly property int unread: {
        var u = 0;
        for (var i = 0; i < inboxTracked.length; i++)
            if (!(flagsById[inboxTracked[i].id] || {}).seen) u++;
        for (var j = 0; j < history.length; j++)
            if (!history[j].seen) u++;
        return u;
    }

    readonly property int missedCount: {
        var m = 0;
        for (var i = 0; i < inboxTracked.length; i++)
            if (liveMissed(inboxTracked[i].id)) m++;
        for (var j = 0; j < history.length; j++)
            if (Route.isMissed(history[j], false)) m++;
        return m;
    }

    function liveMissed(id) {
        var routed = popups.some(function(p) { return p.id === id && p.output !== ""; });
        return Route.isMissed(flagsById[id] || {}, routed);
    }

    readonly property var groups: {
        var map = {};
        var order = [];
        for (var i = 0; i < inboxTracked.length; i++) {
            var n = inboxTracked[i];
            var app = (n.appName && n.appName.length) ? n.appName : "System";
            if (map[app] === undefined) { map[app] = []; order.push(app); }
            map[app].push({ live: true, n: n, t: arrivalMs[n.id] || 0, missed: liveMissed(n.id) });
        }
        for (var j = 0; j < history.length; j++) {
            var h = history[j];
            if (map[h.app] === undefined) { map[h.app] = []; order.push(h.app); }
            map[h.app].push({ live: false, n: h, t: h.ts || 0, missed: Route.isMissed(h, false) });
        }
        function coalesce(list, it) {
            var last = list.length > 0 ? list[list.length - 1] : null;
            if (last && last.n.summary === it.n.summary && last.n.body === it.n.body) {
                last.count++;
                last.missed = last.missed || it.missed;
                last.items.push(it.n);
            } else {
                list.push({ live: it.live, n: it.n, count: 1, items: [it.n], missed: it.missed });
            }
        }
        var gs = order.map(function(app) {
            var items = map[app];
            items.sort(function(a, b) { return b.t - a.t; });
            var criticals = [];
            var entries = [];
            for (var k = 0; k < items.length; k++)
                coalesce(items[k].n.urgency === NotificationUrgency.Critical ? criticals : entries, items[k]);
            var preview = items.find(function(it) { return it.n.urgency !== NotificationUrgency.Critical; });
            return {
                app: app,
                count: items.length,
                missed: items.filter(function(it) { return it.missed; }).length,
                t: items[0].t,
                newest: items[0].n,
                preview: preview ? preview.n : items[0].n,
                criticals: criticals,
                entries: entries
            };
        });
        gs.sort(function(a, b) { return b.t - a.t; });
        return gs;
    }

    property int previousMissedRecap: 0
    onMissedCountChanged: previousMissedRecap = Math.min(previousMissedRecap, missedCount)

    function setOutputs(list, focused) {
        const uncovered = list.some(output => output.presentable && !output.busy
            && root.outputs.some(old => old.name === output.name && (!old.presentable || old.busy)));
        root.outputs = list;
        root.focusedOutput = focused;
        root.popups = Route.retarget(root.popups, list, focused);
        if (uncovered && !root.inboxOpen && !root.quiet && root.missedCount > previousMissedRecap) {
            previousMissedRecap = root.missedCount;
            root.recapRequested(root.missedCount);
        }
    }

    function popupFor(output) {
        var entry = Route.popupFor(root.popups, output);
        return entry ? entry.n : null;
    }

    function popupCount(output) {
        return Route.forOutput(root.popups, output).length;
    }

    function setFlags(ids, patch) {
        var next = Object.assign({}, root.flagsById);
        var changed = false;
        ids.forEach(function(id) {
            var current = next[id] || {};
            if (Object.keys(patch).every(function(k) { return current[k] === patch[k]; }))
                return;
            next[id] = Object.assign({}, current, patch);
            changed = true;
        });
        if (changed)
            root.flagsById = next;
    }

    /** The toast for `n` is on screen. */
    function markPresented(n) {
        if (n) setFlags([n.id], { presented: true });
    }

    /** The user dismissed or opened this toast, so they have seen it. */
    function dismissPopup(n) {
        if (!n) return;
        setFlags([n.id], { seen: true, presented: true });
        removePopup(n);
    }

    /**
     * The inbox shows everything, so opening it retires the toasts. Closing it
     * acknowledges whatever was still marked missed.
     */
    onInboxOpenChanged: {
        if (inboxOpen) {
            setFlags(popups.map(function(p) { return p.id; }), { seen: true });
            root.popups = [];
        } else {
            clearMissed();
        }
    }

    function iconFor(n) {
        if (!n) return "";
        var img = n.image || "";
        var names = [];
        if (img.indexOf("image://icon/") === 0) {
            names.push(img.substring(13));
        } else if (img.length && !/\.svg$/i.test(img)) {
            return img;
        }
        names.push(n.appIcon, n.desktopEntry, (n.appName || n.app || "").toLowerCase());
        for (var i = 0; i < names.length; i++) {
            var nm = names[i];
            if (!nm || !nm.length) continue;
            if (nm.indexOf("/") === 0 || nm.indexOf("file://") === 0) return nm;
            var p = Quickshell.iconPath(nm, true);
            if (p.length) return p;
        }
        return "";
    }

    function dismissEntry(e) {
        if (!e || !e.items) return;
        var d = Object.assign({}, userDismissed);
        var gone = {};
        var live = [];
        for (var i = 0; i < e.items.length; i++) {
            var n = e.items[i];
            if (typeof n.dismiss === "function") {
                d[n.id] = true;
                live.push(n);
            } else {
                gone[n.id] = true;
            }
        }
        root.userDismissed = d;
        for (var j = 0; j < live.length; j++) live[j].dismiss();
        root.history = root.history.filter(function(h) { return !gone[h.id]; });
    }

    /** Focus an exact app-id match through Sparrow's centralized Niri backend. */
    function raiseWindow(n) {
        if (!n)
            return false;
        return Niri.focusApplicationWindow(n.desktopEntry, n.appName);
    }

    /**
     * Open the app behind a notification: invoke its default action when present,
     * then jump to the app's window, mirroring stock notification-center behavior.
     */
    function activateNotif(n) {
        if (!n) return;
        var acts = n.actions || [];
        for (var i = 0; i < acts.length; i++) {
            if (acts[i].identifier === "default") {
                acts[i].invoke();
                break;
            }
        }
        raiseWindow(n);
    }

    /** Inbox-row entry wrapper: activate the app, then dismiss the entry. */
    function activateEntry(e) {
        if (!e || !e.n) return;
        activateNotif(e.n);
        dismissEntry(e);
    }

    function dismissApp(app) {
        var doomed = tracked.filter(function(n) {
            return ((n.appName && n.appName.length) ? n.appName : "System") === app;
        });
        var d = Object.assign({}, userDismissed);
        for (var i = 0; i < doomed.length; i++) d[doomed[i].id] = true;
        root.userDismissed = d;
        for (var j = 0; j < doomed.length; j++) doomed[j].dismiss();
        root.history = root.history.filter(function(h) { return h.app !== app; });
    }

    function markAllSeen() {
        setFlags(tracked.map(function(n) { return n.id; }), { seen: true });
        root.history = root.history.map(function(h) { return Object.assign({}, h, { seen: true }); });
    }

    function clearMissed() {
        setFlags(tracked.map(function(n) { return n.id; }), { acknowledged: true });
        root.history = root.history.map(function(h) { return Object.assign({}, h, { acknowledged: true }); });
    }

    function clearAll() {
        root.snoozed = [];
        var l = tracked.slice();
        var d = Object.assign({}, userDismissed);
        for (var i = 0; i < l.length; i++) d[l[i].id] = true;
        root.userDismissed = d;
        for (var j = 0; j < l.length; j++) l[j].dismiss();
        root.history = [];
        root.popups = [];
    }

    function removePopup(n) {
        if (!n) return;
        var next = root.popups.filter(function(p) { return p.id !== n.id; });
        if (next.length !== root.popups.length)
            root.popups = next;
    }

    /**
     * Quickshell 0.3.1 and 0.3.2 document this property in seconds, but store
     * the raw D-Bus expire_timeout value without converting it. Keep
     * the protocol's millisecond unit here. Honor explicit timeouts, treat 0
     * as persistent, and retain Sparrow's urgency defaults for -1.
     */
    function notificationDeadline(n, now) {
        var timeout = Number(n.expireTimeout);
        if (timeout > 0)
            return now + timeout;
        if (timeout === 0)
            return 0;
        if (n.urgency === NotificationUrgency.Critical)
            return 0;
        return now + (n.urgency === NotificationUrgency.Low ? 4000 : 6000);
    }

    function updateLifetime(n, resetArrival) {
        if (!n) return;
        var now = Date.now();
        if (resetArrival) {
            var a = Object.assign({}, root.arrivalMs);
            a[n.id] = now;
            root.arrivalMs = a;
        }
        var e = Object.assign({}, root.expireAt);
        var deadline = notificationDeadline(n, now);
        if (deadline > 0)
            e[n.id] = deadline;
        else
            delete e[n.id];
        root.expireAt = e;
    }

    function expireDue() {
        var now = Date.now();
        var due = tracked.filter(function(n) {
            var deadline = root.expireAt[n.id];
            return deadline > 0 && deadline <= now;
        });
        for (var i = 0; i < due.length; i++)
            due[i].expire();
    }

    /** Route a new or replaced notification. DND lets only critical through. */
    function offer(n) {
        if (isSnoozed(n.id))
            return;
        var critical = n.urgency === NotificationUrgency.Critical;
        var quiet = n.transient === true;
        // An in-place update of a toast already on screen is still presented.
        var shown = (flagsById[n.id] || {}).presented === true
            && popups.some(function(p) { return p.id === n.id && p.output !== ""; });
        setFlags([n.id], { seen: inboxOpen || quiet, presented: inboxOpen || shown,
            acknowledged: quiet });
        if (inboxOpen || (root.quiet && !critical)) {
            removePopup(n);
            return;
        }
        root.popups = Route.enqueue(root.popups,
            { id: n.id, critical: critical, n: n, arrivedAt: Date.now() },
            root.outputs, root.focusedOutput);
    }

    function refreshReplaced(n) {
        if (!n || !n.tracked) return;
        root.updateLifetime(n, true);
        root.offer(n);
    }

    function isExpanded(group) {
        var choice = expandedApps[group.app];
        return choice === undefined ? group.missed > 0 : choice === true;
    }

    function toggleExpanded(group) {
        var e = Object.assign({}, expandedApps);
        e[group.app] = !isExpanded(group);
        root.expandedApps = e;
    }

    /** Saved DND, or a temporary reason such as an opted-in screen share. */
    readonly property bool quiet: Flags.dnd || Casts.quietReasons.length > 0
    onQuietChanged: {
        if (quiet)
            root.popups = root.popups.filter(function(p) { return p.critical; });
    }

    /**
     * Bind the history-snapshot handler to a notification's `closed` signal once.
     * `keepOnReload` re-runs Component.onCompleted on every QS reload over the
     * still-tracked notifications, so the id set gates re-hooks: without it each
     * reload would stack another handler and a single close would push duplicate
     * history rows. The id is cleared inside the handler so a later notification
     * reusing the id re-hooks cleanly.
     */
    function hookClosed(n) {
        if (root.hookedIds[n.id])
            return;
        var hooked = Object.assign({}, root.hookedIds);
        hooked[n.id] = true;
        root.hookedIds = hooked;
        n.closed.connect(function(reason) {
            var flags = root.flagsById[n.id] || {};
            const sleeping = root.isSnoozed(n.id);
            if (sleeping)
                root.snoozed = root.snoozed.map(item => item.liveId === n.id
                    ? Object.assign({}, item, {liveId: null}) : item);
            if (!root.userDismissed[n.id] && !sleeping)
                root.history = [{
                    app: (n.appName && n.appName.length) ? n.appName : "System",
                    summary: n.summary,
                    body: n.body,
                    appIcon: n.appIcon,
                    desktopEntry: n.desktopEntry,
                    image: n.image,
                    urgency: n.urgency,
                    ts: root.arrivalMs[n.id] || Date.now(),
                    id: "h" + n.id + "-" + Date.now(),
                    seen: flags.seen === true,
                    presented: flags.presented === true,
                    acknowledged: flags.acknowledged === true
                }].concat(root.history).slice(0, 50);
            else {
                var du = Object.assign({}, root.userDismissed);
                delete du[n.id];
                root.userDismissed = du;
            }
            root.removePopup(n);
            var f = Object.assign({}, root.flagsById);
            delete f[n.id];
            root.flagsById = f;
            var b = Object.assign({}, root.arrivalMs);
            delete b[n.id];
            root.arrivalMs = b;
            var c = Object.assign({}, root.expireAt);
            delete c[n.id];
            root.expireAt = c;
            var h = Object.assign({}, root.hookedIds);
            delete h[n.id];
            root.hookedIds = h;
        });

        // One replacement changes several properties; refresh once per turn.
        var refreshNow = function() { root.refreshReplaced(n); };
        var refresh = function() { Qt.callLater(refreshNow); };
        n.expireTimeoutChanged.connect(refresh);
        n.appNameChanged.connect(refresh);
        n.appIconChanged.connect(refresh);
        n.summaryChanged.connect(refresh);
        n.bodyChanged.connect(refresh);
        n.urgencyChanged.connect(refresh);
        n.actionsChanged.connect(refresh);
        n.imageChanged.connect(refresh);
        n.hintsChanged.connect(refresh);
    }

    function ageLabel(n) {
        void root.tick;
        var t = arrivalMs[n.id] || n.ts;
        if (!t) return "";
        var m = Math.floor((Date.now() - t) / 60000);
        if (m < 1) return "now";
        if (m < 60) return m + "m";
        return Math.floor(m / 60) + "h";
    }

    Timer {
        interval: 30000
        running: root.count > 0
        repeat: true
        onTriggered: root.tick++
    }

    Timer {
        interval: Math.max(1, root.nextExpiry - Date.now())
        running: root.nextExpiry > 0
        repeat: false
        onTriggered: {
            root.expireDue();
            if (root.nextExpiry > 0)
                restart();
        }
    }

    NotificationServer {
        id: server
        keepOnReload: true
        bodySupported: true
        actionsSupported: true
        imageSupported: true

        Component.onCompleted: {
            var l = trackedNotifications.values;
            var a = Object.assign({}, root.arrivalMs);
            for (var i = 0; i < l.length; i++) {
                if (!a[l[i].id]) a[l[i].id] = Date.now();
                root.hookClosed(l[i]);
                // Kept across a shell reload: still unread, but not "missed".
                root.setFlags([l[i].id], { presented: true });
                if (root.expireAt[l[i].id] === undefined)
                    root.updateLifetime(l[i], false);
            }
            root.arrivalMs = a;
        }

        onNotification: function(n) {
            root.updateLifetime(n, true);
            n.tracked = true;
            root.hookClosed(n);
            root.offer(n);
            if (/^rishot$/i.test(n.appName || "") && n.summary === "Screenshot saved"
                    && typeof n.body === "string") {
                const path = n.body.trim();
                if (path.startsWith("~/"))
                    root.captureNotice(Quickshell.env("HOME") + path.slice(1));
                else if (path.startsWith("/"))
                    root.captureNotice(path);
            }
        }
    }
}
