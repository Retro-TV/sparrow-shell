/* "10m tea", "1h30m", "90 sec eggs", "timer 5" -> {ms, label}. A unit is
 * required unless the query starts with "timer", so app names and plain numbers
 * never turn into timers. */

var UNIT = { h: 3600000, hr: 3600000, hrs: 3600000, hour: 3600000, hours: 3600000,
    m: 60000, min: 60000, mins: 60000, minute: 60000, minutes: 60000,
    s: 1000, sec: 1000, secs: 1000, second: 1000, seconds: 1000 };
var MAX_MS = 24 * 3600000;

function parse(query) {
    var text = String(query || "").trim();
    var prefixed = /^timer\s+/i.test(text);
    if (prefixed)
        text = text.replace(/^timer\s+/i, "");
    var part = /^(\d{1,5}(?:\.\d+)?)\s*(hours|hour|hrs|hr|h|minutes|minute|mins|min|m|seconds|second|secs|sec|s)(?![a-z])\s*/i;
    var ms = 0, seen = {}, match;
    while ((match = part.exec(text))) {
        var unit = UNIT[match[2].toLowerCase()];
        if (seen[unit])
            return null;
        seen[unit] = true;
        ms += Number(match[1]) * unit;
        text = text.slice(match[0].length);
    }
    if (ms === 0 && prefixed) {
        match = /^(\d{1,4})(?:\s+|$)/.exec(text);
        if (match) {
            ms = Number(match[1]) * UNIT.m;
            text = text.slice(match[0].length);
        }
    }
    ms = Math.round(ms);
    if (ms < 1000 || ms > MAX_MS)
        return null;
    return { ms: ms, label: text.trim().slice(0, 40) };
}

/* 9:42, 1:05:00 */
function format(ms) {
    var total = Math.max(0, Math.ceil(ms / 1000));
    var h = Math.floor(total / 3600), m = Math.floor(total / 60) % 60, s = total % 60;
    var two = function (n) { return (n < 10 ? "0" : "") + n; };
    return h > 0 ? h + ":" + two(m) + ":" + two(s) : m + ":" + two(s);
}

if (typeof module !== "undefined" && module.exports)
    module.exports = { parse: parse, format: format, MAX_MS: MAX_MS };
