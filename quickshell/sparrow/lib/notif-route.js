/* Pure notification routing and unread/missed accounting. Holds ids and flags
 * only; notification text never passes through here and nothing is persisted.
 *
 * An output is {name, number, presentable, busy}. `presentable` means its Pill
 * may draw (enabled, not fullscreen, not locked). `busy` means a surface or
 * chooser currently owns that Pill. A popup is {id, critical, output, ...};
 * output "" means it is waiting for a usable Pill. */

var MAX_PER_OUTPUT = 3;
var MAX_WAITING = 3;

function usable(output) {
    return !!output && output.presentable === true && output.busy !== true;
}

function rank(output) {
    return output.number > 0 ? output.number : Number.MAX_SAFE_INTEGER;
}

/* Focused output when usable, else the lowest-numbered usable one, else "". */
function route(outputs, focused) {
    var candidates = (outputs || []).filter(usable);
    for (var i = 0; i < candidates.length; i++)
        if (candidates[i].name === focused)
            return focused;
    candidates.sort(function (a, b) {
        return rank(a) - rank(b) || (a.name < b.name ? -1 : a.name > b.name ? 1 : 0);
    });
    return candidates.length ? candidates[0].name : "";
}

function withOutput(popup, output) {
    return Object.assign({}, popup, { output: output });
}

/* A popup stays where it is while that Pill is usable; focus changes alone
 * never move it. Unplug, fullscreen and lock do. */
function retarget(popups, outputs, focused) {
    var changed = false;
    var next = popups.map(function (popup) {
        var current = (outputs || []).find(function (o) { return o.name === popup.output; });
        if (usable(current))
            return popup;
        var target = route(outputs, focused);
        if (target === popup.output)
            return popup;
        changed = true;
        return withOutput(popup, target);
    });
    return changed ? trim(next) : popups;
}

/* Oldest non-critical entries fall off first once a stack is full. */
function trim(popups) {
    var list = popups.slice();
    var counts = {};
    list.forEach(function (p) { counts[p.output] = (counts[p.output] || 0) + 1; });
    Object.keys(counts).forEach(function (output) {
        var max = output === "" ? MAX_WAITING : MAX_PER_OUTPUT;
        while (counts[output] > max) {
            var victim = list.findIndex(function (p) { return p.output === output && !p.critical; });
            if (victim < 0)
                victim = list.findIndex(function (p) { return p.output === output; });
            list.splice(victim, 1);
            counts[output]--;
        }
    });
    return list;
}

/* One popup per notification id: a replacement moves to the front of its stack
 * and keeps its output when that Pill is still usable. */
function enqueue(popups, popup, outputs, focused) {
    var previous = popups.find(function (p) { return p.id === popup.id; });
    var rest = popups.filter(function (p) { return p.id !== popup.id; });
    var current = previous && (outputs || []).find(function (o) { return o.name === previous.output; });
    var target = usable(current) ? previous.output : route(outputs, focused);
    return trim(rest.concat([withOutput(popup, target)]));
}

function forOutput(popups, output) {
    return output ? popups.filter(function (p) { return p.output === output; }) : [];
}

/* Newest critical if any, so a chatty app cannot bury an alert. */
function popupFor(popups, output) {
    var mine = forOutput(popups, output);
    for (var i = mine.length - 1; i >= 0; i--)
        if (mine[i].critical)
            return mine[i];
    return mine.length ? mine[mine.length - 1] : null;
}

/* Missed: never drawn as a toast, not waiting on a Pill that will draw it, and
 * not acknowledged by the user. */
function isMissed(flags, routed) {
    return !flags.presented && !flags.acknowledged && !routed;
}

if (typeof module !== "undefined" && module.exports)
    module.exports = { MAX_PER_OUTPUT, usable, route, retarget, trim, enqueue,
        forOutput, popupFor, isMissed };
