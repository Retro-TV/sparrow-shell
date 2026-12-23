import QtQuick
import QtQuick.Effects
import QtQuick.Controls
import Quickshell.Io
import Quickshell.Services.Pipewire
import "Singletons"
import "AudioDeviceLabels.js" as AudioDeviceLabels

/**
 * Mixer surface supporting both approved Sparrow 2.0 styles from one shared
 * PipeWire / Devices / Backlight / NightLight model:
 * - Classic (`!Theme.studio`): vertical tactile VFaders with hairline-split
 *   DISPLAYS | AUDIO DEVICES groups and 5 header chips.
 * - Studio (`Theme.studio`): borderless tonal wells with horizontal HFaders,
 *   inline mute buttons, inline device-picker triggers, and 3 global toggles.
 */
PillSurface {
    id: root
    objectName: "mixerSurface"

    readonly property bool isStudio: Theme.studio
    readonly property color groupBg: Theme.styleGroupBg
    readonly property color groupBorder: Theme.styleGroupBorder
    readonly property real groupBorderWidth: isStudio ? 0 : 1

    // Keep a compact viewport for the common case and scroll longer device lists.
    // Stock was 214; device captions and their secondary line need the extra room.
    readonly property real appRowHeight: Math.max(26, Math.round(30 * s))
    readonly property real appRowGap: Math.round(4 * s)
    readonly property int appVisibleRows: Math.max(1, Math.min(5, selectedAppStreams.length))
    readonly property real appListHeight: appVisibleRows * appRowHeight + (appVisibleRows - 1) * appRowGap
    readonly property real preferredPanelHeight: showApps
        ? Math.max(132 * s, (mTop + mBottom + 26) * s + header.height
            + appFilterRow.height + appListHeight)
        : (!isStudio ? 240 * s : Math.max(214 * s, Math.min(290 * s,
            (mTop + mBottom + 6) * s + header.height + studioCol.implicitHeight)))

    mTop: 13
    mLeft: 14
    mRight: 14
    mBottom: 12

    readonly property var sink: Pipewire.defaultAudioSink
    readonly property var source: Pipewire.defaultAudioSource
    property bool appsView: false
    property string appsGroup: "playback"

    // Shared PipeWire stream classification using real node properties only.
    function nodeProps(node) {
        return (node && node.properties) ? node.properties : ({});
    }

    function isTrueProp(val) {
        return val === true || val === "true" || val === "1" || val === 1;
    }

    function streamIsPassthrough(node) {
        const props = nodeProps(node);
        return isTrueProp(props["stream.is-passthrough"])
            || String(props["media.class"] || "").indexOf("Passthrough") >= 0;
    }

    function streamIsPassive(node) {
        const props = nodeProps(node);
        return isTrueProp(props["node.passive"]);
    }

    function streamIsCaptureSink(node) {
        const props = nodeProps(node);
        return isTrueProp(props["stream.capture.sink"]);
    }

    /** Names that describe the plumbing rather than the program. */
    function isGenericName(value) {
        return /^(|unknown|audio[- ]?src|audio[- ]?sink|audio ?stream|playback|record|capture|playstream|recstream|alsa (playback|capture)|webrtc voiceengine)$/i.test(value);
    }

    /** Stream metadata only: unwrap ALSA bridges, else fall back to the process binary. */
    function streamAppName(node) {
        if (!node)
            return "";
        const props = nodeProps(node);
        const clean = value => {
            var text = String(value || "").trim();
            const wrapped = text.match(/^(?:ALSA plug-in|PipeWire ALSA) \[(.+)\]$/i);
            if (wrapped)
                text = wrapped[1];
            return text.replace(/^alsa_(playback|capture)\./i, "").replace(/[.-]bin$/i, "").trim();
        };
        const candidates = [props["application.name"], props["application.process.binary"],
            node.description, node.nickname, node.name];
        for (var i = 0; i < candidates.length; i++) {
            const name = clean(candidates[i]);
            if (!isGenericName(name))
                return /^[a-z]/.test(name) && name === name.toLowerCase()
                    ? name.charAt(0).toUpperCase() + name.slice(1) : name;
        }
        return "Unknown stream";
    }

    function streamMediaName(node) {
        if (!node)
            return "";
        const props = nodeProps(node);
        const media = String(props["media.name"] || "").trim();
        const app = streamAppName(node).trim();
        if (!media || media.toLowerCase() === app.toLowerCase() || isGenericName(media))
            return "";
        return media;
    }

    function streamKindLabel(node) {
        if (!node)
            return "";
        if (streamIsPassthrough(node))
            return "Passthrough";
        if (node.type === PwNodeType.AudioInStream) {
            if (streamIsPassive(node))
                return "Passive monitor";
            if (streamIsCaptureSink(node))
                return "Desktop audio";
            return "Capture";
        }
        if (streamIsPassive(node))
            return "Passive";
        return "";
    }

    function streamSecondary(node) {
        const media = streamMediaName(node);
        const kind = streamKindLabel(node);
        if (media.length > 0 && kind.length > 0 && streamIsPassive(node))
            return media + " · " + kind;
        if (media.length > 0)
            return media;
        return kind;
    }

    function streamFullTip(node) {
        if (!node)
            return "";
        const props = nodeProps(node);
        const parts = [];
        const media = streamMediaName(node);
        if (media.length > 0)
            parts.push(media);
        const kind = streamKindLabel(node);
        if (kind.length > 0)
            parts.push(kind);
        const role = String(props["media.role"] || "").trim();
        if (role.length > 0)
            parts.push("Role: " + role);
        const target = String(props["target.object"] || props["node.target"] || "").trim();
        if (target.length > 0)
            parts.push("Target: " + target);
        return parts.join(" · ");
    }

    // Legacy alias kept for compatibility.
    function streamLabel(node) {
        return streamAppName(node);
    }

    readonly property var streamNodes: Pipewire.nodes.values.filter(node => node && node.isStream)
    readonly property var playbackStreams: streamNodes.filter(node =>
        node.type === PwNodeType.AudioOutStream && node.audio && !streamIsPassthrough(node))
    readonly property var captureStreams: streamNodes.filter(node =>
        node.type === PwNodeType.AudioInStream && node.audio && !streamIsPassthrough(node))
    readonly property var passthroughStreams: streamNodes.filter(node =>
        streamIsPassthrough(node) && node.audio)
    readonly property var otherStreams: streamNodes.filter(node =>
        node.audio && !streamIsPassthrough(node)
        && node.type !== PwNodeType.AudioOutStream
        && node.type !== PwNodeType.AudioInStream)
    readonly property var captureAndMonitorStreams: captureStreams.concat(passthroughStreams).concat(otherStreams)
    readonly property int streamCount: playbackStreams.length + captureAndMonitorStreams.length
    readonly property bool showApps: appsView
    readonly property string effectiveAppsGroup: appsGroup === "capture"
        ? (captureAndMonitorStreams.length || !playbackStreams.length ? "capture" : "playback")
        : (playbackStreams.length || !captureAndMonitorStreams.length ? "playback" : "capture")
    readonly property var selectedAppStreams: effectiveAppsGroup === "capture" ? captureAndMonitorStreams : playbackStreams

    function selectAppsGroup(group) {
        if (group === "playback" && playbackStreams.length > 0)
            appsGroup = group;
        else if (group === "capture" && captureAndMonitorStreams.length > 0)
            appsGroup = group;
    }
    function normalizeAppsGroup() {
        if (streamCount > 0 && appsGroup !== effectiveAppsGroup)
            appsGroup = effectiveAppsGroup;
    }
    onPlaybackStreamsChanged: normalizeAppsGroup()
    onCaptureAndMonitorStreamsChanged: normalizeAppsGroup()
    onEffectiveAppsGroupChanged: {
        if (appList) {
            appList.currentIndex = -1;
            appList.positionViewAtBeginning();
        }
    }
    function focusAppRow(index) {
        if (!showApps || selectedAppStreams.length === 0)
            return false;
        const i = Math.max(0, Math.min(selectedAppStreams.length - 1, index));
        appList.currentIndex = i;
        appList.positionViewAtIndex(i, ListView.Contain);
        appList.forceLayout();
        const item = appList.itemAtIndex(i);
        if (item)
            item.focusLevel(Qt.TabFocusReason);
        else
            Qt.callLater(() => {
                if (root.active && root.showApps && appList.currentIndex === i) {
                    const row = appList.itemAtIndex(i);
                    if (row) row.focusLevel(Qt.TabFocusReason);
                }
            });
        return true;
    }

    readonly property var outputSinks: {
        void Pipewire.nodes.values;
        if (!root.deviceSnapshot)
            return [];
        var out = [];
        var all = Pipewire.nodes.values;
        for (var i = 0; i < all.length; i++) {
            var n = all[i];
            if (n && n.isSink && !n.isStream && n.audio
                    && AudioDeviceLabels.visible(n.name, root.sink?.name, Pipewire.preferredDefaultAudioSink?.name, root.deviceSnapshot.disconnected))
                out.push(n);
        }
        out.sort((a, b) => root.deviceLabel(a).localeCompare(root.deviceLabel(b)));
        return out;
    }

    readonly property var inputSources: {
        void Pipewire.nodes.values;
        if (!root.deviceSnapshot)
            return [];
        var out = [];
        var all = Pipewire.nodes.values;
        for (var i = 0; i < all.length; i++) {
            var n = all[i];
            if (n && !n.isSink && !n.isStream && n.audio && !/monitor/i.test(n.name || "")
                    && AudioDeviceLabels.visible(n.name, root.source?.name, Pipewire.preferredDefaultAudioSource?.name, root.deviceSnapshot.disconnected))
                out.push(n);
        }
        out.sort((a, b) => root.deviceLabel(a).localeCompare(root.deviceLabel(b)));
        return out;
    }

    function deviceLabel(node) {
        if (!node)
            return "";
        return AudioDeviceLabels.label(node.name || "", node.description || node.nickname || node.name || "", root.deviceSnapshot ? root.deviceSnapshot.labels : ({}));
    }

    /** Which device dropdown is open: "out", "in", or "" for none. */
    property string openPicker: ""

    // A snapshot is one atomic object. Never render the unfiltered raw
    // endpoints while the first read is pending, or replace a good result
    // with an empty disconnected list after a transient pactl failure.
    property var deviceSnapshot: null
    readonly property var disconnectedDeviceNames: deviceSnapshot ? deviceSnapshot.disconnected : []
    readonly property var audioDeviceAliases: deviceSnapshot ? deviceSnapshot.labels : ({})
    property bool deviceSnapshotError: false
    property bool snapshotOutputReady: false
    property var snapshotExitCode: null
    property bool snapshotPending: false
    function applyDeviceSnapshot(text, exitCode) {
        try {
            const value = JSON.parse(text);
            if (exitCode !== 0 || !value || value.ok !== true
                    || !Array.isArray(value.disconnected)
                    || value.disconnected.some(name => typeof name !== "string")
                    || !value.labels || typeof value.labels !== "object"
                    || Array.isArray(value.labels)
                    || Object.keys(value.labels).some(name => typeof value.labels[name] !== "string"))
                throw new Error("invalid metadata");
            deviceSnapshot = { disconnected: value.disconnected, labels: value.labels };
            deviceSnapshotError = false;
            return true;
        } catch (_) {
            deviceSnapshotError = true;
            return false;
        }
    }
    function refreshDeviceSnapshot() {
        if (audioPortSnapshot.running || snapshotPending)
            return;
        snapshotPending = true;
        snapshotOutputReady = false;
        snapshotExitCode = null;
        snapshotWatchdog.restart();
        audioPortSnapshot.running = true;
    }
    function finishDeviceSnapshot() {
        if (snapshotPending && snapshotOutputReady && snapshotExitCode !== null) {
            snapshotPending = false;
            snapshotWatchdog.stop();
            applyDeviceSnapshot(audioPortStdout.text, snapshotExitCode);
        }
    }
    onOpenPickerChanged: if (openPicker.length > 0) refreshDeviceSnapshot()
    Timer {
        id: snapshotWatchdog
        interval: 4500
        onTriggered: {
            root.snapshotPending = false;
            root.deviceSnapshotError = true;
            audioPortSnapshot.running = false;
        }
    }
    Timer {
        interval: 2000
        repeat: true
        running: root.active && root.openPicker.length > 0
        onTriggered: root.refreshDeviceSnapshot()
    }
    Process {
        id: audioPortSnapshot
        objectName: "audioDeviceSnapshotProcess"
        command: ["/usr/bin/python3", Qt.resolvedUrl("scripts/audio-port-availability.py").toString().replace(/^file:\/\//, "")]
        stdout: StdioCollector {
            id: audioPortStdout
            onStreamFinished: {
                root.snapshotOutputReady = true;
                root.finishDeviceSnapshot();
            }
        }
        onExited: (exitCode) => {
            root.snapshotExitCode = exitCode;
            if (exitCode !== 0) {
                root.snapshotPending = false;
                snapshotWatchdog.stop();
                root.deviceSnapshotError = true;
            } else
                root.finishDeviceSnapshot();
        }
    }

    property int focusIndex: -1
    property bool keyboardNavigation: false
    readonly property bool focusVisualActive: keyboardNavigation
    readonly property bool backlightBrightnessAvailable: Backlight.present && Devices.brightnessctlAvailable
    readonly property int brightnessControlCount: Devices.ddcMonitors.length + (backlightBrightnessAvailable ? 1 : 0)
    readonly property bool multipleBrightnessControls: brightnessControlCount > 1
    readonly property int faderCount: classicDisplayCount + 2
    readonly property int classicDisplayCount: Devices.ddcMonitors.length
        + (backlightBrightnessAvailable ? 1 : 0)
        + (Devices.vibranceAvailable ? 1 : 0)
    readonly property var faders: {
        void brRep.count;
        void blLoader.item;
        void vibLoader.item;
        void volFader;
        void micFader;
        var out = [];
        for (var i = 0; i < brRep.count; i++) {
            var f = brRep.itemAt(i);
            if (f)
                out.push(f);
        }
        if (blLoader.item)
            out.push(blLoader.item);
        if (vibLoader.item)
            out.push(vibLoader.item);
        if (volFader)
            out.push(volFader);
        if (micFader)
            out.push(micFader);
        return out;
    }
    readonly property bool surfaceHovered: hoverTracker.hovered

    readonly property point focusTickPoint: {
        void root.width;
        void root.height;
        void root.focusIndex;
        if (root.isStudio || root.showApps || faders.length === 0)
            return Qt.point(0, 0);
        const i = Math.max(0, Math.min(faders.length - 1, root.focusIndex));
        const f = faders[i];
        if (!f)
            return Qt.point(0, 0);
        return f.mapToItem(root, f.tickCenter.x, f.tickCenter.y);
    }

    ameForm: (showApps || isStudio || !focusVisualActive) ? "off" : "tick"
    amePoint: focusTickPoint

    function faderIndexAt(x, y) {
        if (isStudio || showApps || faders.length === 0 || faderRow.width <= 0
                || faderRow.height <= 0 || classicSystemRow.colW <= 0)
            return -1;
        const left = classicSystemRow.x + faderRow.x;
        const top = classicSystemRow.y + faderRow.y;
        if (x < left || x >= left + faderRow.width || y < top || y >= top + faderRow.height)
            return -1;
        const index = Math.floor((x - left) / classicSystemRow.colW);
        return index >= 0 && index < faders.length ? index : -1;
    }
    readonly property int hoverIndex: surfaceHovered
        ? faderIndexAt(hoverTracker.point.position.x, hoverTracker.point.position.y) : -1
    onHoverIndexChanged: if (hoverIndex >= 0 && !keyLatch.running) {
        keyboardNavigation = false;
        focusIndex = hoverIndex;
    }

    HoverHandler {
        id: hoverTracker
    }

    TapHandler {
        gesturePolicy: TapHandler.DragThreshold
        onPressedChanged: if (pressed) root.keyboardNavigation = false
    }

    Timer {
        id: keyLatch
        interval: Motion.standard
    }

    onActiveChanged: {
        keyboardNavigation = false;
        focusIndex = -1;
        if (active)
            Qt.callLater(() => { if (root.active) root.refreshDeviceSnapshot(); });
        if (!active) {
            openPicker = "";
            appsView = false;
            appsGroup = "playback";
        }
    }

    Keys.onEscapePressed: (event) => {
        if (root.openPicker.length > 0) {
            root.openPicker = "";
            event.accepted = true;
        }
    }

    function stepFocused(deltaPct, keyboardFeedback) {
        if (showApps)
            return focusAppRow(appList.currentIndex < 0 ? 0
                : appList.currentIndex + (deltaPct > 0 ? -1 : 1));
        keyboardNavigation = keyboardFeedback !== false;
        if (focusIndex < 0)
            focusIndex = 0;
        if (isStudio) {
            if (focusIndex === 0 && root.sink && root.sink.audio) {
                root.sink.audio.volume = Math.max(0, Math.min(1, root.sink.audio.volume + deltaPct / 100));
                return true;
            }
            if (focusIndex === 1 && root.source && root.source.audio) {
                root.source.audio.volume = Math.max(0, Math.min(1, root.source.audio.volume + deltaPct / 100));
                return true;
            }
            return false;
        }
        if (focusIndex < 0 || focusIndex >= faders.length)
            return false;
        faders[focusIndex].step(deltaPct);
        keyLatch.restart();
        return true;
    }

    function moveFocus(dir) {
        if (showApps)
            return;
        const count = isStudio ? 2 : faders.length;
        if (count <= 0)
            return;
        keyboardNavigation = true;
        focusIndex = focusIndex < 0 ? (dir > 0 ? 0 : count - 1)
                                    : (focusIndex + dir + count) % count;
        keyLatch.restart();
    }

    Component.onCompleted: {
        Devices.detect();
        if (root.active)
            root.refreshDeviceSnapshot();
    }

    property real pendingVibrance: -1
    property int pendingBacklight: -1
    property int previewBacklight: -1
    property var pendingDdc: ({})

    Connections {
        target: root
        function onOpenChanged() {
            if (root.open) {
                Devices.detect();
                NightLight.probe();
            }
        }
    }

    Connections {
        target: Backlight
        function onChanged() { root.previewBacklight = -1; }
    }

    Timer {
        id: vibDebounce
        interval: 160
        onTriggered: if (root.pendingVibrance >= 0) {
            Devices.setVibrance(root.pendingVibrance);
            root.pendingVibrance = -1;
        }
    }

    Timer {
        id: blDebounce
        interval: 160
        onTriggered: if (root.pendingBacklight >= 0) {
            Devices.setBacklight(root.pendingBacklight);
            root.pendingBacklight = -1;
        }
    }

    function scheduleDdc(bus, pct) {
        const clamped = Math.max(5, Math.min(100, Math.round(pct)));
        const next = Object.assign({}, root.pendingDdc || {});
        next[String(bus)] = clamped;
        root.pendingDdc = next;
        ddcDebounce.restart();
    }

    Timer {
        id: ddcDebounce
        interval: 160
        onTriggered: {
            const map = root.pendingDdc || {};
            const keys = Object.keys(map);
            for (let i = 0; i < keys.length; i++) {
                Devices.setBrightness(keys[i], map[keys[i]]);
            }
            root.pendingDdc = ({});
        }
    }

    PwObjectTracker {
        objects: [root.sink, root.source].concat(root.outputSinks).concat(root.inputSources).concat(root.active ? root.streamNodes : []).filter(Boolean)
    }

    component IconChip: Rectangle {
        id: chip
        property string glyph: ""
        property bool on: false
        property bool interactive: true
        property string tipTitle: ""
        property string tipDesc: ""
        signal toggled()

        width: Math.max(22, 24 * root.s)
        height: Math.max(22, 24 * root.s)
        radius: root.isStudio ? 7 * root.s : 8 * root.s
        color: chip.on
            ? (root.isStudio ? Qt.alpha(Theme.onGlow, 0.16) : Theme.frameBg)
            : (chipHover.hovered ? Theme.frameBg : "transparent")
        border.width: root.isStudio ? 0 : 1
        border.color: chip.on ? Theme.frameBorder : Theme.hairSoft
        Behavior on color { ColorAnimation { duration: Motion.fast } }

        GlyphIcon {
            anchors.centerIn: parent
            width: Math.max(13, 14 * root.s)
            height: Math.max(13, 14 * root.s)
            name: chip.glyph
            color: chip.on ? Theme.vermLit : Theme.iconDim
            stroke: 1.7
        }
        HoverHandler { id: chipHover }
        MouseArea {
            anchors.fill: parent
            enabled: chip.interactive
            cursorShape: chip.interactive ? Qt.PointingHandCursor : Qt.ArrowCursor
            onClicked: if (chip.interactive) chip.toggled()
        }

        Tooltip {
            s: root.s
            placement: "below"
            title: chip.tipTitle
            desc: chip.tipDesc
            show: chipHover.hovered
        }
    }

    component DevicePickerChip: Rectangle {
        id: dchip
        property string glyph: ""
        property bool open: false
        property string tip: ""
        signal toggled()

        width: Math.max(22, 24 * root.s)
        height: Math.max(22, 24 * root.s)
        radius: 8 * root.s
        color: dchip.open ? Qt.alpha(Theme.onGlow, 0.16)
            : (dchipHover.hovered ? Theme.frameBg : "transparent")
        border.width: 1
        border.color: dchip.open ? Qt.alpha(Theme.onGlow, 0.5) : Theme.hairSoft
        Behavior on color { ColorAnimation { duration: Motion.fast } }

        GlyphIcon {
            anchors.centerIn: parent
            width: Math.max(13, 14 * root.s)
            height: Math.max(13, 14 * root.s)
            name: dchip.glyph
            color: dchip.open ? Theme.vermLit : Theme.iconDim
            stroke: 1.7
        }
        HoverHandler { id: dchipHover }
        MouseArea {
            anchors.fill: parent
            cursorShape: Qt.PointingHandCursor
            onClicked: dchip.toggled()
        }

        Tooltip {
            s: root.s
            placement: "below"
            title: dchip.tip
            show: dchipHover.hovered && !dchip.open
        }
    }

    // Inline mute icon button used in Studio horizontal rows.
    component InlineMuteBtn: Rectangle {
        id: mb
        property string glyph: "speaker"
        property bool muted: false
        property bool interactive: true
        property string tip: ""
        signal toggled()
        Accessible.role: Accessible.Button
        Accessible.name: mb.muted ? "Unmute" : "Mute"
        Accessible.onPressAction: if (mb.interactive) mb.toggled()

        width: Math.max(20, 22 * root.s)
        height: Math.max(20, 22 * root.s)
        radius: 6 * root.s
        color: mbHover.hovered && mb.interactive ? Theme.frameBg : "transparent"

        GlyphIcon {
            anchors.centerIn: parent
            width: Math.max(12, 13.5 * root.s)
            height: Math.max(12, 13.5 * root.s)
            name: mb.glyph
            color: mb.muted ? Theme.mutedText : (mbHover.hovered ? Theme.primaryText : Theme.iconDim)
            stroke: 1.7
        }

        HoverHandler { id: mbHover }
        MouseArea {
            anchors.fill: parent
            enabled: mb.interactive
            cursorShape: mb.interactive ? Qt.PointingHandCursor : Qt.ArrowCursor
            Accessible.name: mb.muted ? "Unmute" : "Mute"
            onClicked: if (mb.interactive) mb.toggled()
        }

        Tooltip {
            s: root.s
            placement: "below"
            title: mb.tip
            show: mb.tip.length > 0 && mbHover.hovered
        }
    }

    // Studio horizontal audio/stream row with inline mute, app/media labels, and HFader.
    component StudioAudioRow: Item {
        id: srow
        property var node
        property string primaryLabel: ""
        property string secondaryLabel: ""
        property string tipDesc: ""
        property bool capture: false
        property bool stream: false
        property bool passive: false
        property bool rowFocused: false
        property bool showPicker: false
        signal deviceRequested()
        signal rowMoveRequested(int direction)
        signal rowFocusGained()
        function focusLevel(reason) { levelFader.forceActiveFocus(reason); }

        readonly property var audio: node && node.ready ? node.audio : null
        readonly property bool isMuted: audio ? audio.muted : false
        readonly property string iconName: capture
            ? (isMuted ? "mic-off" : "mic")
            : (isMuted ? "speaker-off" : "speaker")

        width: parent ? parent.width : 0
        height: srow.stream ? root.appRowHeight : Math.max(22, 24 * root.s)
        opacity: srow.passive ? 0.72 : 1


        InlineMuteBtn {
            id: muteBtn
            anchors.left: parent.left
            anchors.verticalCenter: parent.verticalCenter
            glyph: srow.iconName
            muted: srow.isMuted
            interactive: !!srow.audio
            tip: srow.audio ? (srow.isMuted ? "Unmute" : "Mute") : ""
            onToggled: if (srow.audio) srow.audio.muted = !srow.audio.muted
        }

        Item {
            id: labelWrap
            anchors.left: muteBtn.right
            anchors.leftMargin: 6 * root.s
            anchors.verticalCenter: parent.verticalCenter
            width: srow.stream ? Math.min(parent.width * 0.40, 144 * root.s)
                : Math.min(parent.width * 0.54, 178 * root.s)
            height: parent.height

            Row {
                visible: !srow.stream
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                spacing: 5 * root.s

                Text {
                    id: priTxt
                    width: Math.min(implicitWidth, secTxt.visible ? parent.width * 0.62 : parent.width)
                    text: srow.primaryLabel
                    textFormat: Text.PlainText
                    color: srow.isMuted ? Theme.mutedText : Theme.primaryText
                    font.family: Theme.font
                    font.pixelSize: Theme.px(10.5, root.s, 9.5)
                    font.weight: Font.Medium
                    elide: Text.ElideRight
                    maximumLineCount: 1
                }

                Text {
                    id: secTxt
                    visible: srow.secondaryLabel.length > 0
                    width: Math.max(0, parent.width - priTxt.width - parent.spacing)
                    text: srow.secondaryLabel
                    textFormat: Text.PlainText
                    color: Theme.secondaryText
                    font.family: Theme.font
                    font.pixelSize: Theme.px(9.5, root.s, 9)
                    font.weight: Font.Normal
                    elide: Text.ElideRight
                    maximumLineCount: 1
                }
            }

            Column {
                visible: srow.stream
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                spacing: 0
                Text {
                    width: parent.width
                    text: srow.primaryLabel
                    textFormat: Text.PlainText
                    color: srow.isMuted ? Theme.mutedText : Theme.primaryText
                    font.family: Theme.font
                    font.pixelSize: Theme.px(10.5, root.s, 9.5)
                    font.weight: Font.Medium
                    elide: Text.ElideRight
                    maximumLineCount: 1
                }
                Text {
                    visible: srow.secondaryLabel.length > 0
                    width: parent.width
                    text: srow.secondaryLabel
                    textFormat: Text.PlainText
                    color: Theme.secondaryText
                    font.family: Theme.font
                    font.pixelSize: Theme.px(9, root.s, 8)
                    elide: Text.ElideRight
                    maximumLineCount: 1
                }
            }

            MouseArea {
                anchors.fill: parent
                enabled: srow.showPicker && !srow.stream
                cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                onClicked: srow.deviceRequested()
            }

        }

        HFader {
            id: levelFader
            objectName: "studioAudioFader"
            anchors.left: labelWrap.right
            anchors.leftMargin: 8 * root.s
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            s: root.s
            on: !!srow.audio
            muted: srow.isMuted
            passive: srow.passive
            focused: srow.rowFocused
            accessibleName: srow.primaryLabel || "Volume"
            accessibleDescription: srow.tipDesc || srow.secondaryLabel
            rowNavigation: srow.stream
            muteShortcut: true
            onMoveRow: direction => srow.rowMoveRequested(direction)
            onKeyboardFocusVisibleChanged: if (keyboardFocusVisible) srow.rowFocusGained()
            onMuteRequested: if (srow.audio) srow.audio.muted = !srow.audio.muted
            value: srow.audio ? srow.audio.volume : 0
            valueLabel: !srow.audio ? "—" : (srow.isMuted ? "Muted" : Math.round(srow.audio.volume * 100) + "%")
            onMoved: v => { if (srow.audio) srow.audio.volume = v; }
            onCommitted: v => { if (srow.audio) srow.audio.volume = v; }
        }
    }

    // Studio horizontal display/vibrance row.
    component StudioValueRow: Item {
        id: vrow
        property string glyph: "sun"
        property string primaryLabel: ""
        property string secondaryLabel: ""
        property real value: 0.5
        property string valueLabel: ""
        property bool rowFocused: false
        signal moved(real v)
        signal committed(real v)

        width: parent ? parent.width : 0
        height: Math.max(22, 24 * root.s)


        GlyphIcon {
            id: vGlyph
            anchors.left: parent.left
            anchors.leftMargin: 4 * root.s
            anchors.verticalCenter: parent.verticalCenter
            width: Math.max(12, 13.5 * root.s)
            height: Math.max(12, 13.5 * root.s)
            name: vrow.glyph
            color: Theme.iconDim
            stroke: 1.7
        }

        Item {
            id: vLabelWrap
            anchors.left: vGlyph.right
            anchors.leftMargin: 10 * root.s
            anchors.verticalCenter: parent.verticalCenter
            width: Math.min(parent.width * 0.54, 178 * root.s)
            height: parent.height

            Row {
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                spacing: 5 * root.s

                Text {
                    id: vPri
                    width: Math.min(implicitWidth, vSec.visible ? parent.width * 0.65 : parent.width)
                    text: vrow.primaryLabel
                    textFormat: Text.PlainText
                    color: Theme.primaryText
                    font.family: Theme.font
                    font.pixelSize: Theme.px(10.5, root.s, 9.5)
                    font.weight: Font.Medium
                    elide: Text.ElideRight
                    maximumLineCount: 1
                }

                Text {
                    id: vSec
                    visible: vrow.secondaryLabel.length > 0
                    width: Math.max(0, parent.width - vPri.width - parent.spacing)
                    text: vrow.secondaryLabel
                    textFormat: Text.PlainText
                    color: Theme.secondaryText
                    font.family: Theme.font
                    font.pixelSize: Theme.px(9.5, root.s, 9)
                    elide: Text.ElideRight
                    maximumLineCount: 1
                }
            }

        }

        HFader {
            anchors.left: vLabelWrap.right
            anchors.leftMargin: 8 * root.s
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            s: root.s
            focused: vrow.rowFocused
            accessibleName: vrow.primaryLabel || "Level"
            value: vrow.value
            valueLabel: vrow.valueLabel
            onMoved: v => vrow.moved(v)
            onCommitted: v => vrow.committed(v)
        }
    }

    // ------------------------------------------------------------------
    // Shared Header with Segmented System / Apps Tab
    // ------------------------------------------------------------------
    Item {
        id: header
        objectName: "mixerHeader"
        z: 5
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        height: (root.isStudio ? 22 : 24) * root.s

        Row {
            anchors.left: parent.left
            anchors.verticalCenter: parent.verticalCenter
            spacing: 8 * root.s

            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: root.isStudio ? "Mixer" : "MIXER"
                textFormat: Text.PlainText
                color: Theme.isLight ? Theme.secondaryText : Theme.subtle
                font.family: Theme.font
                font.pixelSize: root.isStudio ? Theme.px(12.5, root.s, 11) : Theme.px(10, root.s, 9.5)
                font.weight: Font.DemiBold
                font.capitalization: root.isStudio ? Font.MixedCase : Font.AllUppercase
                font.letterSpacing: 1.6 * root.s
            }

            // Segmented System | Apps · N tab control
            Rectangle {
                id: tabBar
                visible: root.streamCount > 0 || root.showApps
                anchors.verticalCenter: parent.verticalCenter
                height: Math.max(19, Math.round((root.isStudio ? 21 : 20) * root.s))
                width: tabRow.implicitWidth + 4 * root.s
                radius: root.isStudio ? height / 2 : 7 * root.s
                color: root.isStudio ? root.groupBg : Theme.frameBg
                border.width: root.isStudio ? 0 : 1
                border.color: Theme.hairSoft

                Row {
                    id: tabRow
                    anchors.centerIn: parent
                    spacing: 2 * root.s

                    Rectangle {
                        id: sysTab
                        readonly property bool activeTab: !root.showApps
                        width: sysTabLbl.implicitWidth + 12 * root.s
                        height: tabBar.height - 4 * root.s
                        radius: root.isStudio ? height / 2 : 5 * root.s
                        color: activeTab
                            ? (root.isStudio ? Theme.accentFill : Qt.alpha(Theme.onGlow, 0.22))
                            : "transparent"
                        Behavior on color { ColorAnimation { duration: Motion.fast } }

                        Text {
                            id: sysTabLbl
                            anchors.centerIn: parent
                            text: "System"
                            textFormat: Text.PlainText
                            color: sysTab.activeTab
                                ? (root.isStudio ? Theme.accentFillInk : Theme.cream)
                                : Theme.secondaryText
                            font.family: Theme.font
                            font.pixelSize: Theme.px(9.5, root.s, 9)
                            font.weight: sysTab.activeTab ? Font.DemiBold : Font.Medium
                        }

                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                root.openPicker = "";
                                root.appsView = false;
                            }
                        }
                    }

                    Rectangle {
                        id: appsTab
                        readonly property bool activeTab: root.showApps
                        width: appsTabLbl.implicitWidth + 12 * root.s
                        height: tabBar.height - 4 * root.s
                        radius: root.isStudio ? height / 2 : 5 * root.s
                        color: activeTab
                            ? (root.isStudio ? Theme.accentFill : Qt.alpha(Theme.onGlow, 0.22))
                            : "transparent"
                        Behavior on color { ColorAnimation { duration: Motion.fast } }

                        Text {
                            id: appsTabLbl
                            anchors.centerIn: parent
                            text: "Apps · " + root.streamCount
                            textFormat: Text.PlainText
                            color: appsTab.activeTab
                                ? (root.isStudio ? Theme.accentFillInk : Theme.cream)
                                : Theme.secondaryText
                            font.family: Theme.font
                            font.pixelSize: Theme.px(9.5, root.s, 9)
                            font.weight: appsTab.activeTab ? Font.DemiBold : Font.Medium
                            font.features: { "tnum": 1 }
                        }

                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                root.openPicker = "";
                                if (!root.appsView)
                                    root.appsGroup = root.playbackStreams.length > 0 ? "playback" : "capture";
                                root.appsView = true;
                            }
                        }
                    }
                }
            }
        }

        Row {
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            spacing: 5 * root.s

            DevicePickerChip {
                visible: !root.isStudio
                glyph: "speaker"
                open: root.openPicker === "out"
                tip: "Output device"
                onToggled: root.openPicker = root.openPicker === "out" ? "" : "out"
            }
            DevicePickerChip {
                visible: !root.isStudio
                glyph: "mic"
                open: root.openPicker === "in"
                tip: "Input device"
                onToggled: root.openPicker = root.openPicker === "in" ? "" : "in"
            }
            IconChip {
                glyph: "dnd"
                on: Flags.dnd
                tipTitle: "Do not disturb"
                tipDesc: "Silence notifications"
                onToggled: Flags.dnd = !Flags.dnd
            }
            IconChip {
                glyph: "awake"
                on: Flags.keepAwake
                tipTitle: "Keep awake"
                tipDesc: "Block sleep & screen-off"
                onToggled: Flags.keepAwake = !Flags.keepAwake
            }
            IconChip {
                glyph: "sun"
                on: NightLight.enabled
                interactive: NightLight.available || Flags.nightLightMode !== "off"
                tipTitle: "Night light"
                tipDesc: NightLight.available ? "Warm the screen" : NightLight.unavailableReason
                onToggled: NightLight.setMode(Flags.nightLightMode === "off" ? "on" : "off")
            }
        }
    }

    Rectangle {
        id: divider
        anchors.top: header.bottom
        anchors.topMargin: (root.isStudio ? 6 : 8) * root.s
        anchors.left: parent.left
        anchors.right: parent.right
        height: 1
        color: Theme.hairSoft
        visible: !root.isStudio
    }

    // ------------------------------------------------------------------
    // Shared Device Picker Overlay
    // ------------------------------------------------------------------
    component DeviceMenu: Item {
        id: menu
        objectName: "audioDeviceMenu:" + kind
        property string kind: ""
        property var model: []
        property var current
        signal pick(var node)

        readonly property bool open: root.openPicker === kind
        z: 7
        visible: open
        anchors.top: divider.bottom
        anchors.topMargin: 5 * root.s
        anchors.right: parent.right
        width: Math.min(parent.width, 300 * root.s)
        height: panel.height

        Rectangle {
            anchors.fill: panel
            visible: menu.open
            radius: panel.radius
            color: Theme.cardBot
            layer.enabled: true
            layer.effect: MultiEffect {
                shadowEnabled: true
                shadowColor: Theme.shadow
                shadowBlur: 0.6
                shadowVerticalOffset: 4 * root.s
            }
        }

        Rectangle {
            id: panel
            anchors.top: parent.top
            anchors.left: parent.left
            anchors.right: parent.right
            height: Math.min(Math.max(1, menu.model.length) * 24 * root.s + 4 * root.s, 148 * root.s)
            clip: true
            radius: 9 * root.s
            gradient: Gradient {
                GradientStop { position: 0.0; color: Theme.cardTop }
                GradientStop { position: 1.0; color: Theme.cardBot }
            }
            border.width: 1
            border.color: Theme.frameBorder

            Text {
                anchors.centerIn: parent
                visible: menu.model.length === 0
                text: root.deviceSnapshot ? "No devices"
                    : (root.deviceSnapshotError ? "Unable to check devices" : "Checking devices…")
                color: Theme.mutedText
                font.family: Theme.font
                font.pixelSize: Theme.px(10, root.s, 9.5)
            }

            ListView {
                anchors.fill: parent
                anchors.margins: 2 * root.s
                clip: true
                boundsBehavior: Flickable.StopAtBounds
                model: menu.model

                delegate: Rectangle {
                    id: devRow
                    required property var modelData
                    readonly property bool current: menu.current === modelData

                    width: ListView.view.width
                    height: 24 * root.s
                    radius: 7 * root.s
                    color: devRowHover.hovered ? Theme.frameBg
                        : (devRow.current ? Qt.alpha(Theme.onGlow, 0.16) : "transparent")

                    HoverHandler { id: devRowHover }

                    Text {
                        anchors.left: parent.left
                        anchors.leftMargin: 9 * root.s
                        anchors.right: parent.right
                        anchors.rightMargin: 9 * root.s
                        anchors.verticalCenter: parent.verticalCenter
                        text: root.deviceLabel(devRow.modelData)
                        textFormat: Text.PlainText
                        elide: Text.ElideRight
                        color: devRow.current ? Theme.primaryText : Theme.secondaryText
                        font.family: Theme.font
                        font.pixelSize: Theme.px(10.5, root.s, 9.5)
                        font.weight: devRow.current ? Font.DemiBold : Font.Medium
                    }

                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            menu.pick(devRow.modelData);
                            root.openPicker = "";
                        }
                    }
                }
            }
        }
    }

    DeviceMenu {
        kind: "out"
        model: root.outputSinks
        current: root.sink
        onPick: (node) => Pipewire.preferredDefaultAudioSink = node
    }

    DeviceMenu {
        kind: "in"
        model: root.inputSources
        current: root.source
        onPick: (node) => Pipewire.preferredDefaultAudioSource = node
    }

    // ------------------------------------------------------------------
    // CLASSIC (Direction A): Vertical tactile fader console
    // ------------------------------------------------------------------
    component AudioFader: VFader {
        id: audioFader
        objectName: "audioFader"
        property var node
        property string label
        property string secLabel: ""
        property string tip: ""
        property bool capture: false
        property bool stream: false
        signal deviceRequested()
        readonly property var audio: node && node.ready ? node.audio : null
        readonly property bool isMuted: audio ? audio.muted : false
        s: root.s
        icon: capture ? (isMuted ? "mic-off" : "mic") : (isMuted ? "speaker-off" : "speaker")
        subLabel: label
        secondaryLabel: secLabel
        tipTitle: label
        tipDesc: tip.length > 0 ? tip : secLabel
        subPersistent: true
        value: audio ? audio.volume : 0
        valueLabel: !audio ? "—" : (isMuted ? "Muted" : Math.round(audio.volume * 100) + "%")
        function toggleMute() {
            if (audio)
                audio.muted = !audio.muted;
        }
        onMoved: v => { if (audio) audio.volume = v; }
        Keys.onSpacePressed: toggleMute()

        MouseArea {
            anchors.bottom: parent.bottom
            anchors.bottomMargin: audioFader.secondaryLabel.length > 0 ? 22 * root.s : 12 * root.s
            anchors.horizontalCenter: parent.horizontalCenter
            width: 24 * root.s
            height: 20 * root.s
            enabled: !!audioFader.audio
            cursorShape: Qt.PointingHandCursor
            Accessible.name: audioFader.isMuted ? "Unmute" : "Mute"
            onClicked: audioFader.toggleMute()
        }
        MouseArea {
            anchors.bottom: parent.bottom
            width: parent.width
            height: audioFader.secondaryLabel.length > 0 ? 22 * root.s : 12 * root.s
            enabled: !audioFader.stream
            cursorShape: Qt.PointingHandCursor
            onClicked: audioFader.deviceRequested()
        }
    }

    Item {
        id: classicSystemRow
        visible: !root.isStudio && !root.showApps
        anchors.top: divider.bottom
        anchors.topMargin: 8 * root.s
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom

        readonly property real colW: Math.min(112 * root.s, width / Math.max(1, root.faderCount))
        readonly property real groupW: root.faderCount * colW
        readonly property real groupX: (width - groupW) / 2
        objectName: "mixerSystemRow"

        // Group captions
        Text {
            visible: root.classicDisplayCount > 0
            x: classicSystemRow.groupX
            width: root.classicDisplayCount * classicSystemRow.colW
            horizontalAlignment: Text.AlignHCenter
            text: "DISPLAYS"
            textFormat: Text.PlainText
            color: Theme.mutedText
            font.family: Theme.font
            font.pixelSize: Theme.px(8.5, root.s, 8)
            font.weight: Font.DemiBold
            font.capitalization: Font.AllUppercase
            font.letterSpacing: 1.1 * root.s
        }

        Text {
            x: classicSystemRow.groupX + root.classicDisplayCount * classicSystemRow.colW
            width: 2 * classicSystemRow.colW
            horizontalAlignment: Text.AlignHCenter
            text: "AUDIO DEVICES"
            textFormat: Text.PlainText
            color: Theme.mutedText
            font.family: Theme.font
            font.pixelSize: Theme.px(8.5, root.s, 8)
            font.weight: Font.DemiBold
            font.capitalization: Font.AllUppercase
            font.letterSpacing: 1.1 * root.s
        }

        // Hairline split between Displays and Audio Devices
        Rectangle {
            visible: root.classicDisplayCount > 0
            x: classicSystemRow.groupX + root.classicDisplayCount * classicSystemRow.colW
            y: 12 * root.s
            width: 1
            height: parent.height - 20 * root.s
            color: Theme.hairSoft
        }

        Row {
            id: faderRow
            anchors.top: parent.top
            anchors.topMargin: 14 * root.s
            x: classicSystemRow.groupX
            width: classicSystemRow.groupW
            anchors.bottom: parent.bottom
            spacing: 0
            objectName: "mixerSystemFaders"

            Repeater {
                id: brRep
                model: Devices.ddcMonitors

                VFader {
                    id: brFader
                    required property var modelData
                    required property int index

                    property int pct: modelData.brightness

                    width: classicSystemRow.colW
                    height: faderRow.height
                    s: root.s
                    icon: "sun"
                    subLabel: root.multipleBrightnessControls ? modelData.label : "Brightness"
                    subPersistent: root.multipleBrightnessControls
                    focused: root.focusVisualActive && root.focusIndex === index
                    value: pct / 100
                    valueLabel: pct + "%"
                    onMoved: (v) => pct = Math.max(5, Math.min(100, Math.round(v * 100)))
                    onCommitted: (v) => root.scheduleDdc(brFader.modelData.bus, v * 100)
                }
            }

            Loader {
                id: blLoader
                active: root.backlightBrightnessAvailable
                visible: active
                width: active ? classicSystemRow.colW : 0
                height: faderRow.height

                sourceComponent: VFader {
                    width: classicSystemRow.colW
                    height: faderRow.height
                    s: root.s
                    icon: "sun"
                    subLabel: root.multipleBrightnessControls ? "Built-in Display" : "Brightness"
                    tipTitle: "Built-in Display"
                    subPersistent: root.multipleBrightnessControls
                    focused: root.focusVisualActive && root.focusIndex === brRep.count
                    value: root.previewBacklight >= 0 ? root.previewBacklight / 100 : Backlight.brightness
                    valueLabel: (root.previewBacklight >= 0 ? root.previewBacklight : Math.round(Backlight.brightness * 100)) + "%"
                    onMoved: (v) => root.previewBacklight = Math.max(1, Math.min(100, Math.round(v * 100)))
                    onCommitted: (v) => {
                        root.previewBacklight = Math.max(1, Math.min(100, Math.round(v * 100)));
                        root.pendingBacklight = root.previewBacklight;
                        blDebounce.restart();
                    }
                }
            }

            Loader {
                id: vibLoader
                active: Devices.vibranceAvailable
                visible: active
                width: active ? classicSystemRow.colW : 0
                height: faderRow.height

                sourceComponent: VFader {
                    width: classicSystemRow.colW
                    height: faderRow.height
                    s: root.s
                    icon: "monitor"
                    subLabel: "Vibrance"
                    subPersistent: true
                    focused: root.focusVisualActive && root.focusIndex === root.faders.indexOf(vibLoader.item)
                    value: Devices.vibrance / 100
                    valueLabel: Devices.vibrance + "%"
                    onMoved: (v) => Devices.vibrance = Math.round(v * 100)
                    onCommitted: (v) => { root.pendingVibrance = v * 100; vibDebounce.restart(); }
                }
            }

            AudioFader {
                id: volFader
                width: classicSystemRow.colW
                height: faderRow.height
                node: root.sink
                focused: root.focusVisualActive && root.focusIndex === root.faders.indexOf(volFader)
                label: root.deviceLabel(node) || "No output"
                secLabel: "Output"
                onDeviceRequested: root.openPicker = root.openPicker === "out" ? "" : "out"
            }

            AudioFader {
                id: micFader
                width: classicSystemRow.colW
                height: faderRow.height
                node: root.source
                capture: true
                focused: root.focusVisualActive && root.focusIndex === root.faders.indexOf(micFader)
                label: root.deviceLabel(node) || "No mic"
                secLabel: "Input"
                onDeviceRequested: root.openPicker = root.openPicker === "in" ? "" : "in"
            }
        }
    }

    // One Apps list for both visual styles. Separate counts are real
    // controls, not headings that scroll away or empty collapsible columns.
    component AppGroupTab: Control {
        id: groupTab
        property string group: ""
        property string label: ""
        property bool selected: false
        activeFocusOnTab: enabled
        padding: 0
        implicitWidth: tabLabel.implicitWidth + 16 * root.s
        implicitHeight: Math.max(20, Math.round(22 * root.s))
        Accessible.role: Accessible.Button
        Accessible.name: label
        Accessible.checkable: true
        Accessible.checked: selected
        Accessible.onPressAction: if (enabled) root.selectAppsGroup(group)
        background: Rectangle {
            radius: root.isStudio ? height / 2 : 7 * root.s
            color: groupTab.selected ? (root.isStudio ? Theme.accentFill : Qt.alpha(Theme.onGlow, 0.22))
                : (groupTab.hovered && groupTab.enabled ? Theme.frameBg : "transparent")
            border.width: groupTab.activeFocus && (groupTab.focusReason === Qt.TabFocusReason
                || groupTab.focusReason === Qt.BacktabFocusReason) ? 1 : 0
            border.color: Theme.focusRing
        }
        contentItem: Text {
            id: tabLabel
            text: groupTab.label
            horizontalAlignment: Text.AlignHCenter
            verticalAlignment: Text.AlignVCenter
            textFormat: Text.PlainText
            color: groupTab.selected ? (root.isStudio ? Theme.accentFillInk : Theme.cream)
                : (groupTab.enabled ? Theme.secondaryText : Theme.mutedText)
            opacity: groupTab.enabled ? 1 : 0.65
            font.family: Theme.font
            font.pixelSize: Theme.px(9.5, root.s, 9)
            font.weight: groupTab.selected ? Font.DemiBold : Font.Medium
        }
        MouseArea {
            anchors.fill: parent
            cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
            enabled: groupTab.enabled
            onClicked: root.selectAppsGroup(groupTab.group)
        }
        Keys.onSpacePressed: { if (enabled) root.selectAppsGroup(group); }
        Keys.onReturnPressed: { if (enabled) root.selectAppsGroup(group); }
    }

    Item {
        id: appsArea
        objectName: "mixerAppsArea"
        visible: root.showApps
        anchors.top: divider.bottom
        anchors.topMargin: 6 * root.s
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom

        Rectangle {
            anchors.fill: appFilterRow
            anchors.margins: -2 * root.s
            radius: root.isStudio ? height / 2 : 8 * root.s
            color: Theme.frameBg
            border.width: root.isStudio ? 0 : 1
            border.color: Theme.hairSoft
        }
        Row {
            id: appFilterRow
            objectName: "mixerAppsTabs"
            anchors.top: parent.top
            anchors.left: parent.left
            anchors.leftMargin: 2 * root.s
            spacing: 2 * root.s
            AppGroupTab {
                objectName: "mixerPlaybackTab"
                group: "playback"
                label: "Playback · " + root.playbackStreams.length
                selected: root.effectiveAppsGroup === group
                enabled: root.playbackStreams.length > 0
            }
            AppGroupTab {
                objectName: "mixerCaptureTab"
                group: "capture"
                label: "Capture · " + root.captureAndMonitorStreams.length
                selected: root.effectiveAppsGroup === group
                enabled: root.captureAndMonitorStreams.length > 0
            }
        }
        Text {
            anchors.right: parent.right
            anchors.verticalCenter: appFilterRow.verticalCenter
            visible: appList.overflow
            readonly property int first: Math.max(0, Math.min(root.selectedAppStreams.length - root.appVisibleRows,
                Math.round((appList.contentY - appList.originY) / (root.appRowHeight + root.appRowGap))))
            text: (first + 1) + "–" + Math.min(root.selectedAppStreams.length, first + root.appVisibleRows)
                + " of " + root.selectedAppStreams.length
            textFormat: Text.PlainText
            color: Theme.mutedText
            font.family: Theme.font
            font.pixelSize: Theme.px(9, root.s, 8)
            font.features: { "tnum": 1 }
        }

        ListView {
            id: appList
            objectName: "mixerAppsList"
            anchors.top: appFilterRow.bottom
            anchors.topMargin: 6 * root.s
            anchors.left: parent.left
            anchors.right: parent.right
            height: root.appListHeight
            spacing: root.appRowGap
            clip: true
            visible: root.selectedAppStreams.length > 0
            model: root.showApps ? root.selectedAppStreams : []
            currentIndex: -1
            cacheBuffer: 8 * (root.appRowHeight + root.appRowGap)
            boundsBehavior: Flickable.StopAtBounds
            flickableDirection: Flickable.VerticalFlick
            snapMode: ListView.SnapToItem
            readonly property bool overflow: root.selectedAppStreams.length > root.appVisibleRows
            ScrollBar.vertical: ScrollBar {
                id: appScrollbar
                objectName: "mixerAppsScrollbar"
                policy: appList.overflow ? ScrollBar.AlwaysOn : ScrollBar.AlwaysOff
                width: Math.max(8, 8 * root.s)
                padding: 2 * root.s
                minimumSize: 0.18
                background: Rectangle { radius: width / 2; color: Theme.frameBorder }
                contentItem: Rectangle {
                    implicitWidth: 5 * root.s
                    radius: width / 2
                    color: Theme.accentText
                    opacity: appScrollbar.pressed ? 1 : 0.9
                }
            }
            Keys.onPressed: event => {
                if (event.key === Qt.Key_PageDown)
                    event.accepted = root.focusAppRow((currentIndex < 0 ? 0 : currentIndex) + root.appVisibleRows);
                else if (event.key === Qt.Key_PageUp)
                    event.accepted = root.focusAppRow((currentIndex < 0 ? 0 : currentIndex) - root.appVisibleRows);
                else if (event.key === Qt.Key_Home)
                    event.accepted = root.focusAppRow(0);
                else if (event.key === Qt.Key_End)
                    event.accepted = root.focusAppRow(root.selectedAppStreams.length - 1);
            }

            delegate: StudioAudioRow {
                id: appRow
                required property var modelData
                required property int index
                objectName: "mixerAppRow"
                width: appList.width - (appList.overflow ? 12 * root.s : 0)
                node: modelData
                stream: true
                capture: node.type === PwNodeType.AudioInStream
                passive: root.streamIsPassive(node)
                primaryLabel: root.streamAppName(node)
                secondaryLabel: root.streamSecondary(node)
                tipDesc: root.streamFullTip(node)
                onRowMoveRequested: direction => root.focusAppRow(index + direction)
                onRowFocusGained: {
                    appList.currentIndex = index;
                    appList.positionViewAtIndex(index, ListView.Contain);
                }
            }
        }
        Text {
            anchors.top: appFilterRow.bottom
            anchors.topMargin: 13 * root.s
            anchors.horizontalCenter: parent.horizontalCenter
            visible: root.selectedAppStreams.length === 0
            text: "No active audio streams"
            textFormat: Text.PlainText
            color: Theme.mutedText
            font.family: Theme.font
            font.pixelSize: Theme.px(10, root.s, 9.5)
        }
    }

    // ------------------------------------------------------------------
    // STUDIO (Direction B): Borderless tonal wells + horizontal faders
    // ------------------------------------------------------------------
    Flickable {
        id: studioView
        visible: root.isStudio && !root.showApps
        anchors.top: header.bottom
        anchors.topMargin: 6 * root.s
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        contentWidth: width
        contentHeight: studioCol.implicitHeight
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

        Column {
            id: studioCol
            width: studioView.width
            spacing: 6 * root.s

            // Studio System: Audio Devices tonal well
            Rectangle {
                visible: !root.showApps
                width: parent.width
                height: audioWellCol.implicitHeight + 12 * root.s
                radius: 10 * root.s
                color: root.groupBg
                border.width: root.groupBorderWidth
                border.color: root.groupBorder

                Column {
                    id: audioWellCol
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: parent.top
                    anchors.margins: 8 * root.s
                    anchors.topMargin: 6 * root.s
                    spacing: 2 * root.s

                    Item {
                        width: parent.width
                        height: Math.max(13, 14 * root.s)
                        Text {
                            anchors.left: parent.left
                            anchors.verticalCenter: parent.verticalCenter
                            text: "Audio devices"
                            textFormat: Text.PlainText
                            color: Theme.secondaryText
                            font.family: Theme.font
                            font.pixelSize: Theme.px(9.5, root.s, 8.5)
                            font.weight: Font.Medium
                        }
                        Text {
                            anchors.right: parent.right
                            anchors.verticalCenter: parent.verticalCenter
                            text: "Click icon to mute · name to switch"
                            textFormat: Text.PlainText
                            color: Theme.mutedText
                            font.family: Theme.font
                            font.pixelSize: Theme.px(8.5, root.s, 8)
                        }
                    }

                    StudioAudioRow {
                        node: root.sink
                        primaryLabel: root.deviceLabel(node) || "No output"
                        secondaryLabel: "Default output"
                        showPicker: true
                        rowFocused: root.keyboardNavigation && root.focusIndex === 0
                        onDeviceRequested: root.openPicker = root.openPicker === "out" ? "" : "out"
                    }

                    StudioAudioRow {
                        node: root.source
                        capture: true
                        primaryLabel: root.deviceLabel(node) || "No microphone"
                        secondaryLabel: "Microphone"
                        showPicker: true
                        rowFocused: root.keyboardNavigation && root.focusIndex === 1
                        onDeviceRequested: root.openPicker = root.openPicker === "in" ? "" : "in"
                    }
                }
            }

            // Studio System: Display brightness & vibrance tonal well
            Rectangle {
                visible: !root.showApps && root.classicDisplayCount > 0
                width: parent.width
                height: dispWellCol.implicitHeight + 12 * root.s
                radius: 10 * root.s
                color: root.groupBg
                border.width: root.groupBorderWidth
                border.color: root.groupBorder

                Column {
                    id: dispWellCol
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: parent.top
                    anchors.margins: 8 * root.s
                    anchors.topMargin: 6 * root.s
                    spacing: 2 * root.s

                    Item {
                        width: parent.width
                        height: Math.max(13, 14 * root.s)
                        Text {
                            anchors.left: parent.left
                            anchors.verticalCenter: parent.verticalCenter
                            text: "Display brightness"
                            textFormat: Text.PlainText
                            color: Theme.secondaryText
                            font.family: Theme.font
                            font.pixelSize: Theme.px(9.5, root.s, 8.5)
                            font.weight: Font.Medium
                        }
                        Text {
                            anchors.right: parent.right
                            anchors.verticalCenter: parent.verticalCenter
                            text: root.brightnessControlCount + (root.brightnessControlCount === 1 ? " monitor" : " monitors")
                            textFormat: Text.PlainText
                            color: Theme.mutedText
                            font.family: Theme.font
                            font.pixelSize: Theme.px(8.5, root.s, 8)
                            font.features: { "tnum": 1 }
                        }
                    }

                    Repeater {
                        model: Devices.ddcMonitors
                        StudioValueRow {
                            id: sBrRow
                            required property var modelData
                            property int pct: modelData.brightness
                            glyph: "sun"
                            primaryLabel: modelData.label || ("Display " + modelData.bus)
                            secondaryLabel: modelData.bus ? ("DDC " + modelData.bus) : ""
                            value: pct / 100
                            valueLabel: pct + "%"
                            onMoved: v => pct = Math.max(5, Math.min(100, Math.round(v * 100)))
                            onCommitted: v => root.scheduleDdc(sBrRow.modelData.bus, v * 100)
                        }
                    }

                    StudioValueRow {
                        visible: root.backlightBrightnessAvailable
                        glyph: "sun"
                        primaryLabel: root.multipleBrightnessControls ? "Built-in Display" : "Brightness"
                        secondaryLabel: "Backlight"
                        value: root.previewBacklight >= 0 ? root.previewBacklight / 100 : Backlight.brightness
                        valueLabel: (root.previewBacklight >= 0 ? root.previewBacklight : Math.round(Backlight.brightness * 100)) + "%"
                        onMoved: v => root.previewBacklight = Math.max(1, Math.min(100, Math.round(v * 100)))
                        onCommitted: v => {
                            root.previewBacklight = Math.max(1, Math.min(100, Math.round(v * 100)));
                            root.pendingBacklight = root.previewBacklight;
                            blDebounce.restart();
                        }
                    }

                    StudioValueRow {
                        visible: Devices.vibranceAvailable
                        glyph: "monitor"
                        primaryLabel: "Vibrance"
                        secondaryLabel: "Saturation"
                        value: Devices.vibrance / 100
                        valueLabel: Devices.vibrance + "%"
                        onMoved: v => Devices.vibrance = Math.round(v * 100)
                        onCommitted: v => { root.pendingVibrance = v * 100; vibDebounce.restart(); }
                    }
                }
            }


        }
    }

    MouseArea {
        id: wheelArea
        enabled: root.active && !root.showApps && !root.isStudio && root.openPicker.length === 0
        anchors.fill: parent
        acceptedButtons: Qt.NoButton
        property real acc: 0
        property int wheelTarget: -1
        function clearWheel() { acc = 0; wheelTarget = -1; }
        onEnabledChanged: if (!enabled) clearWheel()
        onWheel: event => {
            // Use this event's actual position, not a stale mouse/keyboard
            // selection. Headers, margins and pickers never turn a fader.
            const target = root.faderIndexAt(event.x, event.y);
            if (target < 0 || event.angleDelta.y === 0) {
                clearWheel();
                event.accepted = false;
                return;
            }
            if (wheelTarget !== target) {
                clearWheel();
                wheelTarget = target;
            }
            acc += event.angleDelta.y / 120;
            const notches = Math.trunc(acc);
            if (notches !== 0) {
                root.focusIndex = target;
                if (root.stepFocused(notches * 5, false))
                    acc -= notches;
            }
            event.accepted = true;
        }
    }
}
