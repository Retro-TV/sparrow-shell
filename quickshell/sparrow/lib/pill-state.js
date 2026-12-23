/* Pure Pill state resolver. The single place that decides which face the Pill
 * shows and whether hover mode must keep it on screen.
 *
 * Priority: dragOver, surface, quickChoose, quickCount, osd, toast, card, hover,
 * rest. OSD, toast and card are interruptions: they cover a pinned or hovered
 * Pill without clearing the pin, so the pinned face returns when they end. */

var INTERRUPTIONS = ["osd", "toast", "card"];
var REVEALING_MODES = ["dragOver", "quickChoose", "quickCount", "osd", "toast", "card"];

function resolveMode(s) {
    if (s.dragActive) return "dragOver";
    if (s.surface) return s.surface;
    if (s.trayOpen) return "hover";
    if (s.quickChoosing) return "quickChoose";
    if (s.quickCounting) return "quickCount";
    if (s.osdActive) return "osd";
    if (s.toastActive) return "toast";
    if (s.cardActive) return "card";
    return (s.held || s.hoverLatch || s.hoverMode) ? "hover" : "rest";
}

function isInterruption(mode) {
    return INTERRUPTIONS.indexOf(mode) >= 0;
}

/* Fullscreen wins over every reason to reveal. */
function keepRevealed(s) {
    if (s.fullscreen) return false;
    return !!(s.edgeHovered || s.hovered || s.hoverLatch || s.held || s.surfaceOpen
        || s.trayOpen || s.quickChoosing || REVEALING_MODES.indexOf(s.mode) >= 0);
}

if (typeof module !== "undefined" && module.exports)
    module.exports = { resolveMode, isInterruption, keepRevealed };
