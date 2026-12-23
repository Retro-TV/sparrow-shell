pragma Singleton
import QtQuick
import Quickshell

/**
 * Current statuses worth a glance. The Pill renders `items` and knows nothing
 * about the sources: a new feature adds itself with `register` instead of
 * growing another branch in Pill.qml.
 *
 * Item: {id, glyph, label, tone: "danger"|"accent"|"muted", priority,
 *        action, title, hint, ambient (also on the resting Pill), peek (chip
 *        when hovered)}
 *
 * `action` is an ID that `perform` resolves, so no Pill face decides what a
 * status does. A registered item may bring its own `run` function; it returns
 * the surface to open, or "". `title` and `hint` feed the tooltip and the
 * accessible name. An item without an action is a passive indicator.
 */
Singleton {
    id: root

    readonly property var actions: ({
        "recorder.open": function() { return "recorder"; },
        "inbox.open": function() { return "link"; },
        "missed.clear": function() { Notifs.clearMissed(); return ""; },
        "dnd.off": function() { Flags.dnd = false; return ""; },
        "dnd.toggle": function() { Flags.dnd = !Flags.dnd; return ""; },
        "keepAwake.toggle": function() { Flags.keepAwake = !Flags.keepAwake; return ""; },
        "keepAwake.off": function() { Flags.keepAwake = false; return ""; },
        "cast.open": function() { return "cast"; },
        "storage.open": function() { RemovableMedia.showNext(); return ""; },
        "paseo.open": function() { return PaseoStatus.enabled ? "agents" : ""; },
        "nightLight.off": function() { NightLight.setMode("off"); return ""; }
    })

    /** Run an item's action. Returns the surface the caller should open, or "". */
    function perform(item) {
        if (!item || !item.action)
            return "";
        var run = item.run || actions[item.action];
        return run ? (run() || "") : "";
    }

    property var external: ({})

    function register(item) {
        if (!item || !item.id)
            return;
        var next = Object.assign({}, external);
        next[item.id] = item;
        external = next;
    }

    function unregister(id) {
        if (!external[id])
            return;
        var next = Object.assign({}, external);
        delete next[id];
        external = next;
    }

    readonly property var items: {
        var list = Object.keys(external).map(function(id) { return external[id]; });
        if (ScreenRec.recording)
            list.push({ id: "recording", glyph: "", label: "REC", tone: "danger",
                priority: 100, action: "recorder.open", title: "Recording",
                hint: "Open recorder", ambient: true, peek: true });
        if (Casts.sharing)
            list.push({ id: "cast", glyph: "cast", label: "Casting", tone: "accent",
                priority: 90, action: "cast.open", title: "Screen sharing",
                hint: "Open screen share", ambient: true, peek: true });
        if (Notifs.missedCount > 0)
            list.push({ id: "missed", glyph: "inbox", label: Notifs.missedCount + " missed",
                tone: "accent", priority: 60, action: "inbox.open",
                title: Notifs.missedCount + " missed", hint: "Open inbox",
                ambient: true, peek: true });
        // Null while there is nothing to say.
        if (RemovableMedia.activityItem)
            list.push(RemovableMedia.activityItem);
        if (PaseoStatus.activityItem)
            list.push(PaseoStatus.activityItem);
        if (Flags.dnd)
            list.push({ id: "dnd", glyph: "dnd", label: "", tone: "muted",
                priority: 40, action: "dnd.off", title: "Do Not Disturb is on",
                hint: "Click to turn off", ambient: false, peek: true });
        if (Flags.keepAwake)
            list.push({ id: "awake", glyph: "awake", label: "", tone: "muted",
                priority: 30, action: "keepAwake.off", title: "Keep Awake is on",
                hint: "Click to turn off", ambient: false, peek: true });
        // `enabled` is the filter actually running, not merely a saved schedule.
        if (NightLight.enabled)
            list.push({ id: "nightlight", glyph: "moon", label: "", tone: "muted",
                priority: 20, action: "nightLight.off", title: "Night Light is on",
                hint: Flags.nightLightMode === "scheduled"
                    ? "Click to turn off, including the schedule" : "Click to turn off",
                ambient: false, peek: true });
        return list.sort(function(a, b) { return b.priority - a.priority; });
    }

    readonly property var ambient: items.filter(function(i) { return i.ambient === true; })
    readonly property var peek: items.filter(function(i) { return i.peek !== false; })
}
