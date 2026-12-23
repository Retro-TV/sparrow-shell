pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io

/**
 * Screen-recorder backend, shared by the RECORD surface, the pill's hover
 * cluster record indicator and the record OSD. gpu-screen-recorder is the
 * encoder (cross-vendor nvenc/vaapi/cpu); this singleton owns the capture
 * settings, builds the argv from them, starts and stops the recorder and keeps
 * a live `recording` flag polled from the real process so an externally started
 * or stopped recorder is reflected too.
 *
 * The capture target is chosen at leisure BEFORE any countdown, so the user
 * picks WHAT to record with no recording running yet. The surface calls one of
 * two resolvers, each emitting `targetReady(token)` on a valid pick or
 * `targetAborted()` on cancel: `prepareScreen(name)` resolves synchronously to a
 * monitor connector name (`-w DP-1`, falling back to `-w screen`);
 * `prepareWindow()` feeds active floating-window rectangles from Niri IPC to
 * `slurp` for one combined Window / Region pick — clicking a floating window
 * snaps to it, while dragging anywhere draws a freeform region. Niri 26.04 does
 * not expose tiled-window viewport positions, so tiled windows can be captured
 * by drawing a region around them but cannot be click-snapped. Only after
 * `targetReady` does the surface run its countdown and call `start(token)`, so
 * the order is pick → countdown → record. Audio uses gsr's device aliases (`default_output` for desktop,
 * `default_input` for the mic) so no device id is ever hardcoded; the surface's
 * faders set the captured level by driving the default sink/source through
 * Pipewire. Stop sends SIGINT, which makes gsr finalise and save the file, then
 * notify-send announces the saved file; a recorder that exits non-zero before it
 * ever started reports its stderr and resets. The on-pill record OSD shows the
 * started/stopped state, so the start is not also pushed as a notification.
 *
 * The output directory is the Flags-persisted `recordDir`, falling back to
 * `$HOME/Videos/Recordings`; Recorder's XDG desktop portal chooser writes the
 * chosen path back to Flags so the displayed path, Open action and recent list
 * all follow it. A `recording` poll reconciles an
 * externally started or stopped recorder so the state is never stale.
 *
 * The recent list carries a cover thumbnail per clip: `refreshRecent()` first
 * runs the thumb script (ffmpeg extracts a single frame into a cache dir under
 * `$XDG_CACHE_HOME/sparrow-shell/rec-thumbs`, skipping clips already cached) and only
 * then re-reads the list, so each entry's `thumb` path is on disk by the time
 * the filmstrip binds to it. Entries are `{ path, name, mtime, sizeLabel,
 * thumb }`.
 */
Singleton {
    id: root

    readonly property string home: Quickshell.env("HOME")
    readonly property string defaultDir: home + "/Videos/Recordings"
    readonly property string thumbDir: (Quickshell.env("XDG_CACHE_HOME") || (home + "/.cache")) + "/sparrow-shell/rec-thumbs/"
    readonly property string thumbScript: Quickshell.shellPath("scripts/rec-thumbs.sh")
    readonly property string windowPickerScript: Quickshell.shellPath("scripts/niri-record-window-pick.py")
    readonly property string outDir: {
        var d = Flags.recordDir;
        return d && d.length > 0 ? d : defaultDir;
    }

    onOutDirChanged: refreshRecent()

    property int fps: Flags.recordFps
    onFpsChanged: Flags.recordFps = fps
    property string quality: Flags.recordQuality
    onQualityChanged: Flags.recordQuality = quality
    property bool captureCursor: Flags.recordCursor
    onCaptureCursorChanged: Flags.recordCursor = captureCursor
    property bool micOn: Flags.recordMic
    onMicOnChanged: Flags.recordMic = micOn
    property bool desktopOn: Flags.recordDesktop
    onDesktopOnChanged: Flags.recordDesktop = desktopOn

    property bool recording: false
    property string detectedOwner: "none"
    property bool detectedCanStop: false
    property int captureGeneration: 0
    readonly property bool ownsRecorder: recProc.running && Number(recProc.processId) > 0
    readonly property string owner: ownsRecorder ? "sparrow" : detectedOwner
    readonly property bool externalRecording: owner === "gsr-ui" || owner === "external"
    readonly property bool canStop: ownsRecorder || (owner === "gsr-ui" && detectedCanStop
        && !recProc.running && !externalStopProc.running)
    property var lastCapture: null
    property string captureTarget: ""
    property bool replayAvailable: false
    property bool replayActive: false
    property string replayFeedback: ""
    readonly property bool replayBusy: replayCommand.running

    function replayAction(action) {
        if (!replayAvailable || replayBusy || recording || ownsRecorder || counting
                || (action === "start-replay" ? replayActive
                    : !replayActive || (action !== "stop-replay" && action !== "replay-save")))
            return;
        replayFeedback = "";
        replayCommand.action = action;
        replayCommand.command = action === "start-replay"
            ? ["python3", Quickshell.shellPath("scripts/gsr_replay.py")]
            : ["timeout", "4", "gsr-ui-cli", action];
        replayCommand.running = true;
    }

    onRecorderOpenChanged: if (recorderOpen && !replayStatus.running) replayStatus.running = true

    Timer {
        interval: 4000
        repeat: true
        running: root.recorderOpen
        onTriggered: if (!replayStatus.running && !replayCommand.running) replayStatus.running = true
    }

    Process {
        id: replayStatus
        command: ["timeout", "3", "gsr-ui-cli", "recording-status"]
        stdout: StdioCollector { id: replayStatusOutput }
        onExited: code => {
            root.replayAvailable = code === 0;
            root.replayActive = code === 0 && replayStatusOutput.text.trim().split(/\s+/).includes("replay");
        }
    }

    Process {
        id: replayCommand
        property string action: ""
        onExited: code => {
            root.replayFeedback = action === "start-replay" && code === 3 ? "Another replay buffer is running"
                : code !== 0 ? "Replay request failed"
                : action === "replay-save" ? "Clip save requested" : "";
            if (!replayStatus.running)
                replayStatus.running = true;
        }
    }

    property bool recorderOpen: false
    /** True while the external XDG folder chooser owns focus, so the Pill layer releases its full-screen input grab. */
    property bool folderPickerOpen: false
    property string currentFile: ""
    property var recent: []
    readonly property int recentCount: recent.length

    /**
     * Pre-roll countdown, owned here rather than in the surface so the quick-record
     * IPC flow works with no surface open. `beginCountdown(token)`
     * runs after any target resolves; at zero the recorder starts. `pendingTarget`
     * holds the resolved capture token across the tick-down. `counting` gates the
     * countdown UI in both the surface action bar and the standalone top toast.
     */
    property int countdown: 0
    readonly property bool counting: countdown > 0
    property string pendingTarget: ""

    /**
     * Standalone quick-capture state, read by both pills. `quickMon` is the focused
     * monitor's connector name the keybind targeted, so only that pill renders the
     * chooser and the countdown toast. `quickChoosing` shows the source chooser;
     * `quickScreenChoosing` the monitor sub-choice. The recorder surface stays out
     * of this entirely.
     */
    property bool quickChoosing: false
    property bool quickScreenChoosing: false
    property string quickMon: ""

    signal targetReady(string token)
    signal targetAborted()

    /**
     * Run the pre-roll for a freshly resolved capture token. Zero countdown starts
     * gsr at once; otherwise the token is parked and the timer ticks it down to the
     * start. Fired from this singleton's own `targetReady`, so every caller — the
     * recorder surface or the quick-record keybind — counts down the same way.
     */
    function beginCountdown(token) {
        pendingTarget = token;
        root.captureTarget = /^\d+x\d+[+-]/.test(token) ? "Window / region" : token;
        var n = Flags.recordCountdown;
        if (n > 0) {
            countdown = n;
            cdTimer.restart();
        } else {
            countdown = 0;
            cdTimer.stop();
            start(token);
            pendingTarget = "";
        }
    }

    /**
     * Abort an in-flight pre-roll: stop the timer, clear the countdown and the
     * parked token. Used by a cancelled pick and the surface's tap-to-cancel.
     */
    function cancel() {
        cdTimer.stop();
        countdown = 0;
        pendingTarget = "";
    }

    Timer {
        id: cdTimer
        interval: 1000
        repeat: true
        running: false
        onTriggered: {
            root.countdown -= 1;
            if (root.countdown <= 0) {
                cdTimer.stop();
                root.start(root.pendingTarget);
                root.pendingTarget = "";
            }
        }
    }

    Connections {
        target: root
        function onTargetReady(token) {
            root.beginCountdown(token);
        }
        function onTargetAborted() {
            root.cancel();
        }
    }

    onRecordingChanged: if (recording) {
        cancel();
        quickChoosing = false;
        quickScreenChoosing = false;
    }

    /**
     * Connected Niri outputs as `{ name, w, h, label }` for the Screen
     * sub-chooser. GSR records an output by connector name, so the chooser passes
     * the selected `name` directly to `prepareScreen()`.
     */
    readonly property var monitors: {
        var outputs = Niri.outputs || [];
        return outputs.filter(function(output) { return output.enabled; }).map(function(output) {
            var mode = output.currentMode || {};
            var width = mode.w || Math.round(output.logicalWidth * output.scale);
            var height = mode.h || Math.round(output.logicalHeight * output.scale);
            return { name: output.name, w: width, h: height,
                     label: output.name + " · " + width + "×" + height };
        });
    }

    /**
     * gsr quality preset for the surface's quality value. The UI labels Ultra and
     * Lossless above gsr's named presets, so Ultra maps to gsr `very_high` and
     * Lossless to gsr `ultra` (its highest QP quality); gsr has no literal
     * lossless preset.
     */
    readonly property var qualityPreset: ({
        medium: "medium",
        high: "high",
        ultra: "very_high",
        lossless: "ultra"
    })

    function timestamp() {
        return Qt.formatDateTime(new Date(), "yyyy-MM-dd_HH-mm-ss");
    }

    function audioArg() {
        var sources = [];
        if (desktopOn)
            sources.push("default_output");
        if (micOn)
            sources.push("default_input");
        return sources.join("|");
    }

    /**
     * True while a recording is live or a region/window picker is still up, so
     * the surface and the resolvers never stack a second pick on a busy backend.
     */
    readonly property bool picking: windowProc.running
    readonly property bool busy: recording || recProc.running || picking

    /**
     * Resolve a whole-screen target synchronously to a monitor connector name
     * (or `screen` when none was passed) and announce it. No picker runs; the
     * surface chose the screen at leisure already, so the countdown follows.
     */
    function prepareScreen(name) {
        if (busy)
            return;
        targetReady(name && name.length > 0 ? name : "screen");
    }

    /**
     * Feed active floating-window rectangles from Niri IPC to `slurp` so the
     * user picks at leisure with nothing recording yet. Clicking one snaps to
     * its geometry; dragging anywhere draws a freeform region. Niri does not
     * expose current tiled-window viewport geometry, so tiled-window snapping
     * is unavailable; those windows remain selectable by drawing a region.
     * Announces the chosen `WxH+X+Y` geometry, or aborts on cancel / error.
     */
    function prepareWindow() {
        if (busy)
            return;
        windowProc.running = true;
    }

    function buildArgs(captureToken, file) {
        var args = ["gpu-screen-recorder"];
        var region = /^(\d+)x(\d+)([+-]\d+)([+-]\d+)$/.exec(String(captureToken));
        if (region)
            args = args.concat(["-w", "region", "-region", captureToken]);
        else
            args = args.concat(["-w", captureToken]);
        args = args.concat(["-f", String(fps), "-q", qualityPreset[quality] || "high",
                            "-cursor", captureCursor ? "yes" : "no"]);
        var a = audioArg();
        if (a.length > 0)
            args = args.concat(["-a", a]);
        args = args.concat(["-o", file]);
        return args;
    }

    /**
     * Begin recording the already-resolved capture token (a monitor name,
     * `screen` or a WxH+X+Y geometry). Builds the output path, ensures the
     * directory exists, then launches gsr.
     */
    function start(captureToken) {
        if (recording || recProc.running)
            return;
        root.captureTarget = /^\d+x\d+[+-]/.test(captureToken) ? "Window / region" : captureToken;
        var file = outDir + "/recording_" + timestamp() + ".mp4";
        mkdirProc.command = ["mkdir", "-p", outDir];
        mkdirProc.pendingToken = captureToken;
        mkdirProc.pendingFile = file;
        mkdirProc.running = true;
    }

    function stop() {
        if (ownsRecorder) {
            recProc.signal(2); // SIGINT finalizes the owned capture.
        } else if (canStop) {
            captureGeneration++;
            externalStopProc.running = true;
        }
    }

    /**
     * Re-read the recent list, regenerating any missing cover thumbnails first.
     * The thumb script extracts a frame per clip with ffmpeg into the cache dir
     * (skipping clips whose thumb already exists and is newer) and only then does
     * the list land, so filmstrip delegates never bind to a not-yet-written jpg;
     * a thumb run already in flight is left to finish rather than stacked.
     */
    function refreshRecent() {
        if (thumbProc.running)
            return;
        thumbProc.running = true;
    }

    /**
     * Hide every current clip from the recent list without touching the files:
     * the newest clip's mtime is parked as a persisted watermark and the list is
     * emptied, so refreshes filter out anything at or before it while later
     * recordings still surface. The clips stay on disk in the save folder.
     */
    function clearRecent() {
        var newest = 0;
        for (var i = 0; i < recent.length; i++)
            newest = Math.max(newest, recent[i].mtime);
        Flags.recordClearedBefore = newest;
        recent = [];
    }

    function openFile(path) {
        openProc.command = ["xdg-open", path];
        openProc.running = true;
    }

    function openDir() {
        openProc.command = ["xdg-open", outDir];
        openProc.running = true;
    }

    /** Store a folder accepted by Recorder's XDG desktop portal chooser. */
    function setOutputDirectory(path) {
        if (path && path.length > 0)
            Flags.recordDir = path;
    }

    Process {
        id: openProc
    }

    /**
     * Combined Window / Region picker. The Niri helper supplies visible
     * floating-window geometry where available; manual region selection works
     * independently. Selected geometry is static and is not followed if moved.
     */
    Process {
        id: windowProc
        command: ["python3", root.windowPickerScript]
        stderr: StdioCollector {}
        stdout: StdioCollector {
            onStreamFinished: {
                var geom = this.text.trim();
                if (geom.length > 0)
                    root.targetReady(geom);
                else
                    root.targetAborted();
            }
        }
        onExited: function(exitCode) {
            if (exitCode !== 0) {
                if (exitCode === 127) {
                    failProc.command = ["notify-send", "-a", "Sparrow",
                        "Window picker unavailable", "Window / Region selection requires slurp."];
                    failProc.running = true;
                }
                root.targetAborted();
            }
        }
    }

    Process {
        id: mkdirProc
        property string pendingToken: ""
        property string pendingFile: ""
        onExited: function(exitCode) {
            if (exitCode !== 0) {
                failProc.command = ["notify-send", "-a", "Sparrow", "-u", "critical",
                    "Recording failed", "Could not create the recording directory: " + root.outDir];
                failProc.running = true;
                return;
            }

            root.currentFile = pendingFile;
            recProc.command = root.buildArgs(pendingToken, pendingFile);
            root.captureGeneration++;
            recProc.running = true;
        }
    }

    /**
     * The live recorder. Its own lifecycle drives `recording` so start/stop UI is
     * immediate instead of waiting up to a poll cycle: onStarted marks running,
     * onExited marks stopped. The poll stays an external reconciler. A clean stop
     * (SIGINT) finalises and exits zero and the saved file is announced; a
     * non-zero exit before it ever reached the recording state means gsr failed to
     * start, so its stderr is surfaced and no save is announced.
     */
    Process {
        id: recProc
        stderr: StdioCollector { id: recErr }
        onStarted: {
            root.recording = true;
        }
        onExited: function(exitCode) {
            root.recording = false;
            if (exitCode !== 0) {
                var msg = recErr.text.trim();
                failProc.command = ["notify-send", "-a", "Sparrow", "-u", "critical",
                    "Recording failed", msg.length > 0 ? msg : "gpu-screen-recorder exited " + exitCode];
                failProc.running = true;
            } else {
                root.lastCapture = {path: root.currentFile, directory: root.outDir, savedAt: Date.now()};
                savedProc.running = true;
                Qt.callLater(root.refreshRecent);
            }
        }
    }

    Process {
        id: failProc
    }

    Process {
        id: externalStopProc
        command: ["sh", "-c", "command -v gsr-ui-cli >/dev/null 2>&1 || exit 127; exec gsr-ui-cli stop-record"]
        onExited: function(exitCode) {
            if (exitCode === 0) {
                root.detectedOwner = "none";
                root.detectedCanStop = false;
                root.recording = root.ownsRecorder;
                Qt.callLater(root.refreshRecent);
            }
        }
    }

    Process {
        id: savedProc
        command: ["notify-send", "-a", "Sparrow", "Recording saved",
            root.currentFile.substring(root.currentFile.lastIndexOf("/") + 1)]
    }

    Process {
        id: thumbProc
        command: ["sh", root.thumbScript, root.outDir]
        onExited: listProc.running = true
    }

    Process {
        id: listProc
        command: ["sh", "-c",
            "d=\"$1\"; [ -d \"$d\" ] || exit 0; find \"$d\" -maxdepth 1 -type f -name 'recording_*.mp4' -printf '%T@\\t%s\\t%p\\n' | sort -rn | head -n 40",
            "_", root.outDir]
        stdout: StdioCollector {
            onStreamFinished: {
                var lines = this.text.split("\n");
                var out = [];
                for (var i = 0; i < lines.length; i++) {
                    var cols = lines[i].split("\t");
                    if (cols.length < 3)
                        continue;
                    var mtime = parseFloat(cols[0]);
                    if (mtime <= Flags.recordClearedBefore)
                        continue;
                    var path = cols[2];
                    var name = path.substring(path.lastIndexOf("/") + 1);
                    out.push({
                        path: path,
                        name: name,
                        mtime: mtime,
                        sizeLabel: root.humanSize(parseFloat(cols[1])),
                        thumb: root.thumbDir + name.replace(/\.mp4$/, "") + ".jpg"
                    });
                }
                root.recent = out;
            }
        }
    }

    function humanSize(bytes) {
        if (bytes >= 1073741824)
            return (bytes / 1073741824).toFixed(1) + " GB";
        if (bytes >= 1048576)
            return Math.round(bytes / 1048576) + " MB";
        if (bytes >= 1024)
            return Math.round(bytes / 1024) + " KB";
        return bytes + " B";
    }

    /**
     * Poll the real recorder process so the flag tracks gsr started or stopped
     * from anywhere, not just this surface. On a save the recent list re-reads so
     * the new file appears.
     */
    Process {
        id: pollProc
        property int generation: 0
        command: ["python3", Quickshell.shellPath("scripts/gsr_recording_state.py"),
            "--owned-pid", String(Number(recProc.processId) || 0)]
        stdout: StdioCollector {
            onStreamFinished: {
                if (recProc.running || pollProc.generation !== root.captureGeneration
                        || externalStopProc.running || !this.text.trim())
                    return;
                const state = JSON.parse(this.text);
                root.detectedOwner = state.owner;
                root.detectedCanStop = state.can_stop;
                const wasRecording = root.recording;
                root.recording = root.externalRecording;
                if (wasRecording && !root.recording)
                    Qt.callLater(root.refreshRecent);
            }
        }
    }

    Timer {
        interval: 1000
        running: !recProc.running && !externalStopProc.running
        repeat: true
        onTriggered: if (!pollProc.running) {
            pollProc.generation = root.captureGeneration;
            pollProc.running = true;
        }
    }

    Component.onCompleted: refreshRecent()
}
