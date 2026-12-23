/* Allowlist of places and switches the launcher may jump to. `route` is an
 * existing Pill surface; `action` is handled by Launcher.runAction. Entries with
 * `needs` are offered only when the host reports that capability. */

var ENTRIES = [
    { id: "appearance", title: "Appearance", keywords: "theme colors colours dark light palette", glyph: "sparkles", route: "appearance" },
    { id: "font", title: "Font", keywords: "typeface text", glyph: "type", route: "fontpicker" },
    { id: "pill", title: "Pill", keywords: "bar scale size gap reveal hover controls layout", glyph: "pill", route: "pillsettings" },
    { id: "look", title: "Look", keywords: "gaps borders corners animations windows", glyph: "app-window", route: "look" },
    { id: "display", title: "Display", keywords: "monitor resolution refresh scale rotation vrr night", glyph: "monitor", route: "display" },
    { id: "input", title: "Input", keywords: "mouse keyboard touchpad layout tablet", glyph: "mouse", route: "input" },
    { id: "keybinds", title: "Keybinds", keywords: "shortcuts keys hotkeys", glyph: "keyboard", route: "keybinds" },
    { id: "idle", title: "Idle / Lock", keywords: "sleep suspend screen timeout", glyph: "lock", route: "idlelock" },
    { id: "apikeys", title: "API Keys", keywords: "wallhaven token", glyph: "lock", route: "api-keys" },
    { id: "start", title: "Getting Started", keywords: "help welcome onboarding", glyph: "sparkles", route: "getting-started" },
    { id: "aisetup", title: "AI Setup", keywords: "agents paseo codex claude gemini tailscale wizard", glyph: "sparkles", route: "ai-setup" },
    { id: "wallpaper", title: "Wallpaper", keywords: "background picture", glyph: "layers", route: "wallpaper" },
    { id: "mixer", title: "Mixer", keywords: "volume audio sound microphone brightness", glyph: "mixer", route: "mixer" },
    { id: "recorder", title: "Recorder", keywords: "record screen capture video", glyph: "video", route: "recorder" },
    { id: "battery", title: "Battery", keywords: "charge charging peripherals", glyph: "bolt", route: "battery" },
    { id: "inbox", title: "Inbox", keywords: "notifications missed", glyph: "inbox", route: "link" },
    { id: "monitor", title: "System Monitor", keywords: "cpu memory temperature disk", glyph: "monitor", route: "sysmon" },
    { id: "wifi", title: "Network", keywords: "wifi ethernet internet hotspot", glyph: "wifi", route: "wifi" },
    { id: "bluetooth", title: "Bluetooth", keywords: "pair headset", glyph: "bluetooth", route: "bt" },
    { id: "calendar", title: "Calendar", keywords: "date events weather", glyph: "clock", route: "calendar" },
    { id: "power", title: "Power", keywords: "shutdown reboot logout suspend", glyph: "shutdown", route: "power" },
    { id: "cast", title: "Screen Share", keywords: "cast sharing stream privacy", glyph: "cast", route: "cast" },
    { id: "diagnostics", title: "Diagnostics", keywords: "health status errors problems", glyph: "activity", route: "diagnostics" },
    { id: "agents", title: "Paseo Agents", keywords: "ai running waiting", glyph: "activity", route: "agents", needs: "paseo" },
    { id: "paseo", title: "Paseo Badge", keywords: "agents ai counts", glyph: "activity", action: "paseo.toggle" },
    { id: "dnd", title: "Do Not Disturb", keywords: "dnd silence quiet notifications", glyph: "dnd", action: "dnd.toggle" },
    { id: "awake", title: "Keep Awake", keywords: "caffeine idle inhibit", glyph: "awake", action: "keepAwake.toggle" },
    { id: "nightlight", title: "Night Light", keywords: "warm blue filter", glyph: "moon", action: "nightLight.toggle", needs: "nightLight" },
    { id: "motion", title: "Reduce Motion", keywords: "animations accessibility", glyph: "waves", action: "reduceMotion.toggle" },
    { id: "clipboard", title: "Clipboard History", keywords: "copy paste memory", glyph: "layers", action: "clipboard.toggle", needs: "clipboard" },
    { id: "park", title: "Park current window", keywords: "hide stash minimize", glyph: "layers", action: "window.park", needs: "parking" }
];

/* Every query word must start a word of the title or keywords. */
function matches(entry, term) {
    var words = (entry.title + " " + entry.keywords).toLowerCase().split(/[\s/]+/);
    return term.toLowerCase().split(/\s+/).filter(Boolean).every(function (q) {
        return words.some(function (w) { return w.indexOf(q) === 0; });
    });
}

function search(term, capabilities) {
    var caps = capabilities || {};
    return ENTRIES.filter(function (e) {
        return (!e.needs || caps[e.needs] === true) && matches(e, term || "");
    });
}

if (typeof module !== "undefined" && module.exports)
    module.exports = { ENTRIES: ENTRIES, search: search };
