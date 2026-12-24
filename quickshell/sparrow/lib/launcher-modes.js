/* Pure launcher ranking: which mode a query is in and what rows it shows.
 * Order in "all" mode: apps whose name starts with the query, apps whose name
 * contains every query word, open windows, settings, other apps. Installed
 * apps win over window titles and settings. An empty query stays apps only. */

var PREFIXES = [["w ", "windows"], ["s ", "settings"], ["cb ", "clipboard"], ["t ", "timers"]];
var WINDOW_LIMIT = 3;
var SETTING_LIMIT = 4;

function parseMode(query, chosen) {
    var q = String(query || "");
    for (var i = 0; i < PREFIXES.length; i++)
        if (q.toLowerCase().indexOf(PREFIXES[i][0]) === 0)
            return { mode: PREFIXES[i][1], term: q.slice(PREFIXES[i][0].length).trim() };
    return { mode: chosen || "all", term: q.trim() };
}

function containsAll(hay, term) {
    var h = hay.toLowerCase();
    return term.toLowerCase().split(/\s+/).filter(Boolean)
        .every(function (w) { return h.indexOf(w) >= 0; });
}

function recency(win) {
    var t = win.focus_timestamp;
    return t ? t.secs * 1e9 + t.nanos : 0;
}

/* windows: Niri window objects; names: app_id -> display name */
function matchWindows(windows, names, term) {
    return (windows || []).filter(function (w) {
        return containsAll([w.title || "", w.app_id || "", (names || {})[w.app_id] || ""].join(" "), term);
    }).sort(function (a, b) { return recency(b) - recency(a) || a.id - b.id; });
}

function categoryLabel(raw) {
    var order = [["TerminalEmulator", "Terminal"], ["WebBrowser", "Browser"],
        ["InstantMessaging", "Chat"], ["Audio", "Media"], ["AudioVideo", "Media"],
        ["Video", "Media"], ["Game", "Game"], ["Development", "Dev"],
        ["Graphics", "Graphics"], ["Office", "Office"], ["Settings", "System"],
        ["System", "System"], ["Utility", "Tool"], ["Network", "Net"]];
    var cats = String(raw || "").split(/[;,]/);
    for (var i = 0; i < order.length; i++)
        if (cats.indexOf(order[i][0]) >= 0)
            return order[i][1];
    return "";
}

/* A subtitle that only repeats the name adds nothing. */
function appSubtitle(entry) {
    var generic = entry.genericName || "";
    if (generic && generic.toLowerCase() !== String(entry.name || "").toLowerCase())
        return generic;
    return categoryLabel(entry.categories);
}

/* input: {mode, term, apps (already ranked), windows (already matched),
 * settings (already matched), clipboard, timers} -> [{kind, key, ref}] */
function build(input) {
    var mode = input.mode, term = input.term || "";
    var row = function (kind, key) {
        return function (ref) { return { kind: kind, key: kind + ":" + key(ref), ref: ref }; };
    };
    var app = row("app", function (e) { return e.id; });
    var win = row("window", function (w) { return w.id; });
    var setting = row("setting", function (e) { return e.id; });
    var apps = input.apps || [], windows = input.windows || [], settings = input.settings || [];

    if (mode === "windows")
        return windows.map(win);
    if (mode === "settings")
        return settings.map(setting);
    if (mode === "timers")
        return (input.timers || []).map(row("timer", function (t) { return t.id; }));
    if (mode === "clipboard")
        return (input.clipboard || []).filter(function (c) { return containsAll(c.text, term); })
            .map(row("clip", function (c) { return c.id; }));
    if (term.length === 0)
        return apps.map(app);

    var lower = term.toLowerCase();
    var starts = function (e) { return String(e.name || "").toLowerCase().indexOf(lower) === 0; };
    // Name only: keywords and window titles must not promote an app over a real name match.
    var named = function (e) { return !starts(e) && containsAll(String(e.name || ""), term); };
    return apps.filter(starts).map(app)
        .concat(apps.filter(named).map(app))
        .concat(windows.slice(0, WINDOW_LIMIT).map(win))
        .concat(term.length < 2 ? [] : settings.slice(0, SETTING_LIMIT).map(setting))
        .concat(apps.filter(function (e) { return !starts(e) && !named(e); }).map(app));
}

if (typeof module !== "undefined" && module.exports)
    module.exports = { parseMode: parseMode, matchWindows: matchWindows,
        appSubtitle: appSubtitle, build: build };
