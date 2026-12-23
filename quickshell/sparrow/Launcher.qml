pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Io
import "Singletons"
import "lib/fuzzy.js" as Fuzzy
import "lib/calc.js" as Calc
import "lib/launcher-modes.js" as Modes
import "lib/settings-index.js" as SettingsIndex
import "lib/timer-parse.js" as TimerParse

/**
 * Launcher surface: one search over apps, open windows and Sparrow's settings,
 * with calculator and timer cards, plus window, setting, timer and clipboard
 * modes (Tab, or the prefixes "w ", "s ", "t ", "cb "). Ranking lives in
 * lib/launcher-modes.js. Desktop entries are ranked by fuzzy match and prior
 * launch frequency (usage file shared with the standalone launcher).
 */
PillSurface {
    id: root

    mTop: 15
    mLeft: 11
    mRight: 11
    mBottom: 14

    property string query: ""
    property int selectedIndex: 0
    property var usage: ({})
    property bool launching: false

    /**
     * Calc mode: when the whole query parses as a real calculation (an
     * expression with at least one operation, so lone numbers and app names like
     * i3 or python3 fall through to app search), a result row appears above the
     * list and Enter copies the value. The parser in lib/calc.js never evals, so
     * a query cannot run code.
     */
    readonly property var calc: Calc.evaluate(query)
    readonly property bool calcActive: calc.ok
    property bool calcCopied: false
    onQueryChanged: { calcCopied = false; clipWarning = false; }
    /** Turning clipboard history on takes a second, informed Enter. */
    property bool clipWarning: false

    /** A surface the host should open (settings jump). */
    signal requestSurface(string name)

    property string chosenMode: "all"
    readonly property var parsed: Modes.parseMode(query, chosenMode)
    readonly property string mode: parsed.mode
    readonly property var timerSpec: mode === "all" ? TimerParse.parse(query) : null
    readonly property bool promoActive: clipWarning
        || (mode === "all" && (calcActive || timerSpec !== null))

    readonly property var modeList: {
        var list = [{ id: "all", label: "All" }, { id: "windows", label: "Windows" },
            { id: "settings", label: "Settings" }];
        if (Timers.timers.length > 0)
            list.push({ id: "timers", label: "Timers " + Timers.timers.length });
        if (ClipboardHistory.enabled)
            list.push({ id: "clipboard", label: "Clipboard" });
        return list;
    }

    function setMode(id) {
        search.text = "";
        chosenMode = id;
        selectedIndex = 0;
        list.positionViewAtBeginning();
        focusField();
    }

    function cycleMode(step) {
        var i = modeList.findIndex(function(m) { return m.id === root.mode; });
        setMode(modeList[(i + step + modeList.length) % modeList.length].id);
    }

    function copyResult() {
        if (!root.calcActive)
            return;
        Quickshell.execDetached(["sh", "-c", "printf '%s' \"$1\" | wl-copy", "_", root.calc.display]);
        root.calcCopied = true;
    }

    function launch(entry) {
        if (!entry || !entry.id) {
            console.warn("Sparrow launcher: selected desktop entry has no ID");
            return false;
        }

        if (launchProcess.running)
            return false;

        if (entry.id === "org.pulseaudio.pavucontrol") {
            // This is the one GTK4 app currently opted into Sparrow's generated theme.
            Quickshell.execDetached(["env", "GTK_THEME=Sparrow", "pavucontrol"]);
            root.requestClose();
            return true;
        }

        root.launching = true;
        launchProcess.command = [
            "sh", "-c", "exec gtk-launch \"$1\" >/dev/null 2>&1",
            "sparrow-launch", entry.id
        ];
        launchProcess.running = true;
        return true;
    }

    /**
     * Window-coordinate position of the last hover event that was allowed to
     * move the selection. Rows sliding under a stationary cursor during
     * keyboard scrolling produce hover events at an unchanged window position,
     * which must not steal the keyboard selection.
     */
    property point lastPointer: Qt.point(-1, -1)

    readonly property point caretPoint: {
        void root.width;
        void root.height;
        void search.input.width;
        return search.input.mapToItem(root,
            search.input.cursorRectangle.x + search.input.cursorRectangle.width / 2,
            search.input.cursorRectangle.y + search.input.cursorRectangle.height / 2);
    }
    readonly property real caretX: caretPoint.x
    readonly property real caretY: caretPoint.y

    ameForm: "caret"
    amePoint: Qt.point(caretX, caretY)

    readonly property string usageFile: (Quickshell.env("XDG_STATE_HOME") || (Quickshell.env("HOME") + "/.local/state")) + "/sparrow-shell/launcher-usage.json"

    readonly property var allEntries: {
        var src = DesktopEntries.applications.values;
        var out = [];
        for (var i = 0; i < src.length; i++)
            if (src[i] && !src[i].noDisplay) out.push(src[i]);
        return out;
    }
    readonly property int totalCount: allEntries.length
    readonly property var apps: mode === "all" ? Fuzzy.rank(allEntries, parsed.term, usage) : []
    readonly property var appNames: {
        var names = {};
        Niri.windows.forEach(function(w) {
            if (w.app_id && names[w.app_id] === undefined) {
                var entry = DesktopEntries.heuristicLookup(w.app_id);
                names[w.app_id] = entry ? entry.name : w.app_id;
            }
        });
        return names;
    }
    readonly property var capabilities: ({
        nightLight: NightLight.available,
        clipboard: ClipboardHistory.supported,
        parking: Parking.available,
        paseo: PaseoStatus.enabled
    })
    readonly property var results: Modes.build({
        mode: mode,
        term: parsed.term,
        apps: apps,
        windows: Modes.matchWindows(Niri.windows, appNames, parsed.term),
        settings: SettingsIndex.search(parsed.term, capabilities),
        timers: Timers.timers,
        clipboard: ClipboardHistory.items
    })

    function focusField() { search.input.forceActiveFocus(); }

    function iconSource(icon) {
        if (!icon)
            return "";
        return icon.indexOf("/") === 0 ? "file://" + icon : Quickshell.iconPath(icon, true);
    }

    function toggleState(action) {
        switch (action) {
        case "dnd.toggle": return Flags.dnd;
        case "keepAwake.toggle": return Flags.keepAwake;
        case "nightLight.toggle": return Flags.nightLightMode !== "off";
        case "reduceMotion.toggle": return Flags.reduceMotion;
        case "paseo.toggle": return Flags.paseoEnabled;
        case "clipboard.toggle": return Flags.clipboardHistory === true;
        }
        return null;
    }

    function runAction(action) {
        switch (action) {
        case "dnd.toggle": Flags.dnd = !Flags.dnd; break;
        case "keepAwake.toggle": Flags.keepAwake = !Flags.keepAwake; break;
        case "nightLight.toggle": NightLight.setMode(Flags.nightLightMode === "off" ? "on" : "off"); break;
        case "reduceMotion.toggle": Flags.reduceMotion = !Flags.reduceMotion; break;
        case "clipboard.toggle":
            if (Flags.clipboardHistory)
                Flags.clipboardHistory = false;
            else if (ClipboardHistory.supported)
                root.clipWarning = true;
            break;
        case "paseo.toggle": Flags.paseoEnabled = !Flags.paseoEnabled; break;
        case "window.park": {
            const win = Parking.lastFocused();
            if (win && Parking.park(win.id))
                root.requestClose();
            break;
        }
        }
    }

    /** Everything a row draws, from its {kind, ref}. */
    function describe(row) {
        const r = row.ref;
        if (row.kind === "app")
            return { title: r.name, subtitle: Modes.appSubtitle(r), icon: iconSource(r.icon),
                glyph: "", chip: "", verb: "Launch" };
        if (row.kind === "window") {
            const entry = DesktopEntries.heuristicLookup(r.app_id || "");
            const ws = Niri.workspaceById(r.workspace_id);
            const parked = Parking.isParked(r.id);
            return { title: r.title || appNames[r.app_id] || "Window",
                subtitle: appNames[r.app_id] || r.app_id || "",
                icon: iconSource(entry ? entry.icon : ""), glyph: "app-window",
                chip: parked ? "Parked" : (ws ? "WS " + (ws.name || ws.idx) : "Window"),
                verb: parked ? "Return" : "Jump" };
        }
        if (row.kind === "setting") {
            const on = toggleState(r.action);
            return { title: r.title, subtitle: r.route ? "Open settings" : (on === null ? "Action" : "Switch"),
                icon: "", glyph: r.glyph, chip: on === null ? "Sparrow" : (on ? "On" : "Off"),
                chipHot: on === true, verb: r.route ? "Open" : (on === null ? "Run" : "Toggle") };
        }
        if (row.kind === "timer") {
            const left = Timers.remaining(r);
            return { title: r.done ? "Time is up" : TimerParse.format(left),
                subtitle: r.label || TimerParse.format(r.duration) + " timer",
                icon: "", glyph: "stopwatch", chip: r.done ? "Done" : (r.paused ? "Paused" : "Running"),
                chipHot: r.done, verb: r.done ? "Dismiss" : (r.paused ? "Resume" : "Pause") };
        }
        return { title: r.text.trim().split("\n")[0].slice(0, 200),
            subtitle: r.text.length + " characters", icon: "", glyph: "layers", chip: "", verb: "Copy" };
    }

    /** Secondary buttons on the selected row; Ctrl+key does the same. */
    function rowActions(row) {
        if (!row)
            return [];
        if (row.kind === "window")
            return Parking.available && !Parking.isParked(row.ref.id)
                ? [{ id: "park", label: "Park", key: Qt.Key_P }] : [];
        if (row.kind === "timer")
            return (row.ref.done ? [{ id: "plus", label: "+5 min", key: Qt.Key_Equal }]
                : [{ id: "plus", label: "+1 min", key: Qt.Key_Equal }])
                .concat([{ id: "remove", label: "Cancel", key: Qt.Key_D }]);
        if (row.kind === "clip")
            return [{ id: "remove", label: "Forget", key: Qt.Key_D }];
        return [];
    }

    function runRowAction(row, id) {
        if (row.kind === "window" && id === "park") {
            if (Parking.park(row.ref.id))
                root.requestClose();
        } else if (row.kind === "timer" && id === "plus") {
            Timers.addTime(row.ref.id, row.ref.done ? 300000 : 60000);
        } else if (row.kind === "timer" && id === "remove") {
            Timers.cancel(row.ref.id);
        } else if (row.kind === "clip" && id === "remove") {
            ClipboardHistory.remove(row.ref.id);
        }
    }

    function startTimer() {
        if (root.timerSpec && Timers.start(root.timerSpec.ms, root.timerSpec.label))
            root.requestClose();
    }

    function move(delta) {
        if (results.length === 0)
            return;
        selectedIndex = Math.max(0, Math.min(results.length - 1, selectedIndex + delta));
        list.positionViewAtIndex(selectedIndex, ListView.Contain);
    }

    function activate() {
        if (root.launching)
            return;

        if (root.promoActive) {
            if (root.clipWarning) {
                root.clipWarning = false;
                Flags.clipboardHistory = true;
                root.setMode("clipboard");
            } else if (root.calcActive)
                root.copyResult();
            else
                root.startTimer();
            return;
        }
        if (results.length === 0 || selectedIndex < 0 || selectedIndex >= results.length)
            return;
        const row = results[selectedIndex];
        const r = row.ref;
        if (row.kind === "app") {
            if (r.id) {
                root.usage[r.id] = (root.usage[r.id] || 0) + 1;
                usageStore.setText(JSON.stringify(root.usage));
            }
            root.launch(r);
        } else if (row.kind === "window") {
            // The window may have closed while the list was up.
            if (!Niri.windowById(r.id))
                return;
            if (Parking.isParked(r.id) && Parking.available)
                Parking.restore(r.id);
            else
                Niri.focusWindow(r.id);
            root.requestClose();
        } else if (row.kind === "setting") {
            if (r.route)
                root.requestSurface(r.route);
            else
                root.runAction(r.action);
        } else if (row.kind === "timer") {
            if (r.done)
                Timers.cancel(r.id);
            else if (r.paused)
                Timers.resume(r.id);
            else
                Timers.pause(r.id);
        } else if (row.kind === "clip") {
            if (ClipboardHistory.copy(r.id))
                root.requestClose();
        }
    }

    function handleKey(e) {
        if (e.key === Qt.Key_Tab || e.key === Qt.Key_Backtab) {
            cycleMode(e.key === Qt.Key_Backtab || (e.modifiers & Qt.ShiftModifier) ? -1 : 1);
            e.accepted = true;
        } else if (e.key === Qt.Key_PageDown || e.key === Qt.Key_PageUp) {
            move(e.key === Qt.Key_PageDown ? 5 : -5);
            e.accepted = true;
        } else if (e.modifiers & Qt.ControlModifier) {
            const row = results[selectedIndex];
            const action = rowActions(row).find(function(a) { return a.key === e.key; });
            if (action) {
                runRowAction(row, action.id);
                e.accepted = true;
            }
        }
    }

    Process {
        id: launchProcess

        onExited: (exitCode, exitStatus) => {
            root.launching = false;

            if (exitCode === 0)
                root.requestClose();
            else
                console.warn("Sparrow launcher: gtk-launch failed for selected desktop entry; exit code",
                             exitCode, "status", exitStatus);
        }
    }

    onActiveChanged: {
        if (active) {
            query = "";
            search.text = "";
            clipWarning = false;
            chosenMode = Timers.showRequested ? "timers" : "all";
            Timers.showRequested = false;
            selectedIndex = 0;
            Qt.callLater(root.focusField);
        }
    }
    onResultsChanged: {
        if (selectedIndex >= results.length)
            selectedIndex = 0;
    }

    FileView {
        id: usageStore
        path: root.usageFile
        blockLoading: true
        atomicWrites: true
        printErrors: false
    }

    Component.onCompleted: {
        var raw = usageStore.text();
        try {
            root.usage = raw && raw.length ? JSON.parse(raw) : ({});
        } catch (e) {
            root.usage = ({});
        }
    }

    SparrowSearchField {
        id: search
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        s: root.s
        placeholder: root.mode === "windows" ? "Search open windows"
            : root.mode === "settings" ? "Search settings"
            : root.mode === "timers" ? "Your timers"
            : root.mode === "clipboard" ? "Search clipboard" : "Apps, windows, settings, 10m tea"
        counterText: root.mode === "all" && root.parsed.term.length === 0
            ? root.totalCount + " apps"
            : (root.promoActive && root.results.length === 0 ? "" : String(root.results.length))
        onKeyPressed: (e) => root.handleKey(e)
        onTextChanged: {
            root.query = text;
            root.selectedIndex = 0;
            Qt.callLater(function() {
                if (root.results.length > 0)
                    list.positionViewAtIndex(0, ListView.Beginning);
            });
        }
        onMoved: (d) => root.move(d)
        onAccepted: root.activate()
        onDismissed: root.requestClose()
    }

    Rectangle {
        id: divider
        anchors.top: search.bottom
        anchors.topMargin: 8 * root.s
        anchors.left: parent.left
        anchors.right: parent.right
        height: 1
        color: Theme.styleRowDivider
    }

    component Chip: Rectangle {
        id: chip
        property string label: ""
        property bool hot: false
        property bool clickable: false
        property bool tabStyle: false
        signal clicked()

        readonly property bool classicTab: tabStyle && !Theme.studio

        implicitWidth: chipText.implicitWidth + (classicTab ? 10 : 14) * root.s
        implicitHeight: (classicTab ? 22 : 20) * root.s
        radius: classicTab ? 0 : height / 2
        color: classicTab ? "transparent"
            : (hot ? Theme.styleActiveBg : (Theme.studio ? Theme.styleGroupBg : Theme.tileBg))
        border.width: classicTab ? 0 : (chipArea.containsMouse ? 1 : (Theme.studio ? 0 : (hot ? 1 : 0)))
        border.color: chipArea.containsMouse ? Theme.focusRing : (hot ? Theme.styleActiveBorder : "transparent")
        Accessible.role: clickable ? Accessible.Button : Accessible.StaticText
        Accessible.name: label

        Text {
            id: chipText
            anchors.centerIn: parent
            text: chip.label
            textFormat: Text.PlainText
            color: chip.classicTab
                ? (chip.hot ? Theme.primaryText : (chipArea.containsMouse ? Theme.primaryText : Theme.secondaryText))
                : (chip.hot ? Theme.styleActiveInk : Theme.secondaryText)
            font.family: Theme.font
            font.pixelSize: Theme.px(10.5, root.s, 9.5)
            font.weight: chip.hot ? Font.DemiBold : Font.Medium
            font.features: { "tnum": 1 }
        }
        Rectangle {
            visible: chip.classicTab && chip.hot
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            height: 1.5 * root.s
            radius: 1
            color: Theme.accentText
        }
        MouseArea {
            id: chipArea
            anchors.fill: parent
            enabled: chip.clickable
            hoverEnabled: enabled
            cursorShape: Qt.PointingHandCursor
            onClicked: chip.clicked()
        }
    }

    Item {
        id: modeBar
        anchors.top: divider.bottom
        anchors.topMargin: 6 * root.s
        anchors.left: parent.left
        anchors.right: parent.right
        height: 22 * root.s

        Row {
            anchors.verticalCenter: parent.verticalCenter
            spacing: (Theme.studio ? 5 : 4) * root.s
            Repeater {
                model: root.modeList
                Chip {
                    required property var modelData
                    label: modelData.label
                    hot: root.mode === modelData.id
                    clickable: true
                    tabStyle: true
                    onClicked: root.setMode(modelData.id)
                }
            }
        }
        Text {
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            visible: root.mode !== "clipboard"
            text: Theme.studio ? "Switch · Tab" : "Tab"
            color: Theme.mutedText
            font.family: Theme.font
            font.pixelSize: Theme.px(9.5, root.s, 9)
        }
        Chip {
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            visible: root.mode === "clipboard" && ClipboardHistory.items.length > 0
            label: "Clear all"
            clickable: true
            onClicked: ClipboardHistory.clear()
        }
    }

    Rectangle {
        id: promo
        visible: root.promoActive
        anchors.top: modeBar.bottom
        anchors.topMargin: visible ? 6 * root.s : 0
        anchors.left: parent.left
        anchors.right: parent.right
        height: visible ? 44 * root.s : 0
        radius: (Theme.studio ? 11 : 8) * root.s
        color: Theme.studio ? Theme.styleGroupBg : Theme.frameBg
        border.width: Theme.studio ? 0 : 1
        border.color: Theme.frameBorder

        MouseArea {
            anchors.fill: parent
            cursorShape: Qt.PointingHandCursor
            onClicked: root.activate()
        }

        Column {
            anchors.left: parent.left
            anchors.leftMargin: 12 * root.s
            anchors.right: promoHint.left
            anchors.rightMargin: 8 * root.s
            anchors.verticalCenter: parent.verticalCenter
            spacing: 1 * root.s

            Text {
                width: parent.width
                text: root.clipWarning ? "Turn on clipboard history?"
                    : root.calcActive ? "= " + root.calc.display
                    : root.timerSpec ? "Start " + TimerParse.format(root.timerSpec.ms) + " timer" : ""
                color: Theme.primaryText
                font.family: Theme.font
                font.pixelSize: Theme.px(15, root.s, 12)
                font.weight: Font.DemiBold
                elide: Text.ElideRight
            }
            Text {
                width: parent.width
                text: root.clipWarning ? "Unmarked items may include secrets"
                    : root.calcActive ? root.query
                    : root.timerSpec && root.timerSpec.label ? root.timerSpec.label : "Timer"
                textFormat: Text.PlainText
                color: Theme.mutedText
                font.family: Theme.font
                font.pixelSize: Theme.px(10.5, root.s, 9.5)
                elide: Text.ElideRight
            }
        }

        Text {
            id: promoHint
            anchors.right: parent.right
            anchors.rightMargin: 12 * root.s
            anchors.verticalCenter: parent.verticalCenter
            text: root.clipWarning ? "↵ turn on" : !root.calcActive ? "↵ start" : (root.calcCopied ? "copied" : "↵ copy")
            color: Theme.accentText
            font.family: Theme.font
            font.pixelSize: Theme.px(11, root.s, 10)
        }
    }

    Text {
        anchors.centerIn: list
        width: list.width - 24 * root.s
        horizontalAlignment: Text.AlignHCenter
        wrapMode: Text.WordWrap
        visible: root.results.length === 0 && !root.promoActive
        text: root.mode === "clipboard" && !root.parsed.term ? "Nothing copied yet. History stays in memory only."
            : root.mode === "windows" && !root.parsed.term ? "No open windows"
            : root.mode === "timers" ? "No timers. Type a duration like 10m tea."
            : root.query.length ? "No matches" : "No apps found"
        color: Theme.mutedText
        font.family: Theme.font
        font.pixelSize: Theme.px(10.5, root.s, 10)
    }

    ListView {
        id: list
        anchors.top: promo.bottom
        anchors.topMargin: 6 * root.s
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        spacing: 5 * root.s
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        model: root.results.length

        delegate: Item {
            id: resultRow
            required property int index
            width: list.width
            height: 38 * root.s

            readonly property var row: root.results[index] || null
            readonly property var info: row ? root.describe(row) : ({ title: "", subtitle: "", icon: "", glyph: "", chip: "", verb: "" })
            readonly property bool selected: index === root.selectedIndex && !root.promoActive
            readonly property var actions: selected ? root.rowActions(row) : []

            Accessible.role: Accessible.ListItem
            Accessible.name: info.title + ", " + info.verb

            Rectangle {
                anchors.fill: parent
                radius: 9 * root.s
                visible: resultRow.selected || rowArea.containsMouse
                color: Theme.styleHoverBg
                border.width: resultRow.selected && !Theme.studio ? 1 : 0
                border.color: Theme.frameBorder
            }

            MouseArea {
                id: rowArea
                anchors.fill: parent
                hoverEnabled: true
                acceptedButtons: Qt.LeftButton
                cursorShape: Qt.PointingHandCursor
                onPositionChanged: (m) => {
                    var g = rowArea.mapToItem(null, m.x, m.y);
                    if (g.x !== root.lastPointer.x || g.y !== root.lastPointer.y) {
                        root.lastPointer = Qt.point(g.x, g.y);
                        root.selectedIndex = resultRow.index;
                    }
                }
                onClicked: {
                    // A click on another row must never confirm the warning.
                    root.clipWarning = false;
                    root.selectedIndex = resultRow.index;
                    root.activate();
                }
            }

            Rectangle {
                id: iconBg
                anchors.left: parent.left
                anchors.leftMargin: 9 * root.s
                anchors.verticalCenter: parent.verticalCenter
                width: 24 * root.s
                height: width
                radius: 6 * root.s
                color: Theme.studio ? Theme.styleGroupBg : Theme.tileBg
                border.width: Theme.studio ? 0 : 1
                border.color: Theme.hairSoft
                visible: !icon.visible

                GlyphIcon {
                    anchors.centerIn: parent
                    visible: resultRow.info.glyph !== ""
                    width: 14 * root.s
                    height: width
                    name: resultRow.info.glyph
                    color: Theme.secondaryText
                    stroke: 1.7
                }
                Text {
                    anchors.centerIn: parent
                    visible: resultRow.info.glyph === ""
                    text: resultRow.info.title.charAt(0).toUpperCase()
                    color: Theme.secondaryText
                    font.family: Theme.font
                    font.pixelSize: Theme.px(11, root.s, 9)
                    font.weight: Font.Bold
                }
            }
            Image {
                id: icon
                anchors.fill: iconBg
                sourceSize.width: Math.round(40 * root.s)
                sourceSize.height: Math.round(40 * root.s)
                fillMode: Image.PreserveAspectFit
                // Icon providers build QPixmaps; doing that on the loader thread crashes Quickshell.
                asynchronous: String(source).indexOf("image://") !== 0
                smooth: true
                visible: status === Image.Ready && source != ""
                source: resultRow.info.icon
            }

            Column {
                anchors.left: iconBg.right
                anchors.leftMargin: 10 * root.s
                anchors.right: trailing.left
                anchors.rightMargin: 8 * root.s
                anchors.verticalCenter: parent.verticalCenter
                spacing: 1 * root.s

                Text {
                    width: parent.width
                    text: resultRow.info.title
                    textFormat: Text.PlainText
                    color: Theme.primaryText
                    font.family: Theme.font
                    font.pixelSize: Theme.px(13, root.s, 11)
                    font.weight: resultRow.selected ? Font.DemiBold : Font.Normal
                    font.features: { "tnum": 1 }
                    elide: Text.ElideRight
                    maximumLineCount: 1
                }
                Text {
                    width: parent.width
                    visible: text.length > 0
                    text: resultRow.info.subtitle
                    textFormat: Text.PlainText
                    color: Theme.secondaryText
                    font.family: Theme.font
                    font.pixelSize: Theme.px(10.5, root.s, 9.5)
                    elide: Text.ElideRight
                    maximumLineCount: 1
                }
            }

            Row {
                id: trailing
                anchors.right: parent.right
                anchors.rightMargin: 9 * root.s
                anchors.verticalCenter: parent.verticalCenter
                spacing: 5 * root.s

                Repeater {
                    model: resultRow.actions
                    Chip {
                        required property var modelData
                        anchors.verticalCenter: parent ? parent.verticalCenter : undefined
                        label: modelData.label
                        clickable: true
                        onClicked: root.runRowAction(resultRow.row, modelData.id)
                    }
                }
                Chip {
                    anchors.verticalCenter: parent.verticalCenter
                    visible: resultRow.info.chip !== ""
                    label: resultRow.info.chip
                    hot: resultRow.info.chipHot === true
                }
                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    visible: resultRow.selected
                    text: "↵ " + resultRow.info.verb
                    color: Theme.accentText
                    font.family: Theme.font
                    font.pixelSize: Theme.px(10.5, root.s, 9.5)
                }
            }
        }
    }

    /** Bottom alpha fade so scrolling lists never visually slice the last visible row. */
    Rectangle {
        anchors.left: list.left
        anchors.right: list.right
        anchors.bottom: list.bottom
        height: 24 * root.s
        z: 5
        visible: list.contentHeight > list.height + 2
            && (list.visibleArea.yPosition + list.visibleArea.heightRatio) < 0.99
        gradient: Gradient {
            GradientStop { position: 0.0; color: "transparent" }
            GradientStop { position: 1.0; color: Theme.cardBot }
        }
    }

    /** Position cue for long lists. */
    Rectangle {
        anchors.right: list.right
        anchors.rightMargin: -6 * root.s
        visible: list.contentHeight > list.height + 2
        y: list.y + list.visibleArea.yPosition * list.height
        width: 3 * root.s
        height: list.visibleArea.heightRatio * list.height
        radius: width / 2
        color: Theme.mutedText
        opacity: list.moving ? 0.65 : 0.3
    }

    WheelScroller {
        anchors.fill: list
        s: root.s
        flick: list
    }
}
