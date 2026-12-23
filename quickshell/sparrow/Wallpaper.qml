pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import QtQuick.Effects
import QtMultimedia
import Quickshell
import Quickshell.Io
import Quickshell.Widgets
import "Singletons"
import "lib/monitors.js" as Mon

/**
 * Wallpaper surface: a filmstrip over the wallpaper directory, rendered as one
 * of the pill's surfaces. Thumbs come from the Walls singleton snapshot, newest
 * first. The focused thumb is large and fully lit; neighbours shrink, dim and
 * desaturate as they slide under it, so the strip reads as depth. Arrow keys
 * and wheel move focus, clicking a neighbour glides to it, Enter or a tap on
 * the focused thumb applies it via wallpaper.sh (strip stays open so you can
 * keep trying picks). Hold the focused thumb for the heat duration to trash the
 * file (press-and-hold confirm); progress sweeps
 * along the thumb's lower edge and drains on early release.
 *
 * Typing any printable character while the strip is open drops it into a
 * Wallhaven image search: a search field reveals at the top, the strip swaps
 * its model from local files to remote results (debounced fetch through
 * wallpaper-search.sh), and selecting a result downloads it, applies it and
 * returns to the local strip. Escape, an emptied query or a finished pick all
 * fall back to the local view.
 */
PillSurface {
    id: root

    property int focusIndex: 0

    /**
     * Search mode. While off the strip browses local files and bare keys are
     * watched for the first printable character; while on the search field is
     * shown, holds focus and the strip renders remote results for `query`.
     */
    property bool searching: false
    property string query: ""
    property var searchResults: []
    property string searchError: ""

    /** Inline folder edit in the header: true while the path field holds focus. */
    property bool editingDir: false

    /**
     * Kind filter shared by both views: "all", "still" or "motion". Locally it
     * splits the snapshot by extension (gif and video files count as motion);
     * in search mode it selects the online provider so the chips act as one
     * control everywhere.
     */
    property string kindFilter: "all"

    function isMotion(path) {
        return /\.(gif|mp4|webm|mkv|mov)$/i.test(path);
    }

    /**
     * Miniature of the physical monitor arrangement, shown on the focused tile
     * when more than one screen is connected. Logical rects are fitted into a
     * small box, keeping their real positions and highlighting the Apply target.
     */
    readonly property var monMap: {
        var scr = Quickshell.screens;
        if (scr.length < 2)
            return { w: 0, h: 0, tiles: [] };
        var minX = Infinity, minY = Infinity, maxX = -Infinity, maxY = -Infinity;
        for (var i = 0; i < scr.length; i++) {
            minX = Math.min(minX, scr[i].x);
            minY = Math.min(minY, scr[i].y);
            maxX = Math.max(maxX, scr[i].x + scr[i].width);
            maxY = Math.max(maxY, scr[i].y + scr[i].height);
        }
        var k = Math.min(Math.min(26 * scr.length, 120) * s / (maxX - minX), (22 * s) / (maxY - minY));
        var tiles = [];
        for (i = 0; i < scr.length; i++)
            tiles.push({
                name: scr[i].name,
                x: (scr[i].x - minX) * k,
                y: (scr[i].y - minY) * k,
                w: scr[i].width * k,
                h: scr[i].height * k
            });
        return { w: (maxX - minX) * k, h: (maxY - minY) * k, tiles: tiles };
    }

    readonly property var localItems: {
        if (kindFilter === "all")
            return Walls.entries;
        var wantMotion = kindFilter === "motion";
        var out = [];
        for (var i = 0; i < Walls.entries.length; i++)
            if (isMotion(Walls.entries[i].path) === wantMotion)
                out.push(Walls.entries[i]);
        return out;
    }

    /**
     * Re-centre after a filter switch. Deferred with callLater because this
     * handler fires before dependent bindings refresh, so a direct call would
     * still see the previous filter's list and park the strip on an index the
     * new list does not have.
     */
    onKindFilterChanged: {
        if (searching && query.length > 0)
            debounce.restart();
        else
            Qt.callLater(centerOnCurrent);
    }

    /**
     * Active model and its select handler. The strip, navigation and empty
     * states all read these so the local and search views share one code path:
     * a populated query in search mode shows remote results, anything else the
     * local snapshot.
     */
    readonly property var items: (searching && query.length > 0) ? searchResults : localItems
    readonly property int itemCount: items.length

    /**
     * Gesture hint visibility. Hidden while the focus is moving so paging
     * through wallpapers stays clean; the dwell timer reveals it only once the
     * pick has been held still, so it reads as a quiet caption, not a nag.
     */
    property bool hintShown: false

    // Null means no chip is highlighted. An empty target applies to all screens.
    property var highlightedOutput: null
    readonly property var applyTargets: [{ name: "", label: Quickshell.screens.length > 1 ? "All displays" : "This display" }]
        .concat(monMap.tiles.map(function (tile) {
            var output = Niri.outputByName(tile.name);
            var number = Niri.monitorNumberForOutput(tile.name);
            return { name: tile.name, label: number > 0
                ? number + " · " + (output?.model || tile.name) : tile.name };
        }).sort(function (a, b) {
            return (Niri.monitorNumberForOutput(a.name) || 999) - (Niri.monitorNumberForOutput(b.name) || 999)
                || a.name.localeCompare(b.name);
        }))

    /**
     * Preview arming: playback and the dimension probe only start once the
     * focus has rested for a beat, so wheeling through the strip never churns
     * decoders or process spawns per step.
     */
    property bool previewArmed: true

    onFocusIndexChanged: {
        hintShown = false;
        hintDwell.restart();
        previewArmed = false;
        previewArm.restart();
    }

    Timer {
        id: previewArm
        interval: 300
        onTriggered: root.previewArmed = true
    }

    onItemsChanged: if (focusIndex >= itemCount) focusIndex = Math.max(0, itemCount - 1);

    Timer {
        id: hintDwell
        interval: 600
        onTriggered: root.hintShown = true
    }

    /**
     * Continuous view position chasing focusIndex. The strip renders from this
     * single value, so any input rate (40Hz key autorepeat, wheel bursts) stays
     * coherent: lag is bounded by the chase time constant, not piled up across
     * per-tile retargeting animations.
     */
    property real pos: 0

    clip: true

    readonly property var slotW:      [196, 126, 104, 88, 74]
    readonly property var slotH:      [110, 71, 59, 50, 42]
    readonly property var slotCX:     [0, 143, 244, 326, 393]
    readonly property var slotBright: [1, 0.56, 0.42, 0.30, 0.22]
    readonly property var slotSat:    [1, 0.65, 0.55, 0.45, 0.40]

    function slotLerp(arr, ao) {
        if (ao >= 4)
            return arr[4];
        var i = Math.floor(ao);
        var f = ao - i;
        return arr[i] + (arr[i + 1] - arr[i]) * f;
    }

    function offsetX(off) {
        var ao = Math.abs(off);
        var cx = ao <= 4 ? slotLerp(slotCX, ao) : slotCX[4] + (ao - 4) * 60;
        return (off < 0 ? -cx : cx) * s;
    }

    function move(delta) {
        if (itemCount === 0)
            return;
        focusIndex = Math.max(0, Math.min(itemCount - 1, focusIndex + delta));
    }

    function categoryMask() {
        return (Flags.wallhavenGeneral ? "1" : "0")
            + (Flags.wallhavenAnime ? "1" : "0")
            + (Flags.wallhavenPeople ? "1" : "0");
    }

    function purityMask() {
        return (Flags.wallhavenSfw ? "1" : "0")
            + (Flags.wallhavenSketchy ? "1" : "0")
            + (Flags.wallhavenNsfw ? "1" : "0");
    }

    function searchOptionsKey() {
        return [categoryMask(), purityMask(), Flags.wallhavenSorting, Flags.wallhavenTopRange].join("|");
    }

    FrameAnimation {
        running: root.active && root.pos !== root.focusIndex
        onTriggered: {
            var k = 1 - Math.exp(-frameTime / 0.07);
            var next = root.pos + (root.focusIndex - root.pos) * k;
            root.pos = Math.abs(next - root.focusIndex) < 0.001 ? root.focusIndex : next;
        }
    }

    function activate(output = "") {
        if (focusIndex < 0 || focusIndex >= itemCount)
            return;
        if (!Walls.canApplyTo(output)) {
            Walls.applyStatus = "That display is no longer available.";
            return;
        }
        var entry = items[focusIndex];
        if (entry.image !== undefined) {
            if (dlProc.running)
                return;
            dlProc.target = entry.image;
            dlProc.output = output;
            dlProc.command = ["bash", root.searchScript, "download", entry.image];
            dlProc.running = true;
        } else {
            Walls.apply(entry.path, output);
        }
    }

    function centerOnCurrent() {
        var idx = 0;
        for (var i = 0; i < localItems.length; i++)
            if (localItems[i].path === Walls.current) {
                idx = i;
                break;
            }
        focusIndex = idx;
        pos = idx;
    }

    /**
     * Leave search mode and fall back to the local strip, re-centring on the
     * wallpaper currently on screen. Used by Escape, an emptied query and a
     * completed download.
     */
    function exitSearch() {
        searching = false;
        query = "";
        searchResults = [];
        searchError = "";
        searchField.text = "";
        centerOnCurrent();
    }

    /**
     * Begin a search seeded with the first typed character and move keyboard
     * focus to the field so the rest of the query lands there. shell.qml routes
     * the opening keystroke here and hands focus back when the search ends.
     */
    function startSearch(ch) {
        searching = true;
        focusIndex = 0;
        pos = 0;
        searchField.text = ch;
        Qt.callLater(searchField.input.forceActiveFocus);
    }

    onActiveChanged: if (active) {
        searching = false;
        editingDir = false;
        query = "";
        searchResults = [];
        searchError = "";
        searchField.text = "";
        Walls.refresh();
        centerOnCurrent();
        hintShown = false;
        hintDwell.restart();
    }

    Connections {
        target: Walls
        function onEntriesChanged() {
            if (!root.searching && root.focusIndex >= Walls.count)
                root.focusIndex = Math.max(0, Walls.count - 1);
        }
    }

    readonly property string searchScript: Quickshell.shellPath("scripts/wallpaper-search.sh")

    /**
     * Remote video previews. Qt's MediaPlayer chokes on streaming https, so
     * the focused result's preview clip (small webm) is pulled into /tmp by
     * curl and played from disk. The fetch is debounced behind the focus and
     * keyed by url hash, so paging back to a seen result replays instantly and
     * a stale download can never attach to the wrong tile.
     */
    property string previewFile: ""

    readonly property string focusedPreviewUrl: {
        if (focusIndex < 0 || focusIndex >= itemCount)
            return "";
        var e = items[focusIndex];
        return (e && e.preview !== undefined) ? e.preview : "";
    }

    onFocusedPreviewUrlChanged: {
        previewFile = "";
        prevFetch.running = false;
        prevDebounce.restart();
    }

    Timer {
        id: prevDebounce
        interval: 250
        onTriggered: {
            if (root.focusedPreviewUrl === "")
                return;
            prevFetch.url = root.focusedPreviewUrl;
            prevFetch.command = ["bash", "-c",
                "f=\"/tmp/sparrow-wp-preview-$(printf %s \"$1\" | md5sum | cut -d' ' -f1).webm\"; [ -s \"$f\" ] || curl -fsL --max-time 25 -A 'Mozilla/5.0' -o \"$f\" \"$1\" || { rm -f \"$f\"; exit 1; }; printf %s \"$f\"",
                "_", root.focusedPreviewUrl];
            prevFetch.running = true;
        }
    }

    Process {
        id: prevFetch
        property string url: ""
        stdout: StdioCollector {
            onStreamFinished: {
                if (this.text.length && prevFetch.url === root.focusedPreviewUrl)
                    root.previewFile = this.text;
            }
        }
    }

    /**
     * Local resolution badge. Dimensions are probed lazily for the focused
     * tile only (ffprobe reads images and videos alike) and cached per path,
     * so browsing stays cheap and revisits are instant.
     */
    property var dimsCache: ({})

    readonly property string focusedLocalPath: {
        if (searching && query.length > 0)
            return "";
        if (focusIndex < 0 || focusIndex >= itemCount)
            return "";
        var e = items[focusIndex];
        return (e && e.path !== undefined) ? e.path : "";
    }

    onFocusedLocalPathChanged: dimsDebounce.restart()

    Timer {
        id: dimsDebounce
        interval: 320
        onTriggered: {
            var p = root.focusedLocalPath;
            if (p === "" || root.dimsCache[p] !== undefined)
                return;
            dimsProc.running = false;
            dimsProc.path = p;
            dimsProc.command = ["sh", "-c",
                "ffprobe -v quiet -select_streams v:0 -show_entries stream=width,height -of csv=s=x:p=0 \"$1\" | head -1",
                "_", p];
            dimsProc.running = true;
        }
    }

    Process {
        id: dimsProc
        property string path: ""
        stdout: StdioCollector {
            onStreamFinished: {
                var t = this.text.trim();
                if (t.length && dimsProc.path.length) {
                    var c = Object.assign({}, root.dimsCache);
                    c[dimsProc.path] = t;
                    root.dimsCache = c;
                }
            }
        }
    }

    Timer {
        id: debounce
        interval: 350
        onTriggered: {
            if (root.query.length === 0) {
                root.searchResults = [];
                root.searchError = "";
                return;
            }
            searchProc.running = false;
            root.searchResults = [];
            root.searchError = "";
            searchProc.requestQuery = root.query;
            searchProc.requestKind = root.kindFilter;
            searchProc.requestOptions = root.searchOptionsKey();
            searchProc.command = ["bash", root.searchScript, "search", root.query, root.kindFilter,
                root.categoryMask(), root.purityMask(), Flags.wallhavenSorting, Flags.wallhavenTopRange];
            searchProc.running = true;
        }
    }

    Process {
        id: searchProc
        property string requestQuery: ""
        property string requestKind: ""
        property string requestOptions: ""
        stdout: StdioCollector {
            onStreamFinished: {
                if (searchProc.requestQuery !== root.query || searchProc.requestKind !== root.kindFilter
                        || searchProc.requestOptions !== root.searchOptionsKey())
                    return;
                var out = [];
                try {
                    var parsed = JSON.parse(this.text);
                    if (!parsed || parsed.query !== root.query || parsed.kind !== root.kindFilter)
                        return;
                    if (parsed && parsed.ok === true && Array.isArray(parsed.results))
                        out = parsed.results;
                    else if (parsed && parsed.ok === false)
                        root.searchError = parsed.error || "Wallpaper search unavailable";
                    else
                        root.searchError = "Wallpaper search unavailable";
                } catch (e) {
                    root.searchError = "Wallpaper search unavailable";
                }
                root.searchResults = out;
                root.focusIndex = 0;
                root.pos = 0;
            }
        }
    }

    Process {
        id: dlProc
        property string target: ""
        property string output: ""
        property string failed: ""
        property string savedPath: ""
        stdout: StdioCollector {
            onStreamFinished: dlProc.savedPath = this.text.trim()
        }
        onExited: function(exitCode) {
            if (exitCode === 0 && savedPath.length) {
                failed = "";
                Walls.refresh();
                Walls.apply(savedPath, output);
                root.exitSearch();
            } else {
                failed = target;
            }
            savedPath = "";
        }
    }

    SparrowSearchField {
        id: searchField
        anchors.top: parent.top
        anchors.topMargin: 6 * root.s
        anchors.left: parent.left
        anchors.leftMargin: 20 * root.s
        anchors.right: parent.right
        anchors.rightMargin: filterRow.width + 30 * root.s
        s: root.s
        placeholder: "Search wallpapers"
        visible: root.searching
        enabled: root.searching
        horizontalNav: true
        z: 30
        onTextChanged: {
            root.query = text;
            debounce.restart();
        }
        onMoved: (d) => root.move(d)
        onAccepted: root.activate()
        onDismissed: root.exitSearch()
        onKeyPressed: (e) => {
            if (e.key === Qt.Key_Backspace && root.query.length <= 1 && searchField.input.selectedText.length === 0) {
                root.exitSearch();
                e.accepted = true;
            }
        }
    }

    component SearchToggle: Item {
        id: toggle
        property string label: ""
        property bool checked: false
        signal clicked()

        width: toggleLabel.implicitWidth + 20 * root.s
        height: 24 * root.s

        Rectangle {
            anchors.fill: parent
            radius: 7 * root.s
            color: toggle.checked ? Qt.alpha(Theme.onGlow, 0.16) : Theme.frameBg
            border.width: 1
            border.color: toggle.checked ? Qt.alpha(Theme.onGlow, 0.5) : Theme.hairSoft
            Behavior on color { ColorAnimation { duration: Motion.fast } }
            Behavior on border.color { ColorAnimation { duration: Motion.fast } }
        }

        Text {
            id: toggleLabel
            anchors.centerIn: parent
            text: toggle.label
            color: toggle.checked ? Theme.cream : Theme.secondaryText
            font.family: Theme.font
            font.pixelSize: 9.5 * root.s
            font.weight: toggle.checked ? Font.DemiBold : Font.Medium
        }

        MouseArea {
            anchors.fill: parent
            cursorShape: Qt.PointingHandCursor
            onClicked: toggle.clicked()
        }
    }

    component SearchSelect: ComboBox {
        id: select
        property string value: ""
        property var options: []
        property real choiceWidth: 138 * root.s
        signal chosen(string value)

        width: choiceWidth
        height: 25 * root.s
        model: options
        textRole: "label"
        valueRole: "value"
        currentValue: value
        onActivated: chosen(currentValue)

        contentItem: Text {
            leftPadding: 9 * root.s
            rightPadding: 26 * root.s
            text: select.displayText
            color: Theme.cream
            font.family: Theme.font
            font.pixelSize: 9.5 * root.s
            verticalAlignment: Text.AlignVCenter
            elide: Text.ElideRight
        }

        indicator: Text {
            x: select.width - width - 8 * root.s
            y: (select.height - height) / 2
            text: "⌄"
            color: Theme.secondaryText
            font.family: Theme.font
            font.pixelSize: 12 * root.s
        }

        background: Rectangle {
            radius: 7 * root.s
            color: Theme.frameBg
            border.width: 1
            border.color: select.popup.visible ? Qt.alpha(Theme.onGlow, 0.5) : Theme.hairSoft
        }

        delegate: ItemDelegate {
            id: choiceDelegate
            required property int index
            required property var modelData
            width: select.width
            height: 28 * root.s
            highlighted: select.highlightedIndex === choiceDelegate.index
            contentItem: Text {
                text: choiceDelegate.modelData.label
                color: choiceDelegate.highlighted ? Theme.cream : Theme.secondaryText
                font.family: Theme.font
                font.pixelSize: 9.5 * root.s
                verticalAlignment: Text.AlignVCenter
            }
            background: Rectangle {
                radius: 5 * root.s
                color: choiceDelegate.highlighted ? Qt.alpha(Theme.onGlow, 0.18) : "transparent"
            }
        }

        popup: Popup {
            y: select.height + 3 * root.s
            width: select.width
            padding: 4 * root.s
            implicitHeight: Math.min(contentItem.implicitHeight + padding * 2, 150 * root.s)
            background: Rectangle {
                radius: 9 * root.s
                color: Theme.cardTop
                border.width: 1
                border.color: Theme.hairSoft
            }
            contentItem: ListView {
                clip: true
                implicitHeight: contentHeight
                model: select.popup.visible ? select.delegateModel : null
                currentIndex: select.highlightedIndex
                ScrollIndicator.vertical: ScrollIndicator { }
            }
        }
    }

    Text {
        id: categoryCaption
        anchors.left: parent.left
        anchors.leftMargin: 20 * root.s
        anchors.top: parent.top
        anchors.topMargin: 38 * root.s
        text: "CATEGORY"
        color: Theme.mutedText
        font.family: Theme.font
        font.pixelSize: 8 * root.s
        font.weight: Font.DemiBold
        font.letterSpacing: 0.8 * root.s
        visible: root.searching
    }

    Row {
        id: categoryToggles
        anchors.left: categoryCaption.right
        anchors.leftMargin: 9 * root.s
        anchors.verticalCenter: categoryCaption.verticalCenter
        spacing: 5 * root.s
        visible: root.searching

        SearchToggle { label: "General"; checked: Flags.wallhavenGeneral; onClicked: { Flags.wallhavenGeneral = !Flags.wallhavenGeneral; debounce.restart(); } }
        SearchToggle { label: "Anime"; checked: Flags.wallhavenAnime; onClicked: { Flags.wallhavenAnime = !Flags.wallhavenAnime; debounce.restart(); } }
        SearchToggle { label: "People"; checked: Flags.wallhavenPeople; onClicked: { Flags.wallhavenPeople = !Flags.wallhavenPeople; debounce.restart(); } }
    }

    Text {
        id: purityCaption
        anchors.left: categoryToggles.right
        anchors.leftMargin: 22 * root.s
        anchors.verticalCenter: categoryCaption.verticalCenter
        text: "CONTENT"
        color: Theme.mutedText
        font.family: Theme.font
        font.pixelSize: 8 * root.s
        font.weight: Font.DemiBold
        font.letterSpacing: 0.8 * root.s
        visible: root.searching
    }

    Row {
        id: purityToggles
        anchors.left: purityCaption.right
        anchors.leftMargin: 9 * root.s
        anchors.verticalCenter: purityCaption.verticalCenter
        spacing: 5 * root.s
        visible: root.searching

        SearchToggle { label: "SFW"; checked: Flags.wallhavenSfw; onClicked: { Flags.wallhavenSfw = !Flags.wallhavenSfw; debounce.restart(); } }
        SearchToggle { label: "Sketchy"; checked: Flags.wallhavenSketchy; onClicked: { Flags.wallhavenSketchy = !Flags.wallhavenSketchy; debounce.restart(); } }
        SearchToggle { label: "NSFW"; checked: Flags.wallhavenNsfw; onClicked: { Flags.wallhavenNsfw = !Flags.wallhavenNsfw; debounce.restart(); } }
    }

    Row {
        id: sortControls
        anchors.left: parent.left
        anchors.leftMargin: 20 * root.s
        anchors.top: parent.top
        anchors.topMargin: 68 * root.s
        spacing: 7 * root.s
        visible: root.searching

        Text {
            anchors.verticalCenter: parent.verticalCenter
            text: "SORT"
            color: Theme.mutedText
            font.family: Theme.font
            font.pixelSize: 8 * root.s
            font.weight: Font.DemiBold
            font.letterSpacing: 0.8 * root.s
        }

        SearchSelect {
            value: Flags.wallhavenSorting
            choiceWidth: 142 * root.s
            options: [
                { label: "Relevance", value: "relevance" },
                { label: "Toplist", value: "toplist" },
                { label: "Most viewed", value: "views" },
                { label: "Newest", value: "date_added" }
            ]
            onChosen: (newValue) => { Flags.wallhavenSorting = newValue; debounce.restart(); }
        }

        Text {
            visible: Flags.wallhavenSorting === "toplist"
            anchors.verticalCenter: parent.verticalCenter
            text: "PERIOD"
            color: Theme.mutedText
            font.family: Theme.font
            font.pixelSize: 8 * root.s
            font.weight: Font.DemiBold
            font.letterSpacing: 0.8 * root.s
        }

        SearchSelect {
            visible: Flags.wallhavenSorting === "toplist"
            value: Flags.wallhavenTopRange
            choiceWidth: 120 * root.s
            options: [
                { label: "Last week", value: "1w" },
                { label: "Last month", value: "1M" },
                { label: "Last year", value: "1y" }
            ]
            onChosen: (newValue) => { Flags.wallhavenTopRange = newValue; debounce.restart(); }
        }
    }

    component FilterChip: Item {
        id: fchip

        property string kind: ""
        property string label: ""

        width: fchipText.implicitWidth + 17 * root.s
        height: parent ? parent.height : 0

        Text {
            id: fchipText
            anchors.centerIn: parent
            text: fchip.label
            color: root.kindFilter === fchip.kind ? Theme.cream : Theme.secondaryText
            font.family: Theme.font
            font.pixelSize: 9.5 * root.s
            font.weight: Font.DemiBold
            font.letterSpacing: 0.4 * root.s
            Behavior on color { ColorAnimation { duration: Motion.fast } }
        }

        MouseArea {
            anchors.fill: parent
            cursorShape: Qt.PointingHandCursor
            onClicked: root.kindFilter = fchip.kind
        }
    }

    /**
     * Kind filter as one inset capsule with a sliding highlight, matching the
     * pill's segmented controls instead of three loose outlined chips.
     */
    Rectangle {
        id: filterRow
        anchors.top: parent.top
        anchors.topMargin: 9 * root.s
        anchors.right: parent.right
        anchors.rightMargin: 14 * root.s
        z: 40
        width: segRow.implicitWidth + 6 * root.s
        height: 22 * root.s
        radius: height / 2
        color: Theme.frameBg
        border.width: 1
        border.color: Theme.hairSoft

        readonly property Item currentChip: root.kindFilter === "all" ? chipAll : (root.kindFilter === "still" ? chipStill : chipLive)

        Rectangle {
            anchors.verticalCenter: parent.verticalCenter
            height: parent.height - 4 * root.s
            radius: height / 2
            x: segRow.x + filterRow.currentChip.x + 2 * root.s
            width: filterRow.currentChip.width - 4 * root.s
            color: Qt.alpha(Theme.onGlow, 0.18)
            border.width: 1
            border.color: Qt.alpha(Theme.onGlow, 0.45)
            Behavior on x { NumberAnimation { duration: Motion.standard; easing.type: Motion.easeStandard } }
            Behavior on width { NumberAnimation { duration: Motion.standard; easing.type: Motion.easeStandard } }
        }

        Row {
            id: segRow
            anchors.left: parent.left
            anchors.leftMargin: 3 * root.s
            height: parent.height

            FilterChip { id: chipAll; kind: "all"; label: "all" }
            FilterChip { id: chipStill; kind: "still"; label: "still" }
            FilterChip { id: chipLive; kind: "motion"; label: "live" }
        }
    }

    /**
     * Current wallpaper folder as a quiet header caption. A click swaps the
     * label for an inline path edit seeded from flags.json: Return commits the
     * override (empty restores autodetect), Escape cancels. The field holds
     * focus while editing, so its keys never reach the strip's type-to-search.
     */
    Item {
        id: folderRow
        anchors.top: parent.top
        anchors.topMargin: 6 * root.s
        anchors.left: parent.left
        anchors.leftMargin: 20 * root.s
        anchors.right: filterRow.visible ? filterRow.left : parent.right
        anchors.rightMargin: filterRow.visible ? 12 * root.s : 20 * root.s
        height: 30 * root.s
        visible: !root.searching
        z: 30

        Text {
            anchors.verticalCenter: parent.verticalCenter
            anchors.left: parent.left
            anchors.right: parent.right
            visible: !root.editingDir
            text: root.focusIndex >= 0 && root.focusIndex < root.localItems.length
                    && root.localItems[root.focusIndex].builtIn
                ? "BUILT-IN  /  Sparrow Default"
                : "PERSONAL  /  " + Walls.wpDir
            elide: Text.ElideMiddle
            color: folderHover.hovered ? Theme.subtle : Theme.mutedText
            font.family: Theme.font
            font.pixelSize: 9.5 * root.s
            Behavior on color { ColorAnimation { duration: Motion.fast } }
        }

        TextInput {
            id: dirField
            anchors.verticalCenter: parent.verticalCenter
            anchors.left: parent.left
            anchors.right: parent.right
            visible: root.editingDir
            enabled: root.editingDir
            clip: true
            color: Theme.cream
            font.family: Theme.font
            font.pixelSize: 11 * root.s
            selectByMouse: true
            selectionColor: Theme.verm
            Keys.onPressed: (e) => {
                if (e.key === Qt.Key_Return || e.key === Qt.Key_Enter) {
                    Flags.wallpaperDir = dirField.text.trim();
                    root.editingDir = false;
                    e.accepted = true;
                } else if (e.key === Qt.Key_Escape) {
                    root.editingDir = false;
                    e.accepted = true;
                }
            }

            Text {
                anchors.fill: parent
                verticalAlignment: Text.AlignVCenter
                visible: dirField.text.length === 0
                text: Walls.wpDir
                elide: Text.ElideMiddle
                color: Theme.mutedText
                font.family: Theme.font
                font.pixelSize: 11 * root.s
            }
        }

        HoverHandler {
            id: folderHover
        }

        MouseArea {
            anchors.fill: parent
            enabled: !root.editingDir
            cursorShape: Qt.PointingHandCursor
            onClicked: {
                root.editingDir = true;
                dirField.text = Flags.wallpaperDir;
                Qt.callLater(dirField.forceActiveFocus);
            }
        }
    }

    Repeater {
        id: wallpaperTiles
        model: root.items

        delegate: Item {
            id: tile

            required property int index
            required property var modelData

            readonly property string thumb: modelData.thumb !== undefined ? modelData.thumb : ""
            readonly property bool remote: modelData.image !== undefined
            readonly property bool builtIn: modelData.builtIn === true
            readonly property string thumbSource: remote ? thumb : ("file://" + thumb)

            /**
             * Live preview gating: only the focused tile plays, and only once
             * the strip has settled on it, so paging never spins up decoders.
             * Gifs play in place (remote ones stream the full file), videos
             * loop muted through the ffmpeg backend; everything else keeps the
             * static thumb, which also stays underneath as the loading frame.
             */
            readonly property bool isGif: /\.gif(\?|$)/i.test(remote ? (modelData.image || "") : modelData.path)
            readonly property string videoSource: remote
                ? (focused && root.previewFile !== "" ? "file://" + root.previewFile : "")
                : (/\.(mp4|webm|mkv|mov)$/i.test(modelData.path) ? "file://" + modelData.path : "")
            readonly property bool showPreview: focused && root.previewArmed && ao < 0.5
            readonly property string resLabel: remote
                ? (modelData.w > 0 ? modelData.w + "x" + modelData.h : "")
                : (root.dimsCache[modelData.path] !== undefined ? root.dimsCache[modelData.path] : "")
            readonly property bool motion: remote
                ? (modelData.preview !== undefined || isGif)
                : /\.(gif|mp4|webm|mkv|mov)$/i.test(modelData.path)

            readonly property real off: index - root.pos
            readonly property real ao: Math.abs(off)
            readonly property bool focused: index === root.focusIndex
            readonly property real bright: root.slotLerp(root.slotBright, ao)
            readonly property real sat: root.slotLerp(root.slotSat, ao)
            readonly property real corner: (8 + 2 * Math.max(0, 1 - ao)) * root.s

            readonly property real hold: trashHeat.hold
            readonly property bool committing: trashHeat.hold >= trashHeat.tapThreshold
            readonly property real commitProgress: Math.max(0, (trashHeat.hold - trashHeat.tapThreshold) / (1 - trashHeat.tapThreshold))

            /**
             * Fade a tile out as its outer edge nears the clipped strip
             * boundary, so the strip ends soften instead of getting hard-cut by
             * the pill's clip.
             */
            readonly property real edgeFade: {
                var soft = 70 * root.s;
                var gap = Math.min(x, root.width - (x + width));
                return Math.max(0, Math.min(1, gap / soft));
            }

            width: root.slotLerp(root.slotW, ao) * root.s
            height: root.slotLerp(root.slotH, ao) * root.s
            x: root.width / 2 + root.offsetX(off) - width / 2
            y: (root.height + (root.searching ? 96 * root.s : -14 * root.s) - height) / 2
            z: 10 - ao
            visible: ao <= 5
            opacity: edgeFade * (ao <= 4 ? 1 : Math.max(0, 5 - ao))

            onFocusedChanged: if (!focused) trashHeat.cancel()

            ClippingRectangle {
                id: card
                anchors.fill: parent
                radius: tile.corner
                color: Theme.tileBg

                layer.enabled: true
                layer.effect: MultiEffect {
                    saturation: tile.sat - 1
                    shadowEnabled: tile.focused
                    shadowColor: Qt.rgba(0, 0, 0, Theme.shadowOpacity)
                    shadowBlur: 0.7
                    shadowVerticalOffset: 4 * root.s
                }

                Image {
                    id: thumbImage
                    anchors.fill: parent
                    source: tile.ao <= 6 ? tile.thumbSource : ""
                    sourceSize.width: 512
                    sourceSize.height: 220
                    fillMode: Image.PreserveAspectCrop
                    asynchronous: true
                    smooth: true
                }

                Rectangle {
                    anchors.fill: parent
                    color: Theme.tileBg
                    visible: thumbImage.status === Image.Error
                }

                AnimatedImage {
                    anchors.fill: parent
                    source: tile.showPreview && tile.isGif ? (tile.remote ? tile.modelData.image : "file://" + tile.modelData.path) : ""
                    playing: source != ""
                    visible: status === AnimatedImage.Ready
                    fillMode: Image.PreserveAspectCrop
                    asynchronous: true
                    cache: false
                }

                Loader {
                    anchors.fill: parent
                    active: tile.showPreview && tile.videoSource !== ""

                    sourceComponent: Item {
                        VideoOutput {
                            id: videoPreview
                            anchors.fill: parent
                            fillMode: VideoOutput.PreserveAspectCrop
                            visible: vidPlayer.playbackState === MediaPlayer.PlayingState
                        }

                        MediaPlayer {
                            id: vidPlayer
                            videoOutput: videoPreview
                            loops: MediaPlayer.Infinite
                            source: tile.videoSource
                            onMediaStatusChanged: if (mediaStatus === MediaPlayer.LoadedMedia) play()
                        }
                    }
                }

                Rectangle {
                    anchors.fill: parent
                    color: Qt.rgba(0, 0, 0, 1)
                    opacity: 1 - tile.bright
                }

                Rectangle {
                    id: consume
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.bottom: parent.bottom
                    height: card.height * tile.commitProgress
                    visible: tile.committing
                    gradient: Gradient {
                        GradientStop { position: 0.0; color: Qt.alpha(Theme.vermBurn, 0.66) }
                        GradientStop { position: 0.74; color: Qt.alpha(Theme.vermLit, 0.30) }
                        GradientStop { position: 1.0; color: Qt.alpha(Theme.flameGlow, 0.0) }
                    }

                    Rectangle {
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.top: parent.top
                        height: 2 * root.s
                        opacity: Math.min(1, tile.commitProgress * 3)
                        gradient: Gradient {
                            orientation: Gradient.Horizontal
                            GradientStop { position: 0.0; color: Qt.alpha(Theme.flameGlow, 0.0) }
                            GradientStop { position: 0.5; color: Theme.flameGlow }
                            GradientStop { position: 1.0; color: Qt.alpha(Theme.flameGlow, 0.0) }
                        }
                    }
                }

                Rectangle {
                    anchors.top: parent.top
                    anchors.left: parent.left
                    anchors.margins: 5 * root.s
                    visible: tile.motion
                    width: motionText.implicitWidth + 9 * root.s
                    height: motionText.implicitHeight + 4 * root.s
                    radius: height / 2
                    color: Qt.rgba(0, 0, 0, 0.55)

                    Text {
                        id: motionText
                        anchors.centerIn: parent
                        text: "▶"
                        color: Theme.cream
                        font.family: Theme.font
                        font.pixelSize: 7.5 * root.s
                    }
                }

                Rectangle {
                    anchors.left: parent.left
                    anchors.bottom: parent.bottom
                    anchors.margins: 5 * root.s
                    visible: tile.builtIn
                    width: builtInText.implicitWidth + 12 * root.s
                    height: builtInText.implicitHeight + 6 * root.s
                    radius: height / 2
                    color: Qt.rgba(0, 0, 0, 0.62)

                    Text {
                        id: builtInText
                        anchors.centerIn: parent
                        text: "BUILT-IN"
                        color: Theme.cream
                        font.family: Theme.font
                        font.pixelSize: 9 * root.s
                        font.weight: Font.DemiBold
                    }
                }

                Text {
                    anchors.centerIn: parent
                    visible: tile.focused && tile.remote && dlProc.running && dlProc.target === tile.modelData.image
                    text: "saving…"
                    color: Theme.cream
                    font.family: Theme.font
                    font.pixelSize: 11 * root.s
                }

                Rectangle {
                    anchors.bottom: parent.bottom
                    anchors.horizontalCenter: parent.horizontalCenter
                    anchors.bottomMargin: 6 * root.s
                    visible: tile.focused && tile.resLabel.length > 0 && !(tile.remote && dlProc.running && dlProc.target === tile.modelData.image)
                    width: resText.implicitWidth + 12 * root.s
                    height: resText.implicitHeight + 5 * root.s
                    radius: height / 2
                    color: Qt.rgba(0, 0, 0, 0.55)
                    Text {
                        id: resText
                        anchors.centerIn: parent
                        text: tile.resLabel.replace("x", "×")
                        color: Theme.bright
                        font.family: Theme.font
                        font.pixelSize: 9.5 * root.s
                        font.features: { "tnum": 1 }
                    }
                }
            }

            Rectangle {
                anchors.fill: parent
                radius: tile.corner
                color: "transparent"
                border.width: 1
                border.color: {
                    if (tile.remote && dlProc.failed.length && dlProc.failed === tile.modelData.image)
                        return Theme.vermLit;
                    return tile.committing ? Theme.vermLit : Theme.border;
                }
                Behavior on border.color { ColorAnimation { duration: Motion.fast } }
            }

            HeatHold {
                id: trashHeat
                tapThreshold: 0.25
                enabled: !tile.remote && !tile.builtIn
                onConfirmed: if (!tile.remote && !tile.builtIn) Walls.trash(tile.modelData.path)
                onTapped: root.activate()
            }

            MouseArea {
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onPressed: {
                    if (!tile.focused)
                        return;
                    if (tile.remote)
                        root.activate();
                    else if (!tile.builtIn)
                        trashHeat.press();
                }
                onReleased: {
                    if (!tile.focused || tile.remote)
                        return;
                    if (tile.builtIn)
                        root.activate();
                    else
                        trashHeat.release();
                }
                onExited: trashHeat.cancel()
                onClicked: if (!tile.focused) root.focusIndex = tile.index
            }

            Rectangle {
                visible: tile.focused && root.monMap.tiles.length > 0
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.margins: 5 * root.s
                width: root.monMap.w + 10 * root.s
                height: root.monMap.h + 8 * root.s
                radius: 6 * root.s
                color: Qt.alpha(Theme.cardBot, 0.88)

                Item {
                    anchors.centerIn: parent
                    width: root.monMap.w
                    height: root.monMap.h

                    Repeater {
                        model: root.monMap.tiles
                        delegate: Rectangle {
                            id: screenTile
                            required property var modelData
                            readonly property bool highlighted: root.highlightedOutput === ""
                                || root.highlightedOutput === modelData.name
                            x: modelData.x + 0.75 * root.s
                            y: modelData.y + 0.75 * root.s
                            width: Math.max(2, modelData.w - 1.5 * root.s)
                            height: Math.max(2, modelData.h - 1.5 * root.s)
                            radius: 3 * root.s
                            color: highlighted ? Theme.accentContainer : Theme.frameBg
                            border.width: 1
                            border.color: highlighted ? Theme.onGlow : Theme.hairSoft
                        }
                    }
                }
            }
        }
    }

    Text {
        anchors.centerIn: parent
        width: root.width - 40 * root.s
        horizontalAlignment: Text.AlignHCenter
        elide: Text.ElideRight
        visible: root.itemCount === 0 && !searchProc.running
        text: {
            if (root.searching && root.query.length && root.searchError.length)
                return root.searchError;
            if (root.searching && root.query.length)
                return "no results";
            if (root.kindFilter === "motion")
                return "no live wallpapers yet";
            if (root.kindFilter === "still")
                return "no still wallpapers";
            return "No wallpapers in " + Walls.wpDir;
        }
        color: Theme.mutedText
        font.family: Theme.font
        font.pixelSize: 10.5 * root.s
    }

    Text {
        anchors.centerIn: parent
        visible: searchProc.running
        text: "searching…"
        color: Theme.mutedText
        font.family: Theme.font
        font.pixelSize: 10.5 * root.s
    }

    Item {
        id: footer
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        anchors.margins: 12 * root.s
        anchors.bottomMargin: 7 * root.s
        height: 24 * root.s
        z: 25
        visible: root.itemCount > 0 && !root.editingDir

        Text {
            id: applyLabel
            anchors.left: parent.left
            anchors.verticalCenter: parent.verticalCenter
            text: "Apply to"
            color: Theme.secondaryText
            font.family: Theme.font
            font.pixelSize: 10 * root.s
            font.weight: Font.DemiBold
        }

        Flickable {
            id: targetStrip
            anchors.left: applyLabel.right
            anchors.leftMargin: 7 * root.s
            anchors.right: footerHint.left
            anchors.rightMargin: 8 * root.s
            height: parent.height
            contentWidth: targets.width
            contentHeight: height
            flickableDirection: Flickable.HorizontalFlick
            boundsBehavior: Flickable.StopAtBounds
            clip: true

            Row {
                id: targets
                spacing: 5 * root.s

                Repeater {
                    model: root.applyTargets
                    delegate: Button {
                        id: target
                        required property var modelData
                        readonly property bool targetHighlighted: hovered || activeFocus
                        Accessible.name: modelData.name.length
                            ? "Apply to " + Mon.displayName(Niri.outputByName(modelData.name),
                                Niri.monitorNumberForOutput(modelData.name), modelData.name)
                            : "Apply to " + modelData.label
                        text: modelData.label
                        hoverEnabled: true
                        activeFocusOnTab: true
                        enabled: !dlProc.running
                        width: Math.min(132 * root.s, implicitWidth)
                        height: targetStrip.height
                        horizontalPadding: 8 * root.s

                        onTargetHighlightedChanged: {
                            if (targetHighlighted)
                                root.highlightedOutput = modelData.name;
                            else if (root.highlightedOutput === modelData.name)
                                root.highlightedOutput = null;
                        }
                        onActiveFocusChanged: if (activeFocus) {
                            if (x < targetStrip.contentX)
                                targetStrip.contentX = x;
                            else if (x + width > targetStrip.contentX + targetStrip.width)
                                targetStrip.contentX = x + width - targetStrip.width;
                        }

                        onClicked: root.activate(modelData.name)
                        Keys.onReturnPressed: event => { if (!event.isAutoRepeat) target.click(); }
                        Keys.onEnterPressed: event => { if (!event.isAutoRepeat) target.click(); }

                        contentItem: Text {
                            text: target.text
                            elide: Text.ElideRight
                            horizontalAlignment: Text.AlignHCenter
                            verticalAlignment: Text.AlignVCenter
                            color: target.targetHighlighted ? Theme.accentContainerInk : Theme.secondaryText
                            font.family: Theme.font
                            font.pixelSize: 10 * root.s
                            font.weight: Font.DemiBold
                        }

                        background: Rectangle {
                            radius: 7 * root.s
                            color: target.targetHighlighted ? Theme.accentContainer : Theme.frameBg
                            opacity: target.down ? 0.75 : 1
                            border.width: 1
                            border.color: target.activeFocus ? Theme.onGlow : Theme.hairSoft
                        }
                    }
                }
            }
        }

        Text {
            id: footerHint
            readonly property var focusedTile: wallpaperTiles.itemAt(root.focusIndex)
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            width: Math.min(implicitWidth, parent.width * 0.36)
            elide: Text.ElideRight
            text: dlProc.running ? "Downloading…"
                : root.searching && dlProc.failed.length > 0 && focusedTile?.modelData.image === dlProc.failed
                    ? "Download failed"
                : Walls.applyStatus || (root.hintShown && !root.searching
                    ? (focusedTile?.builtIn === false ? "Hold · Move to Trash" : "Click · Apply to all")
                    : "")
            color: focusedTile && focusedTile.hold > 0 ? Theme.danger : Theme.mutedText
            font.family: Theme.font
            font.pixelSize: 9.5 * root.s
        }
    }

    MouseArea {
        id: wheelArea
        anchors.fill: parent
        z: 20
        acceptedButtons: Qt.NoButton
        property real acc: 0
        onWheel: (event) => {
            acc += event.angleDelta.y / 120;
            const notches = Math.trunc(acc);
            if (notches !== 0) {
                root.move(-notches);
                acc -= notches;
            }
            event.accepted = true;
        }
    }
}
