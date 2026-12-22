pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io

/** Visual definition selection only; Dyn remains the sole runtime color adapter. */
Singleton {
    id: root
    property var definitions: []
    property string catalogError: ""
    property string applyError: ""
    property bool ready: false
    property bool recolorPending: false
    readonly property var definition: definitions.find(function(item) {
        return item.id === Flags.visualThemeId;
    }) || definitions.find(function(item) { return item.id === "sparrow-default"; }) || null
    readonly property string activeId: definition ? definition.id : "sparrow-default"
    readonly property bool fallback: activeId !== Flags.visualThemeId
    readonly property var tokens: definition ? definition.tokens : ({})
    readonly property var variants: definition ? definition.variants : ({})
    readonly property var options: definitions.length === 0
        ? [{ label: "Sparrow Default", value: "sparrow-default" }]
        : definitions.map(function(item) {
        return { label: item.name, value: item.id };
    })
    readonly property string status: Flags.preferencesError || applyError || catalogError
        || (fallback ? "Theme unavailable; using Sparrow Default" : "")

    function selectTheme(id) {
        if (!definitions.some(function(item) { return item.id === id; }))
            return false;
        if (Flags.visualThemeId === id)
            return true;
        Flags.visualThemeId = id;
        if (Flags.useThemeColors)
            recolor();
        return true;
    }

    function setUseThemeColors(value) {
        if (typeof value !== "boolean" || Flags.useThemeColors === value)
            return;
        Flags.useThemeColors = value;
        recolor();
    }

    // One debounced recolor entry point replaces Appearance's direct process.
    // wallpaper.sh's existing lock also serializes wallpaper/startup callers.
    function recolor() {
        root.applyError = "";
        root.recolorPending = true;
        recolorTimer.restart();
    }

    function startRecolor() {
        if (!root.recolorPending || recolorProcess.running)
            return;
        root.recolorPending = false;
        if (Flags.preferencesError.length > 0)
            return;
        recolorProcess.running = true;
    }

    Timer {
        id: recolorTimer
        interval: 260
        onTriggered: root.startRecolor()
    }
    Process {
        id: recolorProcess
        command: ["bash", Quickshell.shellPath("scripts/wallpaper.sh"), "recolor"]
        stderr: StdioCollector {
            onStreamFinished: if (this.text.trim().length > 0) console.warn(this.text.trim())
        }
        onExited: (exitCode, exitStatus) => {
            if (exitCode !== 0)
                root.applyError = "Colors could not be fully applied. Try again.";
            if (root.recolorPending)
                recolorTimer.restart();
        }
    }
    Process {
        id: catalogProcess
        command: ["python3", Quickshell.shellPath("scripts/theme_model.py"), "catalog"]
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    const result = JSON.parse(this.text);
                    root.definitions = result.themes;
                    root.catalogError = result.errors.join("; ");
                } catch (error) {
                    root.catalogError = "Theme definitions unavailable; using built-in Default styling";
                }
            }
        }
        onExited: (exitCode, exitStatus) => {
            if (exitCode !== 0)
                root.catalogError = "Theme definitions unavailable; using built-in Default styling";
            root.ready = true;
        }
    }
    Component.onCompleted: catalogProcess.running = true
}
