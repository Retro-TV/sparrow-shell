pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Effects
import QtQuick.Shapes
import Quickshell
import Quickshell.Io
import Quickshell.Networking
import Quickshell.Bluetooth
import "Singletons"
import "lib/pill-state.js" as State
import "lib/pill-modules.js" as Modules
import "lib/pill-motion.js" as Choreo

/**
 * The pill body. One element carries every state. `mode` says what the Pill should
 * be; `face` is the content on screen right now. lib/pill-motion.js moves one to
 * the other: the old face fades, the capsule springs, the new face appears.
 *
 * Hover comes from a passive HoverHandler, pin from a passive TapHandler, so
 * neither swallows pointer events from the surfaces stacked above: workspace
 * dots, the clock target, tray icons and the mixer faders get their own clicks
 * and drags.
 */
Item {
    id: pill

    property real s: 1
    property string screenName: ""
    property string outputIdentity: ""
    property bool hoverMode: false
    property real availableWidth: Infinity

    readonly property var outputModules: Flags.pillOutputValue(outputIdentity, "modules", null)
    readonly property var expandedModules: Modules.resolve(Flags.pillModules, outputModules, "expanded")
    readonly property var restModules: Modules.resolve(Flags.pillModules, outputModules, "rest")
    readonly property var expandedActivity: faceActivity(Activity.peek, expandedModules)
    readonly property var restActivity: faceActivity(Activity.ambient, restModules)
    readonly property bool wifiShown: expandedModules.wifi && wifiDev !== null
    readonly property bool bluetoothShown: expandedModules.bluetooth && btAdapter !== null
    readonly property bool peripheralWarning: Battery.present && Peripherals.lowestPct >= 0
        && Peripherals.lowestPct <= Peripherals.lowAt
    readonly property bool batteryShown: batteryIcon.shown && (expandedModules.battery || batteryIcon.low)

    function faceActivity(items, modules) {
        const list = items.filter(item => !(item.id === "paseo-status" && !modules.paseo)
            && !(item.id === "dnd" && modules.dnd) && !(item.id === "awake" && modules.awake));
        if (modules.inbox === false && Notifs.unread > 0 && Notifs.missedCount === 0)
            list.push({ id: "unread", glyph: "inbox", label: "", tone: "accent",
                priority: 60, action: "inbox.open", title: "Unread notifications", hint: "Open inbox" });
        if (modules.dnd)
            list.push(pinnedActivity("dnd", "Do Not Disturb", Flags.dnd, "dnd.toggle", 40));
        if (modules.awake)
            list.push(pinnedActivity("awake", "Keep Awake", Flags.keepAwake, "keepAwake.toggle", 30));
        return modules.dnd || modules.awake || modules.inbox === false
            ? list.sort((a, b) => b.priority - a.priority) : list;
    }

    function pinnedActivity(id, label, on, action, priority) {
        return { id: id, glyph: id, label: "", tone: on ? "active" : "muted",
            dim: !on, priority: priority, action: action, title: label + (on ? " is on" : " is off"),
            hint: on ? "Turn off" : "Turn on" };
    }

    function fitRow(width, padding) {
        return width > 0 ? Math.min(1, Math.max(1, availableWidth - padding - 12 * s) / width) : 1;
    }
    property Item trayLayer
    property bool trayOpen: false
    readonly property alias tray: systemTray
    signal requestTray(var owner)
    signal requestTrayClose()
    property string surface: ""

    /**
     * Toast swipe offset and fade, written by Toast while dragging and applied
     * by the host in shell.qml. Once the last card is flung the pill sits
     * behind the mask at zero opacity; it snaps home unseen and only the fade
     * animates back.
     */
    property real swipeX: 0
    property real swipeY: 0
    property real swipeFade: 1
    Behavior on swipeFade {
        enabled: !pill.toastActive
        NumberAnimation { duration: Motion.standard; easing.type: Motion.easeStandard }
    }
    onToastActiveChanged: if (!toastActive) {
        // A flung card already left; do not fade it out again from the centre.
        if (swipeX !== 0 || swipeY !== 0) {
            lastToast = null;
            dropFace();
        }
        swipeX = 0; swipeY = 0; swipeFade = 1;
    }

    property bool hovered: false
    property bool pinned: false
    property bool forcePinned: false

    readonly property bool held: pinned || forcePinned
    readonly property bool mixerOpen: surface === "mixer"
    readonly property bool calendarOpen: surface === "calendar"
    readonly property bool launcherOpen: surface === "launcher"
    readonly property bool wallpaperOpen: surface === "wallpaper"
    readonly property bool powerOpen: surface === "power"
    readonly property bool mediaOpen: surface === "media"
    readonly property bool linkOpen: surface === "link"
    readonly property bool wifiOpen: surface === "wifi"
    readonly property bool btOpen: surface === "bt"
    readonly property bool batteryOpen: surface === "battery"
    readonly property bool settingsOpen: surface === "settings"
    readonly property bool keybindsOpen: surface === "keybinds"
    readonly property bool recorderOpen: surface === "recorder"
    readonly property bool sysmonOpen: surface === "sysmon"
    readonly property bool appearanceOpen: surface === "appearance"
    readonly property bool pillsettingsOpen: surface === "pillsettings"
    readonly property bool displayOpen: surface === "display"
    readonly property bool inputOpen: surface === "input"
    readonly property bool lookOpen: surface === "look"
    readonly property bool idlelockOpen: surface === "idlelock"
    readonly property bool apiKeysOpen: surface === "api-keys"
    readonly property bool fontpickerOpen: surface === "fontpicker"
    readonly property bool gettingStartedOpen: surface === "getting-started"
    readonly property bool aiSetupOpen: surface === "ai-setup"
    readonly property bool settingsLike: settingsOpen || appearanceOpen
        || lookOpen || inputOpen || displayOpen || pillsettingsOpen || idlelockOpen || apiKeysOpen || fontpickerOpen
    readonly property bool hasMedia: Players.list.length > 0

    readonly property var netDevices: (typeof Networking !== "undefined" && Networking && Networking.devices) ? Networking.devices.values : []
    readonly property var wifiDev: netDevices.find(function(d) { return d && d.type === DeviceType.Wifi }) || null
    readonly property bool wifiOn: (typeof Networking !== "undefined" && Networking) ? Networking.wifiEnabled : false
    readonly property var wifiNets: (wifiDev && wifiDev.networks) ? wifiDev.networks.values : []
    readonly property var wifiActive: wifiNets.find(function(n) { return n && n.connected }) || null
    readonly property real wifiLevel: (wifiActive && wifiActive.signalStrength) || 0
    readonly property var btAdapter: (typeof Bluetooth !== "undefined" && Bluetooth) ? Bluetooth.defaultAdapter : null
    readonly property bool btOn: btAdapter ? btAdapter.enabled === true : false
    readonly property bool surfaceOpen: surface.length > 0
    property bool hoverLatch: false

    /**
     * False for the first seconds after the shell maps. A freshly mapped
     * layer surface may report a pointer position immediately, which the
     * window-level HoverHandler reads as a pill hover and latches the pill
     * open (issue #20). Latching only after boot settles filters that spurious
     * enter; a real hover during the window just expands late, harmlessly.
     */
    property bool bootSettled: false
    signal onboardingReady(string screenName)

    Timer {
        interval: 3000
        running: true
        onTriggered: {
            pill.bootSettled = true;
            pill.onboardingReady(pill.screenName);
        }
    }
    readonly property bool expanded: surfaceOpen || held || hoverLatch || trayOpen

    readonly property var toastNotif: Notifs.popupFor(screenName)
    readonly property bool toastActive: toastNotif !== null
    onToastNotifChanged: {
        if (toastNotif)
            lastToast = { id: toastNotif.id, appName: toastNotif.appName, summary: toastNotif.summary,
                body: toastNotif.body, image: toastNotif.image, appIcon: toastNotif.appIcon,
                desktopEntry: toastNotif.desktopEntry, urgency: toastNotif.urgency, actions: [] };
        markToastShown();
    }
    /** Keeps a closed toast readable for its short fade-out. Cleared at once. */
    property var lastToast: null

    /** A toast counts as presented only once its face is really the one up. */
    function markToastShown() {
        if (mode === "toast")
            Notifs.markPresented(toastNotif);
    }
    readonly property bool osdActive: osd.flashing
    readonly property bool cardActive: screenName.length > 0 && CardHost.output === screenName

    /**
     * Quick-record overlays belong only to the focused monitor the keybind
     * targeted, so a single chooser and a single countdown toast appear. The
     * standalone chooser is suppressed while the morphing recorder surface owns the
     * pill; the countdown toast yields to the surface too (the surface shows its
     * own in-bar countdown there).
     */
    readonly property bool quickHere: ScreenRec.quickMon === screenName
    readonly property bool quickChoosing: quickHere && ScreenRec.quickChoosing && !surfaceOpen
    readonly property bool quickCounting: quickHere && ScreenRec.counting && !recorderOpen

    readonly property real restW: 160 * s
    readonly property real restH: 38 * s
    readonly property real hoverPad: 20 * s
    readonly property real hoverW: hoverRow.implicitWidth * hoverRow.scale + 2 * hoverPad
    readonly property real hoverH: 58 * s
    readonly property real launcherW: 360 * s
    readonly property real launcherH: 332 * s
    readonly property real wallpaperW: 720 * s
    readonly property real wallpaperH: (wallpaperSearching ? 292 : 172) * s
    readonly property real powerW: 330 * s
    readonly property real powerH: 150 * s
    readonly property real mediaW: (Players.pickable.length > 1 ? 460 : 390) * s
    readonly property real mediaH: 150 * s
    readonly property real batteryW: 316 * s
    readonly property real wifiW: 272 * s
    readonly property real btW: 286 * s
    readonly property real settingsW: 392 * s
    readonly property real keybindsW: 430 * s
    readonly property real recorderW: 384 * s
    readonly property real sysmonW: 392 * s
    readonly property real diagnosticsW: 392 * s
    readonly property real agentsW: 280 * s
    /** Outer size per card kind; captures and recaps are as tall as their content. */
    readonly property size cardSize: {
        if (CardHost.shownKind === "storage")
            return Qt.size(340 * s, 84 * s);
        return Qt.size((CardHost.shownKind === "recap" ? 280 : 356) * s,
            (cardFace.item ? cardFace.item.implicitHeight : 60 * s) + 24 * s);
    }
    readonly property real appearanceW: 392 * s
    readonly property real displayW: 392 * s
    readonly property real inputW: 392 * s
    readonly property real lookW: 392 * s
    readonly property real idlelockW: 392 * s
    readonly property real fontpickerW: 360 * s
    readonly property real gettingStartedW: 472 * s
    readonly property real aiSetupW: 440 * s
    readonly property real toastW: 342 * s
    readonly property real quickChooseW: 344 * s
    readonly property real quickChooseH: 76 * s
    readonly property real quickCountW: 150 * s
    readonly property real quickCountH: 64 * s
    readonly property real dragOverW: 300 * s
    readonly property real dragOverH: 126 * s
    readonly property real restCorner: 18 * s
    readonly property real openCorner: 22 * s

    /**
     * Latch-once lazy load. Every surface sleeps in an inactive Loader until its
     * first open; the size and ame thunks below resolve items through here. The
     * ordering is the trick: flip `active` before any read of the loader, so the
     * calling binding never has the loader registered as a dep when the flip
     * fires mid-evaluation (that read-then-write would be a binding loop). The
     * write is idempotent and the Loader loads synchronously, so a first open
     * reads the real implicitHeight in the same evaluation and the morph target
     * is exact. Nothing ever deactivates a loaded surface.
     */
    function surfaceItem(ld) {
        ld.active = true;
        return ld.item;
    }

    /**
     * Single source of truth for every morphing surface, keyed by its `surface`
     * string. Each entry owns the surface's target size (a thunk so the geometry
     * it reads registers as a live dep of targetSize) and a thunk resolving the
     * surface item Ame anchors to while it is open (null = Ame falls back to the
     * pill's own hover or wake anchor). `mode`, `targetSize` and `ameSurface` all
     * derive from this, so adding a surface is one entry here plus its Loader —
     * no parallel ternary chains to keep in lockstep.
     */
    readonly property var surfaces: ({
        calendar:  { size: () => { const it = surfaceItem(ldCalendar); return Qt.size((it.implicitWidth > 0 ? it.implicitWidth : 282 * s) + 36 * s, it.implicitHeight + 32 * s); }, ame: () => surfaceItem(ldCalendar) },
        launcher:  { size: () => { surfaceItem(ldLauncher); return Qt.size(launcherW, launcherH); }, ame: () => surfaceItem(ldLauncher) },
        wallpaper: { size: () => { surfaceItem(ldWall); return Qt.size(wallpaperW, wallpaperH); }, ame: () => null },
        power:     { size: () => { surfaceItem(ldPower); return Qt.size(powerW, powerH); }, ame: () => surfaceItem(ldPower) },
        media:     { size: () => { surfaceItem(ldMedia); return Qt.size(mediaW, mediaH); }, ame: () => surfaceItem(ldMedia) },
        mixer:     { size: () => {
            const mixer = surfaceItem(ldMixer);
            return Qt.size((Theme.studio ? 480 : 93 * Math.max(4, mixer.faderCount)) * s,
                mixer.preferredPanelHeight);
        }, ame: () => surfaceItem(ldMixer) },
        link:      { size: () => { const it = surfaceItem(ldLink); return Qt.size(it.desiredW, it.implicitHeight + 26 * s); }, ame: () => surfaceItem(ldLink) },
        wifi:      { size: () => Qt.size(wifiW, surfaceItem(ldWifi).implicitHeight + 26 * s), ame: () => surfaceItem(ldWifi) },
        bt:        { size: () => Qt.size(btW, surfaceItem(ldBt).implicitHeight + 26 * s), ame: () => surfaceItem(ldBt) },
        battery:   { size: () => Qt.size(batteryW, surfaceItem(ldBattery).implicitHeight + 26 * s), ame: () => surfaceItem(ldBattery) },
        settings:  { size: () => Qt.size(settingsW, surfaceItem(ldSettings).implicitHeight + 29 * s), ame: () => surfaceItem(ldSettings) },
        keybinds:  { size: () => Qt.size(keybindsW, surfaceItem(ldKeybinds).implicitHeight + 29 * s), ame: () => surfaceItem(ldKeybinds) },
        recorder:  { size: () => Qt.size(recorderW, surfaceItem(ldRecorder).implicitHeight + 33 * s), ame: () => surfaceItem(ldRecorder) },
        sysmon:    { size: () => Qt.size(sysmonW, surfaceItem(ldSysmon).implicitHeight + 33 * s), ame: () => surfaceItem(ldSysmon) },
        cast:      { size: () => { const it = surfaceItem(ldCast); return Qt.size(it.implicitWidth, it.implicitHeight); }, ame: () => surfaceItem(ldCast) },
        diagnostics: { size: () => Qt.size(diagnosticsW, surfaceItem(ldDiagnostics).implicitHeight + 28 * s), ame: () => surfaceItem(ldDiagnostics) },
        agents:    { size: () => Qt.size(agentsW, surfaceItem(ldAgents).implicitHeight + 28 * s), ame: () => surfaceItem(ldAgents) },
        appearance: { size: () => Qt.size(appearanceW, surfaceItem(ldAppearance).implicitHeight + 29 * s), ame: () => surfaceItem(ldAppearance) },
        pillsettings: { size: () => Qt.size(displayW, surfaceItem(ldPillSettings).implicitHeight + 29 * s), ame: () => surfaceItem(ldPillSettings) },
        display:    { size: () => Qt.size(displayW, surfaceItem(ldDisplay).implicitHeight + 29 * s), ame: () => surfaceItem(ldDisplay) },
        input:      { size: () => Qt.size(inputW, surfaceItem(ldInput).implicitHeight + 29 * s), ame: () => surfaceItem(ldInput) },
        look:       { size: () => Qt.size(lookW, surfaceItem(ldLook).implicitHeight + 29 * s), ame: () => surfaceItem(ldLook) },
        idlelock:   { size: () => Qt.size(idlelockW, surfaceItem(ldIdlelock).implicitHeight + 29 * s), ame: () => surfaceItem(ldIdlelock) },
        "api-keys": { size: () => Qt.size(settingsW, surfaceItem(ldApiKeys).implicitHeight + 29 * s), ame: () => surfaceItem(ldApiKeys) },
        fontpicker: { size: () => Qt.size(fontpickerW, surfaceItem(ldFontpicker).implicitHeight + 29 * s), ame: () => surfaceItem(ldFontpicker) },
        "ai-setup": { size: () => Qt.size(aiSetupW, surfaceItem(ldAiSetup).implicitHeight + 29 * s), ame: () => surfaceItem(ldAiSetup) },
        "getting-started": { size: () => Qt.size(gettingStartedW, surfaceItem(ldGettingStarted).implicitHeight + 29 * s), ame: () => surfaceItem(ldGettingStarted) }
    })

    readonly property string mode: State.resolveMode({
        dragActive: dragActive,
        surface: surfaceOpen && surfaces[surface] !== undefined ? surface : "",
        quickChoosing: quickChoosing,
        quickCounting: quickCounting,
        osdActive: osdActive,
        toastActive: toastActive,
        trayOpen: trayOpen,
        cardActive: cardActive,
        held: held,
        hoverLatch: hoverLatch,
        hoverMode: hoverMode
    })

    /** Wallpaper file-drop state, live only while an image hovers the resting pill. */
    property bool dragActive: false
    property string dragName: ""
    property string dragStage: ""

    signal requestSurface(string name)
    signal requestClose()

    function performActivity(item) {
        const target = Activity.perform(item);
        if (target.length > 0)
            requestSurface(target);
    }

    /**
     * Forward an arrow-key nudge to the open mixer's targeted fader. Returns true
     * when the mixer is open and a fader consumed the step.
     */
    function mixerStep(deltaPct) {
        return (pill.mixerOpen && ldMixer.item) ? ldMixer.item.stepFocused(deltaPct) : false;
    }

    /**
     * Move the open mixer's keyboard focus across the fader row; `dir` is +1
     * (right) or -1 (left). No-op unless the mixer is open.
     */
    function mixerFocusMove(dir) {
        if (pill.mixerOpen && ldMixer.item)
            ldMixer.item.moveFocus(dir);
    }

    /**
     * Forward an arrow-key nudge to the open recorder's focused audio fader.
     * Returns true when the recorder is open and a revealed fader consumed it.
     */
    function recorderStep(deltaPct) {
        return (pill.recorderOpen && ldRecorder.item) ? ldRecorder.item.stepFocused(deltaPct) : false;
    }

    /**
     * Resolve which settings-family surface owns keyboard row navigation right
     * now: the category index or one of its morphing sub-surfaces. Returns null
     * when none of them is open.
     */
    function rowNavSurface() {
        if (pill.settingsOpen)
            return ldSettings.item;
        if (pill.appearanceOpen)
            return ldAppearance.item;
        if (pill.pillsettingsOpen)
            return ldPillSettings.item;
        if (pill.lookOpen)
            return ldLook.item;
        if (pill.inputOpen)
            return ldInput.item;
        if (pill.displayOpen)
            return ldDisplay.item;
        if (pill.idlelockOpen)
            return ldIdlelock.item;
        if (pill.apiKeysOpen)
            return ldApiKeys.item;
        if (pill.fontpickerOpen)
            return ldFontpicker.item;
        return null;
    }

    /**
     * Move the focused settings row by `dir` (+1 down, -1 up), carrying the soul
     * seam. Returns true when a settings-family surface is open and consumed it.
     */
    function settingsMove(dir) {
        var nav = pill.rowNavSurface();
        if (!nav)
            return false;
        nav.kbMove(dir);
        return true;
    }

    /**
     * Step the focused settings row's control: a segmented choice cycles by
     * `dir`, a toggle is set on (dir > 0) or off. Returns true when consumed.
     */
    function settingsAdjust(dir) {
        var nav = pill.rowNavSurface();
        if (!nav)
            return false;
        nav.kbAdjust(dir);
        return true;
    }

    /**
     * Activate the focused settings row: a toggle flips, a nav row opens its
     * sub-surface. Returns true when a settings-family surface is open.
     */
    function settingsActivate() {
        var nav = pill.rowNavSurface();
        if (!nav)
            return false;
        nav.kbActivate();
        return true;
    }

    /**
     * Slide the open keybinds list's focused row by `dir` (+1 down, -1 up),
     * carrying the soul seam. No-op unless the keybinds surface is open.
     */
    function keybindsMove(dir) {
        if (pill.keybindsOpen && ldKeybinds.item)
            ldKeybinds.item.move(dir);
    }

    /**
     * Enter on the open keybinds surface: arm chord capture on the focused row.
     * No-op unless the keybinds surface is open.
     */
    function keybindsActivate() {
        if (pill.keybindsOpen && ldKeybinds.item)
            ldKeybinds.item.activate();
    }

    readonly property bool keybindsListening: pill.keybindsOpen && ldKeybinds.item !== null && ldKeybinds.item.listening

    /**
     * A tile was picked in the standalone quick-record chooser. Screen with several
     * monitors flips to the inline sub-choice; otherwise each source kicks off its
     * resolver (which counts down once the target is ready) and the chooser closes.
     */
    function quickChooseSource(kind) {
        if (kind === "screen") {
            if (ScreenRec.monitors.length > 1) {
                ScreenRec.quickScreenChoosing = true;
                return;
            }
            ScreenRec.prepareScreen(pill.screenName);
        } else if (kind === "window") {
            ScreenRec.prepareWindow();
        }
        ScreenRec.quickChoosing = false;
        ScreenRec.quickScreenChoosing = false;
    }

    function quickPickMonitor(name) {
        ScreenRec.quickChoosing = false;
        ScreenRec.quickScreenChoosing = false;
        ScreenRec.prepareScreen(name);
    }

    /**
     * Step the open surface back one level when its header bar is clicked: a
     * settings sub-surface returns to the index, the font picker to appearance,
     * a keybinds form to its list, and any other surface dismisses to the hover
     * pill. Empty space in the body never triggers this.
     */
    function surfaceBack() {
        if (pill.pillsettingsOpen && ldPillSettings.item && ldPillSettings.item.controlsOpen) {
            ldPillSettings.item.showControls(false);
            return;
        }
        if (pill.keybindsOpen) {
            if (ldKeybinds.item && ldKeybinds.item.formOpen)
                ldKeybinds.item.closeForm();
            else
                pill.requestSurface("settings");
            return;
        }
        if (pill.fontpickerOpen) {
            pill.requestSurface("appearance");
            return;
        }
        if (pill.surface === "diagnostics" || pill.appearanceOpen || pill.displayOpen || pill.pillsettingsOpen
                || pill.inputOpen || pill.lookOpen || pill.idlelockOpen || pill.apiKeysOpen) {
            pill.requestSurface("settings");
            return;
        }
        pill.requestClose();
    }

    /**
     * Pop the open keybinds editor form back to the bind list. Returns true when a
     * form was open and dismissed, false otherwise so Escape closes the surface.
     */
    function keybindsBack() {
        if (pill.keybindsOpen && ldKeybinds.item && ldKeybinds.item.formOpen) {
            ldKeybinds.item.closeForm();
            return true;
        }
        return false;
    }

    /**
     * Slide the open wallpaper strip's focus by `dir` thumbs; +1 is right (older)
     * and -1 is left (newer). No-op unless the wallpaper surface is open.
     */
    function wallpaperMove(dir) {
        if (pill.wallpaperOpen && ldWall.item)
            ldWall.item.move(dir);
    }

    /**
     * Apply the wallpaper strip's focused thumb through wallpaper.sh. The
     * surface stays open so the pick can be iterated. No-op unless the
     * wallpaper surface is open.
     */
    function wallpaperActivate() {
        if (pill.wallpaperOpen && ldWall.item)
            ldWall.item.activate();
    }

    readonly property bool wallpaperSearching: pill.wallpaperOpen && ldWall.item !== null && ldWall.item.searching

    /**
     * Route the first printable keystroke over the open wallpaper strip into a
     * DuckDuckGo search seeded with that character. No-op unless the wallpaper
     * surface is open.
     */
    function wallpaperType(ch) {
        if (pill.wallpaperOpen && ldWall.item)
            ldWall.item.startSearch(ch);
    }

    /**
     * Slide the open power surface's keyboard focus by `dir` tiles; +1 is right
     * and -1 is left. No-op unless the power surface is open.
     */
    function powerMove(dir) {
        if (pill.powerOpen && ldPower.item)
            ldPower.item.move(dir);
    }

    /**
     * Enter pressed on the open power surface's focused tile: fires a safe tile
     * at once, latches a destructive tile's heat hold. Returns true when a tile
     * consumed the key. No-op (false) unless the power surface is open.
     */
    function powerPress() {
        return (pill.powerOpen && ldPower.item) ? ldPower.item.pressFocused() : false;
    }

    /**
     * Enter released on the open power surface: drains an unfinished destructive
     * hold so a key let go before the fill completes never confirms.
     */
    function powerRelease() {
        if (pill.powerOpen && ldPower.item)
            ldPower.item.releaseFocused();
    }

    onSurfaceOpenChanged: if (surfaceOpen) {
        if (quickHere && ScreenRec.quickChoosing) {
            ScreenRec.quickChoosing = false;
            ScreenRec.quickScreenChoosing = false;
        }
    }

    QtObject {
        id: clock
        readonly property var loc: Qt.locale("en_US")
        readonly property var now: sysClock.date
        readonly property string timeFormat: (Flags.time12h ? "h:mm" : "HH:mm")
            + (Flags.clockSeconds ? ":ss" : "")
            + (Flags.time12h ? " AP" : "")
        readonly property string hhmm: Qt.formatTime(now, timeFormat)
        readonly property string date: loc.toString(now, "ddd d MMM")
    }

    SystemClock {
        id: sysClock
        precision: Flags.clockSeconds ? SystemClock.Seconds : SystemClock.Minutes
    }

    readonly property real goalR: (mode === "rest" || mode === "hover") ? restCorner : openCorner

    /**
     * Target geometry for the non-surface morph modes. Surface sizes come from
     * the `surfaces` descriptor; these three are the pill's own modes that have no
     * surface item. Thunks so the properties they read register as live deps of
     * targetSize.
     */
    readonly property var modeSize: ({
        osd:   () => Qt.size(osd.desiredW, osd.desiredH),
        toast: () => Qt.size(toastW, toastFace.item ? toastFace.item.implicitHeight + 24 * s : restH),
        card:  () => cardSize,
        hover: () => Qt.size(hoverW, hoverH),
        quickChoose: () => Qt.size(quickChooseW, quickChooseH),
        quickCount:  () => Qt.size(quickCountW, quickCountH),
        dragOver:    () => Qt.size(dragOverW, dragOverH),
    })

    readonly property size targetSize: {
        const sf = surfaces[mode];
        if (sf)
            return sf.size();
        const f = modeSize[mode];
        return f ? f() : Qt.size(Math.max(restW, restRow.implicitWidth * restRow.scale + 36 * s), restH);
    }
    readonly property real targetW: targetSize.width
    readonly property real targetH: targetSize.height

    readonly property real goalW: Choreo.evenUp(targetW)
    readonly property real goalH: Math.ceil(targetH - 0.001)

    /**
     * Live choreography state, replaced as a whole once per frame. `stageW/H` is
     * the frame the shown face is laid out in: frozen while that face leaves,
     * then the new goal.
     */
    property var motion: Choreo.settled({ mode: "rest", w: 160, h: 38, r: 18 })
    property bool motionReady: false
    readonly property string face: motion.face
    readonly property real faceOpacity: Choreo.opacity(motion.reveal)
    readonly property real bridgeOpacity: Choreo.bridgeOpacity(motion.reveal)
    property real stageW: 160
    property real stageH: 38
    readonly property bool morphing: motionClock.running || manualMotion && !Choreo.atRest(motion, motionGoal())
    /** Tests step time themselves through advanceMotion. */
    property bool manualMotion: false

    width: 2 * Math.round(motion.w / 2)
    height: Math.round(motion.h)
    readonly property real morphRadius: Math.min(motion.r, height / 2)

    function motionGoal() { return { mode: mode, w: goalW, h: goalH, r: goalR }; }

    function syncStage() {
        if (motion.face !== mode || (stageW === goalW && stageH === goalH))
            return;
        const dx = (goalW - stageW) / 2;
        stageW = goalW;
        stageH = goalH;
        ame.rebase(dx);
    }

    function advanceMotion(dt) {
        const goal = motionGoal();
        const hop = (mode === "hover" || mode === "rest") && (lastMode === "hover" || lastMode === "rest");
        motion = Choreo.step(motion, goal, dt, {
            morph: (hop ? Motion.glide : Motion.morph) / 1000,
            out: Motion.contentOut / 1000,
            in: Motion.contentIn / 1000
        });
        syncStage();
        if (Choreo.atRest(motion, goal))
            motionClock.stop();
    }

    function wakeMotion() {
        if (!motionReady)
            return;
        syncStage();
        if (!manualMotion && !Choreo.atRest(motion, motionGoal()))
            motionClock.start();
    }

    /** Skip the fade-out: whatever was shown is already gone from view. */
    function dropFace() {
        motion = Object.assign({}, motion, { reveal: 0, hold: 0 });
        wakeMotion();
    }

    onGoalWChanged: wakeMotion()
    onGoalHChanged: wakeMotion()
    onGoalRChanged: wakeMotion()

    Component.onCompleted: {
        motion = Choreo.settled(motionGoal());
        motionReady = true;
        syncStage();
        syncAme();
    }

    FrameAnimation {
        id: motionClock
        onTriggered: pill.advanceMotion(frameTime)
    }

    /** 0 while the capsule is far from its goal, 1 once it arrives. */
    readonly property real morphCloseness: {
        const d = Math.max(Math.abs(width - goalW), Math.abs(height - goalH));
        return 1 - Math.min(1, d / (110 * s));
    }

    /** Mode before the current one; rest and peek get the shorter glide. */
    property string lastMode: "rest"
    property string currentMode: "rest"

    onModeChanged: {
        markToastShown();
        lastMode = currentMode;
        currentMode = mode;
        if (mode !== "hover") {
            soulTarget = "";
            soulWsIndex = -1;
        }
        wakeMotion();
        syncAme();
    }
    onFaceChanged: {
        syncAme();
        if (face !== "toast")
            lastToast = toastActive ? lastToast : null;
    }

    property string soulTarget: ""
    property int soulWsIndex: -1

    Rectangle {
        id: bud
        readonly property bool shown: pill.mode === "hover" && pill.hasMedia
        property real budR: (budArea.containsMouse ? 15 : 12) * pill.s
        width: budR * 2
        height: budR * 2
        radius: budR
        x: pill.width - budR
        anchors.verticalCenter: parent.verticalCenter
        visible: opacity > 0.01
        property real presence: pill.hasMedia ? 1 : 0
        Behavior on presence { NumberAnimation { duration: Motion.contentIn } }
        opacity: pill.face === "hover" ? pill.faceOpacity * presence : 0
        border.width: 1
        border.color: Theme.border
        gradient: Gradient {
            GradientStop { position: 0.0; color: Theme.cardTop }
            GradientStop { position: 1.0; color: Theme.cardBot }
        }
        Behavior on budR { NumberAnimation { duration: Motion.fast; easing.type: Motion.easeStandard } }

        Canvas {
            id: budBead
            anchors.centerIn: parent
            anchors.horizontalCenterOffset: 3 * pill.s
            width: 18 * pill.s
            height: 18 * pill.s
            onPaint: {
                const ctx = getContext("2d");
                ctx.reset();
                const c = width / 2;
                const R = (budArea.containsMouse ? 5.2 : 4) * pill.s;
                const hg = ctx.createRadialGradient(c - R * 0.32, c - R * 0.38, 0, c, c, R);
                hg.addColorStop(0, Theme.flameInk);
                hg.addColorStop(0.55, Theme.vermLit);
                hg.addColorStop(0.92, Theme.verm);
                hg.addColorStop(1, Theme.flameEmber);
                ctx.beginPath();
                ctx.arc(c, c, R, 0, 7);
                ctx.fillStyle = hg;
                ctx.fill();
                ctx.beginPath();
                ctx.ellipse(c - R * 0.62, c - R * 0.66, R * 0.6, R * 0.36);
                ctx.fillStyle = "rgba(255,246,240,0.6)";
                ctx.fill();
            }
        }

        MouseArea {
            id: budArea
            anchors.fill: parent
            enabled: bud.shown
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: pill.requestSurface("media")
            onContainsMouseChanged: budBead.requestPaint()
        }
    }

    /**
     * Computed in the shader, so it costs no offscreen buffer and can stay on
     * through a morph instead of popping off and back.
     */
    RectangularShadow {
        anchors.fill: body
        radius: body.radius
        blur: 20 * pill.s
        offset.y: 3 * pill.s
        color: Qt.rgba(0, 0, 0, Theme.shadowOpacity)
    }

    Rectangle {
        id: body
        anchors.fill: parent

        radius: pill.morphRadius
        border.width: 1
        border.color: Theme.border
        gradient: Gradient {
            GradientStop { position: 0.0; color: Theme.cardTop }
            GradientStop { position: 1.0; color: Theme.cardBot }
        }

        Rectangle {
            anchors.top: parent.top
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.topMargin: 1
            anchors.leftMargin: body.radius * 0.6
            anchors.rightMargin: body.radius * 0.6
            height: 1
            color: Theme.sheen
        }
    }

    /**
     * Rest anchor for Ame: the clock icon centre, in stage coordinates. The bead
     * condenses here before it moves.
     */
    readonly property point wakePoint: Qt.point(
        (stageW - restRow.implicitWidth * restRow.scale) / 2 + 7.5 * s * restRow.scale, restH / 2)

    /**
     * Bead target while hovered. soulTarget is a sticky key written by the hover
     * sources: the bead parks on the last focused dot or icon and glides to the
     * next, so crossing a gap between targets doesn't snap it back to the active
     * workspace. The row width is voided so the anchor stays live as it relayouts.
     */
    readonly property point soulPoint: {
        void pill.stageW;
        void hoverRow.width;
        const drop = 12 * pill.s;
        const target = soulTarget === "wifi" ? wifiIcon : soulTarget === "bt" ? btIcon
            : soulTarget === "battery" ? batteryIcon : soulTarget === "inbox" ? inboxIcon
            : soulTarget === "mixer" ? mixerIcon : soulTarget === "power" ? powerIcon
            : soulTarget === "settings" ? settingsIcon : soulTarget === "recorder" ? recorderIcon
            : soulTarget === "sysmon" ? sysmonIcon : null;
        if (target && target.visible) {
            void target.x;
            void target.parent.x;
            void statusRow.x;
            void hoverRow.x;
            void hoverRow.scale;
            return target.mapToItem(hover, target.width / 2, target.height + drop * 0.55);
        }
        if (soulTarget === "ws" && soulWsIndex >= 0) {
            void ws.activeName;
            void ws.width;
            const p = ws.mapToItem(hover, ws.slotCenterX(soulWsIndex), ws.height / 2);
            return Qt.point(p.x, p.y + drop);
        }
        return ws.mapToItem(hover, ws.activeDotPoint.x, ws.activeDotPoint.y + drop);
    }

    /**
     * Which open surface owns Ame's anchor. Each surface exports its own
     * `ameForm`/`amePoint`; the pill picks the open surface's `ame` from the
     * descriptor and maps it. Null = nothing open (or a surface with no anchor,
     * e.g. wallpaper), so Ame falls back to the pill's own hover/wake anchor.
     */
    readonly property var ameSurface: (surfaceOpen && surfaces[surface] !== undefined)
        ? surfaces[surface].ame() : null

    readonly property string liveAmeForm: ameSurface ? ameSurface.ameForm
        : (mode === "hover" ? "soul" : "off")
    readonly property point liveAmePoint: ameSurface
        ? Qt.point(ameSurface.x + ameSurface.amePoint.x, ameSurface.y + ameSurface.amePoint.y)
        : (mode === "hover" ? soulPoint : wakePoint)
    /** Anchors are trustworthy only once the face they belong to is appearing. */
    readonly property bool ameReady: face === mode && faceOpacity > 0.35
    onLiveAmeFormChanged: syncAme()
    onLiveAmePointChanged: syncAme()
    onAmeReadyChanged: syncAme()

    /**
     * Between two faces the flame waits where it was, then flies once the new
     * anchor is laid out. With nowhere to go it leaves at once.
     */
    function syncAme() {
        if (!motionReady)
            return;
        if (ameReady) {
            ame.point = liveAmePoint;
            ame.form = liveAmeForm;
        } else if (mode !== "hover" && !ameSurface) {
            ame.form = "off";
        }
    }

    /**
     * Extra input width past the pill's right edge while the media bud sticks
     * out there, so the window mask covers the bud's outer half. pill.hovered is
     * fed by HoverHandlers in shell.qml. Always-visible mode uses a window-level
     * handler because its input mask is limited to the pill (and bud); hover mode
     * targets the pill itself because the same mask also contains the reveal edge.
     * This sidesteps per-item hover flicker from child MouseAreas and the centred
     * width morph.
     */
    readonly property real inputPadRight: bud.shown ? bud.budR + 2 * s : 0

    onHoveredChanged: {
        if (hovered) {
            if (bootSettled)
                hoverLatch = true;
            graceTimer.stop();
        } else {
            graceTimer.restart();
        }
    }

    Timer {
        id: graceTimer
        interval: 300
        onTriggered: {
            if (pill.morphCloseness < 0.95) {
                graceTimer.restart();
                return;
            }
            pill.hoverLatch = false;
        }
    }

    TapHandler {
        enabled: !pill.trayOpen && (pill.mode === "rest" || pill.mode === "hover")
        gesturePolicy: TapHandler.WithinBounds
        onTapped: pill.pinned = !pill.pinned
    }

    function localPath(url) {
        var s = String(url);
        if (s.indexOf("file://") === 0)
            s = s.substring(7);
        return decodeURIComponent(s);
    }

    readonly property var wallpaperDropExt: /\.(png|jpe?g|webp)$/i
    property var wallpaperDropQueue: []
    property bool wallpaperDropSucceeded: false
    property bool wallpaperDropFailed: false

    function wallpaperDropPaths(urls) {
        var out = [];
        for (var i = 0; i < urls.length; i++)
            if (pill.wallpaperDropExt.test(String(urls[i])))
                out.push(pill.localPath(urls[i]));
        return out;
    }

    function dropLabel(urls) {
        var p = pill.localPath(urls.length ? urls[0] : "");
        return p.substring(p.lastIndexOf("/") + 1).replace(pill.wallpaperDropExt, "");
    }

    function startWallpaperDrop(sourcePath) {
        pill.dragName = sourcePath.substring(sourcePath.lastIndexOf("/") + 1).replace(pill.wallpaperDropExt, "");
        var context = Walls.contextArgs();
        dropWallpaperProc.command = [
            "bash", "-c",
            "set -eu; dir=$1; src=$2; script=$3; focused=$4; outputs=$5; "
            + "mkdir -p -- \"$dir\"; dest=\"$dir/${src##*/}\"; "
            + "if [ \"$src\" != \"$dest\" ]; then cp -f -- \"$src\" \"$dest\"; fi; "
            + "exec bash \"$script\" set \"$dest\" \"\" \"$focused\" \"$outputs\"",
            "sparrow-wallpaper-drop", Walls.wpDir, sourcePath, Walls.setScript, context[0], context[1]
        ];
        dropWallpaperProc.running = true;
    }

    function runNextWallpaperDrop() {
        if (pill.wallpaperDropQueue.length === 0) {
            pill.dragStage = pill.wallpaperDropSucceeded
                ? (pill.wallpaperDropFailed ? "partial" : "done") : "fail";
            (pill.wallpaperDropSucceeded ? dropDoneTimer : dropBadTimer).restart();
            return;
        }
        pill.startWallpaperDrop(pill.wallpaperDropQueue.shift());
    }

    Process {
        id: dropWallpaperProc
        stderr: StdioCollector {
            onStreamFinished: if (this.text.trim().length > 0)
                console.warn("Sparrow wallpaper drop:", this.text.trim());
        }
        onExited: function(exitCode) {
            if (exitCode === 0) {
                pill.wallpaperDropSucceeded = true;
                Walls.refresh();
            } else {
                pill.wallpaperDropFailed = true;
            }
            pill.runNextWallpaperDrop();
        }
    }

    Timer {
        id: dropDoneTimer
        interval: 1100
        onTriggered: {
            pill.dragActive = false;
            pill.dragStage = "";
        }
    }

    Timer {
        id: dropBadTimer
        interval: 1300
        onTriggered: {
            pill.dragActive = false;
            pill.dragStage = "";
        }
    }

    /**
     * File drops land only on the resting pill; an open surface turns the pill
     * into a fullscreen modal that swallows the drag before it can start.
     * Image drops are imported into Sparrow's configured wallpaper directory
     * and applied through the same wallpaper backend as the picker and keybind.
     */
    DropArea {
        anchors.fill: parent
        enabled: !pill.surfaceOpen && !pill.trayOpen && pill.dragStage !== "applying"
            && pill.dragStage !== "done" && pill.dragStage !== "partial"
        keys: ["text/uri-list"]
        onEntered: (drag) => {
            drag.acceptProposedAction();
            pill.dragActive = true;
            pill.dragStage = pill.wallpaperDropPaths(drag.urls).length > 0 ? "hover" : "bad";
            pill.dragName = pill.dropLabel(drag.urls);
        }
        onExited: {
            if (pill.dragStage === "hover" || pill.dragStage === "bad") {
                pill.dragActive = false;
                pill.dragStage = "";
            }
        }
        onDropped: (drop) => {
            drop.acceptProposedAction();
            var files = pill.wallpaperDropPaths(drop.urls);
            if (files.length === 0) {
                pill.dragActive = true;
                pill.dragStage = "bad";
                pill.dragName = pill.dropLabel(drop.urls);
                dropBadTimer.restart();
                return;
            }
            pill.dragActive = true;
            pill.dragStage = "applying";
            pill.wallpaperDropQueue = files;
            pill.wallpaperDropSucceeded = false;
            pill.wallpaperDropFailed = false;
            pill.runNextWallpaperDrop();
        }
    }

    /**
     * Everything that belongs inside the capsule. It clips only in motion: at
     * rest, tooltips may hang below the edge. The media bud, the shadow and the
     * swipe mask in shell.qml stay outside.
     */
    Item {
        id: contentClip
        anchors.fill: parent
        clip: pill.morphing

    Ame {
        id: ame
        x: (pill.width - width) / 2
        width: pill.stageW
        height: pill.stageH
        s: pill.s
        form: "off"
        heat: (pill.powerOpen && ldPower.item) ? ldPower.item.holdProgress : 0
        wake: pill.wakePoint
        wickDir: pill.powerOpen ? 1 : -1
    }

    // A compact, top-anchored clock carries the handoff while full-size faces
    // are too faint or the incoming layout is still waiting for room.
    Text {
        anchors.top: parent.top
        anchors.topMargin: 7 * pill.s
        anchors.horizontalCenter: parent.horizontalCenter
        z: 1
        opacity: pill.bridgeOpacity
        visible: opacity > 0
        text: clock.hhmm
        color: Theme.secondaryText
        font.family: Theme.font
        font.pixelSize: Theme.px(12, pill.s, 10)
        font.weight: Font.DemiBold
        font.features: { "tnum": 1 }
        Accessible.ignored: true
    }

    /** Wallpaper-drop face: corner brackets frame the image and its apply status. */
    PillFace {
        id: dragOverView
        host: pill
        face: "dragOver"
        insetX: 11 * pill.s
        insetY: 11 * pill.s

        readonly property color accent: (pill.dragStage === "bad" || pill.dragStage === "fail" || pill.dragStage === "partial") ? Theme.danger : Theme.vermLit
        readonly property real brLen: 15 * pill.s
        readonly property real brThick: 2 * pill.s

        Repeater {
            model: [[0, 0], [1, 0], [0, 1], [1, 1]]
            delegate: Item {
                id: corner
                required property var modelData
                readonly property bool rightSide: modelData[0] === 1
                readonly property bool bottomSide: modelData[1] === 1
                x: rightSide ? dragOverView.width - dragOverView.brLen : 0
                y: bottomSide ? dragOverView.height - dragOverView.brLen : 0
                width: dragOverView.brLen
                height: dragOverView.brLen

                Rectangle {
                    width: dragOverView.brLen
                    height: dragOverView.brThick
                    radius: dragOverView.brThick / 2
                    color: dragOverView.accent
                    anchors.top: corner.bottomSide ? undefined : parent.top
                    anchors.bottom: corner.bottomSide ? parent.bottom : undefined
                    anchors.left: corner.rightSide ? undefined : parent.left
                    anchors.right: corner.rightSide ? parent.right : undefined
                }
                Rectangle {
                    width: dragOverView.brThick
                    height: dragOverView.brLen
                    radius: dragOverView.brThick / 2
                    color: dragOverView.accent
                    anchors.top: corner.bottomSide ? undefined : parent.top
                    anchors.bottom: corner.bottomSide ? parent.bottom : undefined
                    anchors.left: corner.rightSide ? undefined : parent.left
                    anchors.right: corner.rightSide ? parent.right : undefined
                }
            }
        }

        Column {
            anchors.centerIn: parent
            width: parent.width - 44 * pill.s
            spacing: 7 * pill.s

            Item {
                anchors.horizontalCenter: parent.horizontalCenter
                width: 26 * pill.s
                height: 26 * pill.s

                GlyphIcon {
                    id: dragGlyph
                    anchors.fill: parent
                    stroke: 2
                    color: dragOverView.accent
                    name: (pill.dragStage === "bad" || pill.dragStage === "fail" || pill.dragStage === "partial") ? "close"
                        : (pill.dragStage === "applying" ? "reboot"
                        : (pill.dragStage === "done" ? "check" : "download"))

                    RotationAnimation on rotation {
                        running: pill.dragStage === "applying"
                        loops: Animation.Infinite
                        from: 0
                        to: 360
                        duration: 900
                    }
                    onNameChanged: if (pill.dragStage !== "applying") rotation = 0
                }
            }

            Text {
                anchors.horizontalCenter: parent.horizontalCenter
                text: pill.dragStage === "bad" ? "Wallpaper images only"
                    : (pill.dragStage === "fail" ? "Couldn't set wallpaper"
                    : (pill.dragStage === "partial" ? "Some images failed"
                    : (pill.dragStage === "applying" ? "Setting wallpaper"
                    : (pill.dragStage === "done" ? "Wallpaper set" : "Drop to set wallpaper"))))
                color: Theme.cream
                font.family: Theme.font
                font.pixelSize: 13 * pill.s
                font.weight: Font.Medium
            }

            Text {
                anchors.horizontalCenter: parent.horizontalCenter
                width: parent.width
                horizontalAlignment: Text.AlignHCenter
                text: pill.dragName
                color: Theme.subtle
                font.family: Theme.font
                font.pixelSize: 11 * pill.s
                elide: Text.ElideMiddle
                maximumLineCount: 1
            }
        }
    }

    PillFace {
        id: rest
        host: pill
        face: "rest"

        Row {
            id: restRow
            objectName: "pillRestRow"
            anchors.centerIn: parent
            spacing: 9 * pill.s
            scale: pill.fitRow(implicitWidth, 36 * pill.s)
            Item {
                id: restClock
                objectName: "pillRestClock"
                anchors.verticalCenter: parent.verticalCenter
                width: 15 * pill.s
                height: 18 * pill.s

                /** Audio leaving the speakers flips the clock glyph over to the live waveform. */
                readonly property bool barsOn: Flags.musicViz && Cava.active

                GlyphIcon {
                    anchors.centerIn: parent
                    opacity: !restClock.barsOn ? 1 : 0
                    width: 17 * pill.s
                    height: 17 * pill.s
                    name: "clock"
                    color: Theme.cream
                    stroke: 1.7
                    Behavior on opacity { NumberAnimation { duration: Motion.standard; easing.type: Motion.easeStandard } }
                }

                MusicBars {
                    id: musicBars
                    anchors.horizontalCenter: parent.horizontalCenter
                    anchors.bottom: parent.bottom
                    anchors.bottomMargin: 4 * pill.s
                    s: pill.s
                    opacity: restClock.barsOn ? 1 : 0
                    scale: restClock.barsOn ? 1 : 0.7
                    Behavior on opacity { NumberAnimation { duration: Motion.standard; easing.type: Motion.easeStandard } }
                    Behavior on scale { NumberAnimation { duration: Motion.standard; easing.type: Motion.easeStandard } }
                }
            }
            Text {
                objectName: "pillRestTime"
                anchors.verticalCenter: parent.verticalCenter
                text: clock.hhmm
                color: Theme.cream
                font.family: Theme.font
                font.pixelSize: 16 * pill.s
                font.weight: Font.DemiBold
                font.features: { "tnum": 1 }
            }
            Text {
                anchors.verticalCenter: parent.verticalCenter
                visible: pill.restModules.weather && Weather.ready
                text: Weather.tempNow + "°"
                color: Theme.secondaryText
                font.family: Theme.font
                font.pixelSize: 12.5 * pill.s
                MouseArea {
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: pill.requestSurface("calendar")
                }
            }
            Text {
                anchors.verticalCenter: parent.verticalCenter
                visible: (batteryIcon.shown && (pill.restModules.battery || batteryIcon.low))
                    || pill.peripheralWarning
                text: (pill.peripheralWarning ? Math.min(Peripherals.lowestPct, Battery.pct)
                    : batteryIcon.peripheral ? Peripherals.pct(batteryIcon.peripheral) : Battery.pct) + "%"
                color: batteryIcon.low || pill.peripheralWarning ? Theme.danger : Theme.secondaryText
                font.family: Theme.font
                font.pixelSize: 13 * pill.s
                MouseArea {
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: pill.requestSurface("battery")
                }
            }
            Repeater {
                model: pill.restActivity
                ActivityChip {
                    required property var modelData
                    anchors.verticalCenter: parent ? parent.verticalCenter : undefined
                    item: modelData
                    s: pill.s
                    interactive: pill.mode === "rest"
                    onActivated: pill.performActivity(modelData)
                }
            }
        }
    }

    PillFace {
        id: hover
        host: pill
        face: "hover"
        // The row must keep its implicit width: it is the peek's morph target.
        visible: true

        readonly property bool live: pill.mode === "hover" && pill.face === "hover"

        Row {
            id: hoverRow
            objectName: "pillExpandedRow"
            scale: pill.fitRow(implicitWidth, 2 * pill.hoverPad)
            anchors.centerIn: parent
            spacing: 20 * pill.s

            Workspaces {
                id: ws
                anchors.verticalCenter: parent.verticalCenter
                width: implicitWidth
                screenName: pill.screenName
                s: pill.s
                gap: 8 * pill.s
                enabled: hover.live
                onHoverIndexChanged: if (hoverIndex >= 0) {
                    pill.soulTarget = "ws";
                    pill.soulWsIndex = hoverIndex;
                }
            }

            Rectangle {
                anchors.verticalCenter: parent.verticalCenter
                width: 1
                height: 22 * pill.s
                color: Theme.hair
            }

            Item {
                anchors.verticalCenter: parent.verticalCenter
                width: hoverClock.implicitWidth
                height: hoverClock.implicitHeight

                Column {
                    id: hoverClock
                    anchors.centerIn: parent
                    spacing: 2 * pill.s
                    Text {
                        anchors.horizontalCenter: parent.horizontalCenter
                        text: clock.hhmm
                        color: Theme.cream
                        font.family: Theme.font
                        font.pixelSize: 18 * pill.s
                        font.weight: Font.DemiBold
                        font.features: { "tnum": 1 }
                    }
                    Text {
                        anchors.horizontalCenter: parent.horizontalCenter
                        text: clock.date
                        color: Theme.isLight ? Theme.secondaryText : Theme.dim
                        font.family: Theme.font
                        font.pixelSize: 8.5 * pill.s
                        font.weight: Font.Medium
                        font.capitalization: Font.AllUppercase
                        font.letterSpacing: 1.6 * pill.s
                    }
                }

                MouseArea {
                    anchors.centerIn: parent
                    width: hoverClock.implicitWidth + 22 * pill.s
                    height: hoverClock.implicitHeight + 10 * pill.s
                    enabled: hover.live
                    cursorShape: Qt.PointingHandCursor
                    onClicked: pill.requestSurface("calendar")
                }
            }

            Rectangle {
                anchors.verticalCenter: parent.verticalCenter
                width: 1
                height: 22 * pill.s
                color: Theme.hair
            }

            Row {
                id: statusRow
                anchors.verticalCenter: parent.verticalCenter
                spacing: 12 * pill.s

                Row {
                    id: weatherGlance
                    anchors.verticalCenter: parent.verticalCenter
                    visible: pill.expandedModules.weather && Weather.ready
                    spacing: 5 * pill.s

                    HoverHandler {
                        cursorShape: Qt.PointingHandCursor
                        enabled: hover.live
                    }
                    TapHandler {
                        enabled: hover.live
                        onTapped: pill.requestSurface("calendar")
                    }

                    GlyphIcon {
                        anchors.verticalCenter: parent.verticalCenter
                        width: 16 * pill.s
                        height: 16 * pill.s
                        name: Weather.glyphFor(Weather.codeNow, Weather.isDay)
                        color: Theme.subtle
                        stroke: 1.8
                    }

                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: Weather.tempNow + "°"
                        color: Theme.secondaryText
                        font.family: Theme.font
                        font.pixelSize: 12.5 * pill.s
                        font.weight: Font.Medium
                        font.features: { "tnum": 1 }
                    }
                }

                Tray {
                    id: systemTray
                    anchors.verticalCenter: parent.verticalCenter
                    s: pill.s
                    popupLayer: pill.trayLayer
                    pillBody: pill
                    menuOpen: pill.trayOpen
                    allowed: pill.expandedModules.tray
                    enabled: hover.live && allowed
                    onRequestMenu: pill.requestTray(systemTray)
                    onDismissMenu: pill.requestTrayClose()
                }

                Row {
                    anchors.verticalCenter: parent.verticalCenter
                    visible: pill.expandedActivity.length > 0
                    // Each chip's hit area reaches 4px out; 8px keeps them apart.
                    spacing: 8 * pill.s

                    Repeater {
                        model: pill.expandedActivity
                        ActivityChip {
                            required property var modelData
                            anchors.verticalCenter: parent ? parent.verticalCenter : undefined
                            item: modelData
                            s: pill.s
                            interactive: hover.live
                            onActivated: pill.performActivity(modelData)
                        }
                    }
                }

                Row {
                    anchors.verticalCenter: parent.verticalCenter
                    visible: pill.wifiShown || pill.bluetoothShown || pill.peripheralWarning || pill.batteryShown
                    spacing: 12 * pill.s

                    Item {
                        id: wifiIcon
                        onVisibleChanged: if (!visible && pill.soulTarget === "wifi") pill.soulTarget = ""
                        anchors.verticalCenter: parent.verticalCenter
                        visible: pill.wifiShown
                        width: 15 * pill.s
                        height: 15 * pill.s

                        WifiGlyph {
                            anchors.centerIn: parent
                            s: pill.s
                            level: pill.wifiLevel
                            on: pill.wifiOn
                            stroke: 1.7
                        }

                        MouseArea {
                            id: wifiArea
                            anchors.fill: parent
                            anchors.margins: -6 * pill.s
                            hoverEnabled: true
                            enabled: hover.live && wifiIcon.visible
                            acceptedButtons: Qt.LeftButton | Qt.RightButton
                            cursorShape: Qt.PointingHandCursor
                            onClicked: (e) => {
                                if (e.button === Qt.RightButton) {
                                    if (typeof Networking !== "undefined" && Networking)
                                        Networking.wifiEnabled = !Networking.wifiEnabled;
                                    return;
                                }
                                pill.requestSurface("wifi");
                            }
                            onContainsMouseChanged: if (containsMouse) pill.soulTarget = "wifi"
                        }
                    }

                    Item {
                        id: btIcon
                        onVisibleChanged: if (!visible && pill.soulTarget === "bt") pill.soulTarget = ""
                        anchors.verticalCenter: parent.verticalCenter
                        visible: pill.bluetoothShown || pill.peripheralWarning
                        width: (pill.bluetoothShown ? 15 * pill.s : 0)
                            + (pill.peripheralWarning ? btLowPct.implicitWidth + (pill.bluetoothShown ? 4 * pill.s : 0) : 0)
                        height: 15 * pill.s

                        GlyphIcon {
                            anchors.left: parent.left
                            anchors.verticalCenter: parent.verticalCenter
                            width: 15 * pill.s
                            height: 15 * pill.s
                            visible: pill.bluetoothShown
                            name: "bluetooth"
                            color: btArea.containsMouse ? Theme.cream
                                : (Peripherals.connectedCount > 0 ? Theme.vermLit
                                : (pill.btOn ? Theme.iconDim : Qt.alpha(Theme.iconDim, 0.4)))
                            stroke: 1.7
                        }

                        Text {
                            id: btLowPct
                            anchors.right: parent.right
                            anchors.verticalCenter: parent.verticalCenter
                            visible: pill.peripheralWarning
                            text: Peripherals.lowestPct + "%"
                            color: Theme.vermLit
                            font.family: Theme.font
                            font.pixelSize: 11 * pill.s
                            font.weight: Font.DemiBold
                            font.features: { "tnum": 1 }
                        }

                        MouseArea {
                            id: btArea
                            anchors.fill: parent
                            anchors.margins: -6 * pill.s
                            hoverEnabled: true
                            enabled: hover.live && btIcon.visible
                            acceptedButtons: Qt.LeftButton | Qt.RightButton
                            cursorShape: Qt.PointingHandCursor
                            onClicked: (e) => {
                                if (e.button === Qt.RightButton) {
                                    if (pill.bluetoothShown)
                                        pill.btAdapter.enabled = !pill.btAdapter.enabled;
                                    return;
                                }
                                pill.requestSurface(pill.bluetoothShown ? "bt" : "battery");
                            }
                            onContainsMouseChanged: if (containsMouse) pill.soulTarget = "bt"
                        }
                    }

                    Item {
                        id: batteryIcon
                        onVisibleChanged: if (!visible && pill.soulTarget === "battery") pill.soulTarget = ""
                        objectName: "batteryEntry"
                        anchors.verticalCenter: parent.verticalCenter
                        /** System battery, else the weakest reporting peripheral. */
                        readonly property var peripheral: Battery.present ? null : Peripherals.weakest
                        readonly property bool shown: Battery.present || peripheral !== null
                        readonly property bool low: Battery.present ? Battery.low
                            : peripheral !== null && Peripherals.pct(peripheral) <= Peripherals.lowAt
                        visible: pill.batteryShown
                        width: battRow.implicitWidth
                        height: 17 * pill.s

                        Row {
                            id: battRow
                            anchors.centerIn: parent
                            spacing: 3 * pill.s

                            GlyphIcon {
                                anchors.verticalCenter: parent.verticalCenter
                                visible: batteryIcon.peripheral !== null
                                width: 13 * pill.s
                                height: width
                                name: batteryIcon.peripheral ? Peripherals.glyphFor(batteryIcon.peripheral) : ""
                                color: batteryIcon.low ? Theme.danger : Theme.secondaryText
                                stroke: 1.7
                            }
                            Text {
                                id: battPct
                                anchors.verticalCenter: parent.verticalCenter
                                text: (batteryIcon.peripheral ? Peripherals.pct(batteryIcon.peripheral) : Battery.pct) + "%"
                                color: batteryIcon.low ? Theme.danger : (Battery.charging ? Theme.flameGlow : Theme.secondaryText)
                                font.family: Theme.font
                                font.pixelSize: 13 * pill.s
                                font.weight: Battery.charging ? Font.DemiBold : Font.Medium
                                font.features: { "tnum": 1 }
                            }
                        }

                        MouseArea {
                            id: batteryArea
                            anchors.fill: parent
                            anchors.margins: -6 * pill.s
                            hoverEnabled: true
                            enabled: hover.live && batteryIcon.visible
                            cursorShape: Qt.PointingHandCursor
                            onClicked: pill.requestSurface("battery")
                            onContainsMouseChanged: if (containsMouse) pill.soulTarget = "battery"
                        }
                    }
                }

                Item {
                    id: inboxIcon
                    onVisibleChanged: if (!visible && pill.soulTarget === "inbox") pill.soulTarget = ""
                    visible: pill.expandedModules.inbox
                    anchors.verticalCenter: parent.verticalCenter
                    width: 17 * pill.s
                    height: 17 * pill.s

                    GlyphIcon {
                        anchors.fill: parent
                        name: "inbox"
                        color: inboxArea.containsMouse ? Theme.cream : Theme.iconDim
                        stroke: 1.7
                    }

                    Rectangle {
                        visible: Notifs.unread > 0 && Notifs.missedCount === 0
                        anchors.top: parent.top
                        anchors.right: parent.right
                        anchors.topMargin: -2 * pill.s
                        anchors.rightMargin: -2 * pill.s
                        width: 5 * pill.s
                        height: 5 * pill.s
                        radius: width / 2
                        color: Theme.flameGlow
                    }

                    MouseArea {
                        id: inboxArea
                        anchors.fill: parent
                        anchors.margins: -6 * pill.s
                        hoverEnabled: true
                        enabled: hover.live && inboxIcon.visible
                        cursorShape: Qt.PointingHandCursor
                        onClicked: pill.requestSurface("link")
                        onContainsMouseChanged: if (containsMouse) pill.soulTarget = "inbox"
                    }
                }

                Item {
                    id: mixerIcon
                    onVisibleChanged: if (!visible && pill.soulTarget === "mixer") pill.soulTarget = ""
                    visible: pill.expandedModules.mixer
                    anchors.verticalCenter: parent.verticalCenter
                    width: 17 * pill.s
                    height: 17 * pill.s

                    GlyphIcon {
                        anchors.fill: parent
                        name: "mixer"
                        color: mixerArea.containsMouse ? Theme.cream : Theme.iconDim
                        stroke: 1.7
                    }

                    MouseArea {
                        id: mixerArea
                        objectName: "pillMixerButton"
                        anchors.fill: parent
                        anchors.margins: -6 * pill.s
                        hoverEnabled: true
                        enabled: hover.live && mixerIcon.visible
                        cursorShape: Qt.PointingHandCursor
                        onClicked: pill.requestSurface("mixer")
                        onContainsMouseChanged: if (containsMouse) pill.soulTarget = "mixer"
                    }
                }

                Item {
                    id: sysmonIcon
                    onVisibleChanged: if (!visible && pill.soulTarget === "sysmon") pill.soulTarget = ""
                    visible: pill.expandedModules.system
                    anchors.verticalCenter: parent.verticalCenter
                    width: 17 * pill.s
                    height: 17 * pill.s

                    GlyphIcon {
                        anchors.fill: parent
                        name: "monitor"
                        color: sysmonArea.containsMouse ? Theme.cream : Theme.iconDim
                        stroke: 1.7
                    }

                    MouseArea {
                        id: sysmonArea
                        anchors.fill: parent
                        anchors.margins: -6 * pill.s
                        hoverEnabled: true
                        enabled: hover.live && sysmonIcon.visible
                        cursorShape: Qt.PointingHandCursor
                        onClicked: pill.requestSurface("sysmon")
                        onContainsMouseChanged: if (containsMouse) pill.soulTarget = "sysmon"
                    }
                }

                Item {
                    id: recorderIcon
                    onVisibleChanged: if (!visible && pill.soulTarget === "recorder") pill.soulTarget = ""
                    visible: pill.expandedModules.recorder
                    anchors.verticalCenter: parent.verticalCenter
                    width: 17 * pill.s
                    height: 17 * pill.s

                    GlyphIcon {
                        anchors.fill: parent
                        visible: !ScreenRec.recording
                        name: "video"
                        color: recorderArea.containsMouse ? Theme.cream : Theme.iconDim
                        stroke: 1.7
                    }

                    Rectangle {
                        anchors.centerIn: parent
                        visible: ScreenRec.recording
                        width: 12 * pill.s
                        height: 12 * pill.s
                        radius: width / 2
                        color: Theme.verm
                        SequentialAnimation on opacity {
                            running: ScreenRec.recording && !Flags.reduceMotion
                            loops: Animation.Infinite
                            NumberAnimation { to: 0.4; duration: 500; easing.type: Easing.InOutSine }
                            NumberAnimation { to: 1; duration: 500; easing.type: Easing.InOutSine }
                        }
                    }

                    MouseArea {
                        id: recorderArea
                        anchors.fill: parent
                        anchors.margins: -6 * pill.s
                        hoverEnabled: true
                        enabled: hover.live && recorderIcon.visible
                        acceptedButtons: Qt.LeftButton | Qt.RightButton
                        cursorShape: Qt.PointingHandCursor
                        onClicked: (e) => {
                            if (e.button === Qt.RightButton) {
                                if (ScreenRec.recording)
                                    ScreenRec.stop();
                                return;
                            }
                            pill.requestSurface("recorder");
                        }
                        onDoubleClicked: (e) => {
                            if (e.button === Qt.LeftButton && ScreenRec.recording)
                                ScreenRec.stop();
                        }
                        onContainsMouseChanged: if (containsMouse) pill.soulTarget = "recorder"
                    }
                }

                Item {
                    id: settingsIcon
                    objectName: "pillSettingsIcon"
                    anchors.verticalCenter: parent.verticalCenter
                    width: 17 * pill.s
                    height: 17 * pill.s

                    GlyphIcon {
                        anchors.fill: parent
                        name: "cog"
                        color: settingsArea.containsMouse ? Theme.cream : Theme.iconDim
                        stroke: 1.6
                    }

                    MouseArea {
                        id: settingsArea
                        anchors.fill: parent
                        anchors.margins: -6 * pill.s
                        hoverEnabled: true
                        enabled: hover.live
                        cursorShape: Qt.PointingHandCursor
                        onClicked: pill.requestSurface("settings")
                        onContainsMouseChanged: if (containsMouse) pill.soulTarget = "settings"
                    }
                }

                Item {
                    id: powerIcon
                    onVisibleChanged: if (!visible && pill.soulTarget === "power") pill.soulTarget = ""
                    visible: pill.expandedModules.power
                    anchors.verticalCenter: parent.verticalCenter
                    width: 17 * pill.s
                    height: 17 * pill.s

                    GlyphIcon {
                        anchors.fill: parent
                        name: "shutdown"
                        color: powerArea.containsMouse ? Theme.cream : Theme.iconDim
                        stroke: 1.7
                    }

                    MouseArea {
                        id: powerArea
                        anchors.fill: parent
                        anchors.margins: -6 * pill.s
                        hoverEnabled: true
                        enabled: hover.live && powerIcon.visible
                        cursorShape: Qt.PointingHandCursor
                        onClicked: pill.requestSurface("power")
                        onContainsMouseChanged: if (containsMouse) pill.soulTarget = "power"
                    }
                }
            }

        }

        Rectangle {
            id: pinButton
            objectName: "pillPinButton"
            // Lives in the row's right padding and only shows when it matters.
            anchors.left: hoverRow.right
            anchors.leftMargin: 3 * pill.s - hoverRow.width * (1 - hoverRow.scale) / 2
            anchors.verticalCenter: hoverRow.verticalCenter
            opacity: pill.held || activeFocus || pinArea.containsMouse ? 1 : 0
            width: 14 * pill.s
            height: width
            radius: width / 2
            color: pinArea.pressed ? Theme.accentContainer
                : pinArea.containsMouse || activeFocus ? Theme.frameBg : "transparent"
            border.color: activeFocus ? Theme.focusRing : "transparent"
            activeFocusOnTab: hover.live

            Accessible.role: Accessible.Button
            Accessible.name: pill.pinned ? "Unpin Pill" : "Pin Pill"
            Accessible.onPressAction: pill.pinned = !pill.pinned

            Keys.onPressed: event => {
                if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Space) {
                    if (!event.isAutoRepeat)
                        pill.pinned = !pill.pinned;
                    event.accepted = true;
                }
            }

            Rectangle {
                anchors.centerIn: parent
                width: 5 * pill.s
                height: width
                radius: width / 2
                color: pill.held ? Theme.accentText : Theme.secondaryText
            }

            MouseArea {
                id: pinArea
                objectName: "pillPinTarget"
                anchors.fill: parent
                hoverEnabled: true
                enabled: hover.live
                cursorShape: Qt.PointingHandCursor
                onClicked: pill.pinned = !pill.pinned
            }
        }
    }

    /**
     * Morphing surfaces, one latch-once PillFace each (see surfaceItem). Eager,
     * they dominated startup and per-monitor RAM; now a surface is built
     * synchronously on its first open and kept.
     *
     * The hot trio preloads shortly after startup: the mixer needs its Pipewire
     * trackers bound before it looks right, so a cold first open visibly popped
     * faders in. Startup itself stays light.
     */
    Timer {
        interval: 2500
        running: true
        onTriggered: {
            ldMixer.active = true;
            ldMedia.active = true;
            ldLink.active = true;
        }
    }

    PillFace {
        id: ldMixer
        host: pill
        face: "mixer"
        sourceComponent: Mixer {
            s: pill.s
            open: pill.mixerOpen
        }
    }

    PillFace {
        id: ldCalendar
        host: pill
        face: "calendar"
        sourceComponent: Calendar {
            s: pill.s
            open: pill.calendarOpen
        }
    }

    PillFace {
        id: ldLauncher
        host: pill
        face: "launcher"
        sourceComponent: Launcher {
            s: pill.s
            open: pill.launcherOpen
            onRequestClose: pill.requestClose()
            onRequestSurface: (name) => pill.requestSurface(name)
        }
    }

    PillFace {
        id: ldWall
        host: pill
        face: "wallpaper"
        sourceComponent: Wallpaper {
            s: pill.s
            open: pill.wallpaperOpen
            onRequestClose: pill.requestClose()
        }
    }

    PillFace {
        id: ldPower
        host: pill
        face: "power"
        sourceComponent: Power {
            s: pill.s
            open: pill.powerOpen
            onRequestClose: pill.requestClose()
        }
    }

    PillFace {
        id: ldMedia
        host: pill
        face: "media"
        sourceComponent: Media {
            s: pill.s
            open: pill.mediaOpen
            onRequestClose: pill.requestClose()
        }
    }

    PillFace {
        id: ldLink
        host: pill
        face: "link"
        sourceComponent: Link {
            s: pill.s
            open: pill.linkOpen
            onRequestClose: pill.requestClose()
        }
    }

    PillFace {
        id: ldWifi
        host: pill
        face: "wifi"
        sourceComponent: WifiSurface {
            s: pill.s
            open: pill.wifiOpen
            onRequestClose: pill.requestClose()
        }
    }

    PillFace {
        id: ldBt
        host: pill
        face: "bt"
        sourceComponent: BtSurface {
            s: pill.s
            open: pill.btOpen
            onRequestClose: pill.requestClose()
        }
    }

    PillFace {
        id: ldBattery
        host: pill
        face: "battery"
        sourceComponent: BatterySurface {
            s: pill.s
            open: pill.batteryOpen
            onRequestClose: pill.requestClose()
        }
    }

    PillFace {
        id: ldSettings
        host: pill
        face: "settings"
        sourceComponent: Settings {
            s: pill.s
            open: pill.settingsOpen
            onRequestClose: pill.requestClose()
            onRequestSurface: (name) => pill.requestSurface(name)
        }
    }

    PillFace {
        id: ldKeybinds
        host: pill
        face: "keybinds"
        sourceComponent: Keybinds {
            s: pill.s
            open: pill.keybindsOpen
            onRequestClose: pill.requestClose()
            onRequestSurface: (name) => pill.requestSurface(name)
        }
    }

    PillFace {
        id: ldRecorder
        host: pill
        face: "recorder"
        sourceComponent: Recorder {
            s: pill.s
            screenName: pill.screenName
            open: pill.recorderOpen
            onRequestClose: pill.requestClose()
        }
    }

    PillFace {
        id: ldSysmon
        host: pill
        face: "sysmon"
        sourceComponent: SysmonSurface {
            s: pill.s
            open: pill.sysmonOpen
            onRequestClose: pill.requestClose()
        }
    }

    PillFace {
        id: ldCast
        host: pill
        face: "cast"
        sourceComponent: CastSurface {
            s: pill.s
            open: pill.surface === "cast"
            outputName: pill.screenName
            onRequestClose: pill.requestClose()
        }
    }

    PillFace {
        id: ldDiagnostics
        host: pill
        face: "diagnostics"
        sourceComponent: HealthSurface {
            s: pill.s
            open: pill.surface === "diagnostics"
            onRequestClose: pill.requestClose()
        }
    }

    PillFace {
        id: ldAgents
        host: pill
        face: "agents"
        sourceComponent: AgentSurface {
            s: pill.s
            open: pill.surface === "agents"
            iconName: "activity"
            onRequestClose: pill.requestClose()
        }
    }

    PillFace {
        id: ldAppearance
        host: pill
        face: "appearance"
        sourceComponent: Appearance {
            s: pill.s
            open: pill.appearanceOpen
            onRequestClose: pill.requestClose()
            onRequestSurface: (name) => pill.requestSurface(name)
        }
    }

    PillFace {
        id: ldPillSettings
        host: pill
        face: "pillsettings"
        sourceComponent: PillSettings {
            s: pill.s
            open: pill.pillsettingsOpen
            onRequestClose: pill.requestClose()
            onRequestSurface: (name) => pill.requestSurface(name)
        }
    }

    PillFace {
        id: ldDisplay
        host: pill
        face: "display"
        sourceComponent: Display {
            s: pill.s
            open: pill.displayOpen
            onRequestClose: pill.requestClose()
            onRequestSurface: (name) => pill.requestSurface(name)
        }
    }

    PillFace {
        id: ldInput
        host: pill
        face: "input"
        sourceComponent: Input {
            s: pill.s
            open: pill.inputOpen
            onRequestClose: pill.requestClose()
            onRequestSurface: (name) => pill.requestSurface(name)
        }
    }

    PillFace {
        id: ldLook
        host: pill
        face: "look"
        sourceComponent: Look {
            s: pill.s
            open: pill.lookOpen
            onRequestClose: pill.requestClose()
            onRequestSurface: (name) => pill.requestSurface(name)
        }
    }

    PillFace {
        id: ldIdlelock
        host: pill
        face: "idlelock"
        sourceComponent: IdleLock {
            s: pill.s
            open: pill.idlelockOpen
            onRequestClose: pill.requestClose()
            onRequestSurface: (name) => pill.requestSurface(name)
        }
    }

    PillFace {
        id: ldApiKeys
        host: pill
        face: "api-keys"
        sourceComponent: ApiKeys {
            s: pill.s
            open: pill.apiKeysOpen
            onRequestClose: pill.requestClose()
            onRequestSurface: (name) => pill.requestSurface(name)
        }
    }

    PillFace {
        id: ldFontpicker
        host: pill
        face: "fontpicker"
        sourceComponent: FontPicker {
            s: pill.s
            open: pill.fontpickerOpen
            onRequestClose: pill.requestClose()
            onRequestSurface: (name) => pill.requestSurface(name)
        }
    }

    PillFace {
        id: ldAiSetup
        host: pill
        face: "ai-setup"
        sourceComponent: AiSetupSurface {
            s: pill.s
            open: pill.aiSetupOpen
            onRequestClose: pill.requestClose()
        }
    }

    PillFace {
        id: ldGettingStarted
        host: pill
        face: "getting-started"
        sourceComponent: GettingStarted {
            s: pill.s
            open: pill.gettingStartedOpen
            onRequestClose: pill.requestClose()
            onRequestSurface: (name) => pill.requestSurface(name)
        }
    }

    PillFace {
        host: pill
        face: "osd"
        insetX: 18 * pill.s
        insetY: 12 * pill.s

    Osd {
        id: osd
        anchors.fill: parent
        s: pill.s
        screenName: pill.screenName
        suppressed: pill.surfaceOpen
        expanded: pill.expanded
    }
    }

    /** Transient card. CardHost picks the Pill; stays loaded through its fade-out. */
    PillFace {
        id: cardFace
        host: pill
        face: "card"
        active: pill.cardActive || shown
        insetX: (CardHost.shownKind === "storage" ? 10 : 14) * pill.s
        insetY: (CardHost.shownKind === "storage" ? 10 : 12) * pill.s
        sourceComponent: CardHost.shownKind === "storage" ? storageCard : captureCard
    }

    Component {
        id: captureCard
        CaptureCard { s: pill.s; live: pill.mode === "card" }
    }
    Component {
        id: storageCard
        StorageToast {
            s: pill.s
            iconName: "usb"

            HoverHandler {
                id: cardHover
                readonly property bool holding: hovered && pill.mode === "card"
                onHoldingChanged: CardHost.hovered = holding
            }
            Component.onDestruction: if (cardHover.holding) CardHost.hovered = false
        }
    }

    PillFace {
        id: toastFace
        host: pill
        face: "toast"
        active: pill.toastActive || (shown && pill.lastToast !== null && !flung)
        insetX: 16 * pill.s
        insetY: 12 * pill.s
        readonly property bool flung: pill.swipeX !== 0 || pill.swipeY !== 0

        sourceComponent: Item {
            implicitHeight: toastContent.implicitHeight

            Toast {
                id: toastContent
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: parent.top
                s: pill.s
                live: pill.mode === "toast"
                host: pill
                notif: pill.toastNotif || (toastFace.flung ? null : pill.lastToast)
            }

            Text {
                anchors.right: parent.right
                anchors.bottom: parent.bottom
                visible: Notifs.popupCount(pill.screenName) > 1
                text: "+" + (Notifs.popupCount(pill.screenName) - 1)
                color: Theme.mutedText
                font.family: Theme.font
                font.pixelSize: Theme.px(9.5, pill.s, 9)
                font.weight: Font.DemiBold
            }
        }
    }

    /**
     * Standalone quick-record source chooser. Driven by the SUPER+D keybind with
     * no recorder surface open: it grows the pill on the focused monitor only
     * (mode "quickChoose") and offers the same Screen and Window / Region picks as
     * the surface. Screen with one monitor resolves at once; several monitors flip
     * to the inline sub-choice. A pick fires ScreenRec.prepareScreen / prepareWindow
     * → targetReady → the central countdown, then closes.
     */
    PillFace {
        id: quickChooser
        host: pill
        face: "quickChoose"
        insetX: 6 * pill.s
        insetY: 6 * pill.s

        Row {
            id: quickSources
            anchors.fill: parent
            visible: !ScreenRec.quickScreenChoosing
            spacing: 6 * pill.s

            Repeater {
                model: [
                    { kind: "screen", label: "Screen", glyph: "monitor" },
                    { kind: "window", label: "Window / Region", glyph: "video" }
                ]

                Rectangle {
                    id: qSrcTile
                    required property var modelData
                    width: (quickSources.width - 6 * pill.s) / 2
                    height: parent.height
                    radius: 11 * pill.s
                    color: qSrcArea.containsMouse ? Qt.alpha(Theme.vermLit, 0.16) : Theme.tileBg
                    border.width: 1
                    border.color: qSrcArea.containsMouse ? Qt.alpha(Theme.vermLit, 0.5) : Theme.border
                    Behavior on color { ColorAnimation { duration: Motion.fast } }

                    Row {
                        anchors.centerIn: parent
                        spacing: 8 * pill.s

                        GlyphIcon {
                            width: 16 * pill.s
                            height: 16 * pill.s
                            name: qSrcTile.modelData.glyph
                            color: qSrcArea.containsMouse ? Theme.vermLit : Theme.iconDim
                            stroke: 1.7
                        }
                        Text {
                            height: 16 * pill.s
                            verticalAlignment: Text.AlignVCenter
                            text: qSrcTile.modelData.label
                            color: qSrcArea.containsMouse ? Theme.cream : Theme.subtle
                            font.family: Theme.font
                            font.pixelSize: 11 * pill.s
                            font.weight: Font.Bold
                        }
                    }

                    MouseArea {
                        id: qSrcArea
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: pill.quickChooseSource(qSrcTile.modelData.kind)
                    }
                }
            }
        }

        ListView {
            id: quickScreens
            anchors.fill: parent
            anchors.rightMargin: 22 * pill.s
            visible: ScreenRec.quickScreenChoosing
            orientation: ListView.Horizontal
            spacing: 6 * pill.s
            clip: true
            boundsBehavior: Flickable.StopAtBounds
            model: ScreenRec.monitors

            delegate: Rectangle {
                id: qMonTile
                required property var modelData
                width: 152 * pill.s
                height: quickScreens.height
                radius: 11 * pill.s
                color: qMonArea.containsMouse ? Qt.alpha(Theme.vermLit, 0.16) : Theme.tileBg
                border.width: 1
                border.color: qMonArea.containsMouse ? Qt.alpha(Theme.vermLit, 0.5) : Theme.border
                Behavior on color { ColorAnimation { duration: Motion.fast } }

                Column {
                    anchors.centerIn: parent
                    spacing: 2 * pill.s

                    Text {
                        anchors.horizontalCenter: parent.horizontalCenter
                        text: qMonTile.modelData.name
                        color: Theme.cream
                        font.family: Theme.font
                        font.pixelSize: 11.5 * pill.s
                        font.weight: Font.Bold
                    }
                    Text {
                        anchors.horizontalCenter: parent.horizontalCenter
                        text: qMonTile.modelData.w + " × " + qMonTile.modelData.h
                        color: Theme.subtle
                        font.family: Theme.font
                        font.pixelSize: 9.5 * pill.s
                        font.features: { "tnum": 1 }
                    }
                }

                MouseArea {
                    id: qMonArea
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: pill.quickPickMonitor(qMonTile.modelData.name)
                }
            }
        }

        WheelScroller {
            flick: quickScreens
            s: pill.s
            anchors.fill: quickScreens
            visible: ScreenRec.quickScreenChoosing
        }

        GlyphIcon {
            anchors.top: parent.top
            anchors.right: parent.right
            anchors.margins: 5 * pill.s
            visible: ScreenRec.quickScreenChoosing
            width: 12 * pill.s
            height: 12 * pill.s
            name: "chevron-left"
            color: qBackArea.containsMouse ? Theme.cream : Theme.mutedText
            stroke: 2

            MouseArea {
                id: qBackArea
                anchors.fill: parent
                anchors.margins: -7 * pill.s
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: ScreenRec.quickScreenChoosing = false
            }
        }
    }

    /**
     * Standalone pre-roll countdown toast. Shown at the pill top on the focused
     * monitor when the central countdown runs and the recorder surface is closed
     * (mode "quickCount"): a big flame-glow numeral over a small "GET READY" label.
     * Tapping cancels. The surface's own in-bar countdown covers the surface case.
     */
    PillFace {
        id: quickCount
        host: pill
        face: "quickCount"

        Column {
            anchors.centerIn: parent
            spacing: 1 * pill.s

            Text {
                anchors.horizontalCenter: parent.horizontalCenter
                text: ScreenRec.countdown
                color: Theme.flameGlow
                font.family: Theme.font
                font.pixelSize: 28 * pill.s
                font.weight: Font.ExtraBold
                font.features: { "tnum": 1 }
            }
            Text {
                anchors.horizontalCenter: parent.horizontalCenter
                text: "GET READY"
                color: Theme.mutedText
                font.family: Theme.font
                font.pixelSize: 8.5 * pill.s
                font.weight: Font.Bold
                font.capitalization: Font.AllUppercase
                font.letterSpacing: 1.6 * pill.s
            }
        }

        MouseArea {
            anchors.fill: parent
            cursorShape: Qt.PointingHandCursor
            onClicked: ScreenRec.cancel()
        }
    }
    }
}
