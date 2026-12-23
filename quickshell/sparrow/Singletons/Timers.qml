pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import "../lib/timer-parse.js" as TimerParse
import "."

/**
 * Countdown timers on absolute wall-clock deadlines, so suspend and shell
 * restarts do not stretch them. Stored in timers.json under user state; a
 * deadline that passed while the shell was down fires once on start.
 *
 * Timer: {id, label, duration, deadline, paused (ms left, 0 = running), done}
 */
Singleton {
    id: root

    property var timers: []
    property double now: Date.now()
    /** Post a notification on expiry. A host with its own expiry card can turn it off. */
    property bool notify: true

    /** Set by the status chip; the launcher consumes it and opens in Timers. */
    property bool showRequested: false

    signal fired(var timer)

    readonly property var running: timers.filter(function(t) { return !t.done && !t.paused; })
    readonly property var finished: timers.filter(function(t) { return t.done; })
    /** The unfinished timer closest to going off, or null. */
    readonly property var next: {
        var live = running;
        return live.length ? live.reduce(function(a, b) { return b.deadline < a.deadline ? b : a; }) : null;
    }

    function initialize() {}

    function format(ms) { return TimerParse.format(ms); }

    function remaining(t) {
        if (!t || t.done) return 0;
        return t.paused ? t.paused : Math.max(0, t.deadline - root.now);
    }

    function start(durationMs, label) {
        var ms = Math.round(Number(durationMs));
        if (!(ms >= 1000 && ms <= TimerParse.MAX_MS))
            return "";
        root.now = Date.now();
        var id = "t" + root.now + "-" + Math.floor(Math.random() * 10000);
        commit(timers.concat([{ id: id, label: String(label || "").slice(0, 40), duration: ms,
            deadline: root.now + ms, paused: 0, done: false }]));
        return id;
    }

    function update(id, change) {
        commit(timers.map(function(t) {
            return t.id === id ? Object.assign({}, t, change(t)) : t;
        }));
    }

    function pause(id) {
        root.now = Date.now();
        update(id, function(t) { return t.done || t.paused ? {} : { paused: Math.max(1, t.deadline - root.now) }; });
    }

    function resume(id) {
        root.now = Date.now();
        update(id, function(t) { return t.paused ? { deadline: root.now + t.paused, paused: 0 } : {}; });
    }

    /** Also revives a finished timer, which is how "+5 min" works. */
    function addTime(id, ms) {
        root.now = Date.now();
        update(id, function(t) {
            if (t.done) return { done: false, paused: 0, deadline: root.now + ms };
            return t.paused ? { paused: t.paused + ms } : { deadline: t.deadline + ms };
        });
    }

    function cancel(id) {
        commit(timers.filter(function(t) { return t.id !== id; }));
    }

    function check() {
        root.now = Date.now();
        var due = timers.filter(function(t) { return !t.done && !t.paused && t.deadline <= root.now; });
        if (!due.length)
            return;
        commit(timers.map(function(t) {
            return due.indexOf(t) >= 0 ? Object.assign({}, t, { done: true }) : t;
        }));
        due.forEach(function(t) {
            if (root.notify)
                Quickshell.execDetached(["notify-send", "-a", "Sparrow Timer", "-u", "critical",
                    "Timer done", t.label || TimerParse.format(t.duration)]);
            root.fired(t);
        });
    }

    function commit(next) {
        // Keep only the last few finished entries.
        var done = next.filter(function(t) { return t.done; });
        var drop = done.slice(0, Math.max(0, done.length - 5));
        root.timers = next.filter(function(t) { return drop.indexOf(t) < 0; });
        store.setText(JSON.stringify(root.timers));
    }

    // Whole minutes until the last one, so the chip is not rebuilt every second.
    readonly property string chipText: {
        if (!next) return "";
        var left = remaining(next);
        return left > 60000 ? Math.ceil(left / 60000) + "m" : TimerParse.format(left);
    }
    onChipTextChanged: {
        if (!chipText) {
            Activity.unregister("timer");
            return;
        }
        Activity.register({ id: "timer", glyph: "stopwatch", label: chipText, tone: "accent",
            priority: 50, action: "timer.open", title: next.label || "Timer running",
            hint: "Open timers", ambient: true, peek: true,
            run: function() { root.showRequested = true; return "launcher"; } })
    }

    FileView {
        id: store
        path: (Quickshell.env("XDG_STATE_HOME") || (Quickshell.env("HOME") + "/.local/state")) + "/sparrow-shell/timers.json"
        blockLoading: true
        blockWrites: true
        atomicWrites: true
        printErrors: false
    }

    Component.onCompleted: {
        try {
            var saved = JSON.parse(store.text() || "[]");
            root.timers = saved.filter(function(t) {
                return t && typeof t.id === "string" && Number.isFinite(t.deadline)
                    && Number.isFinite(t.duration) && Number.isFinite(t.paused);
            });
        } catch (e) {}
        root.check();
    }

    Timer {
        interval: 500
        repeat: true
        running: root.running.length > 0
        onTriggered: root.check()
    }
}
