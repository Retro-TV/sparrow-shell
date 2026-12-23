pragma Singleton

import QtQuick
import Quickshell
import "../lib/monitors.js" as Mon

Singleton {
    id: root

    readonly property bool available: Niri.castsAvailable
    readonly property var streams: Niri.casts
    readonly property int activeCount: streams.filter(cast => cast.is_active === true).length
    readonly property bool sharing: available && activeCount > 0

    // This opt-in expires when the last reported stream ends or IPC disconnects.
    property bool quietWhileSharing: false
    readonly property var quietReasons: quietWhileSharing && sharing ? ["cast"] : []

    onAvailableChanged: if (!available) quietWhileSharing = false
    onStreamsChanged: if (streams.length === 0) quietWhileSharing = false

    function targetLabel(cast) {
        var target = cast.target || {};
        if (target.Output) {
            const name = target.Output.name;
            return Mon.displayName(Niri.outputByName(name), Niri.monitorNumberForOutput(name), name);
        }
        if (target.Window) {
            const window = Niri.windowById(target.Window.id);
            return window ? (window.title || window.app_id || "Shared window") : "Shared window";
        }
        return target.Nothing ? "No target selected" : "Unknown target";
    }

    function streamCaption(cast) {
        var kind = cast.kind === "WlrScreencopy" ? "wlr-screencopy · View only"
            : cast.kind !== "PipeWire" ? "Unknown capture type · View only"
            : cast.is_dynamic_target === true ? "Dynamic PipeWire" : "Fixed PipeWire · View only";
        return kind + (cast.is_active === true ? " · Streaming" : " · Idle");
    }
}
