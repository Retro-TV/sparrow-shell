/* WCAG contrast measurement for generated palettes. Colours are "#rrggbb" (or
 * "#aarrggbb", alpha ignored) strings as Matugen writes them. */

function luminance(hex) {
    var h = String(hex).replace("#", "").slice(-6);
    var channel = function (i) {
        var v = parseInt(h.substr(i, 2), 16) / 255;
        return v <= 0.03928 ? v / 12.92 : Math.pow((v + 0.055) / 1.055, 2.4);
    };
    return 0.2126 * channel(0) + 0.7152 * channel(2) + 0.0722 * channel(4);
}

function ratio(a, b) {
    var x = luminance(a), y = luminance(b);
    return (Math.max(x, y) + 0.05) / (Math.min(x, y) + 0.05);
}

function worst(color, backgrounds) {
    return Math.min.apply(null, backgrounds.map(function (bg) { return ratio(color, bg); }));
}

/* First candidate that meets `floor` on every background, else the strongest.
 * Picks among generated roles; never invents or darkens a colour. */
function pick(candidates, backgrounds, floor) {
    var best = candidates[0];
    for (var i = 0; i < candidates.length; i++) {
        if (worst(candidates[i], backgrounds) >= floor)
            return candidates[i];
        if (worst(candidates[i], backgrounds) > worst(best, backgrounds))
            best = candidates[i];
    }
    return best;
}

if (typeof module !== "undefined" && module.exports)
    module.exports = { luminance, ratio, worst, pick };
