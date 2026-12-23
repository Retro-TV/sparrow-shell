pragma Singleton
import QtQuick
import Quickshell

/**
 * Read-only session health and allowlisted diagnostics owner.
 * Reads existing singleton state only; performs no background polling and
 * never includes paths, serials, SSIDs, emails, API keys, env vars, or
 * agent identifiers in the copied report.
 */
Singleton {
    id: root

    /** Optional build metadata bound by the integrator (no fabricated git SHA). */
    property string buildId: "unknown"
    property string driftLabel: "Unknown"
    property string lastCopiedText: ""

    signal diagnosticsCopied(string summary)

    readonly property var rows: {
        var out = [];

        var outputCount = Niri.outputs ? Niri.outputs.length : 0;
        out.push({
            id: "niri",
            label: "Niri IPC",
            status: outputCount > 0 ? "ok" : "degraded",
            detail: outputCount > 0 ? (outputCount + (outputCount === 1 ? " output" : " outputs")) : "No outputs",
            retryLabel: ""
        });

        var ddcAvail = !!Devices.ddcutilAvailable;
        var ddcCount = Devices.ddcMonitors ? Devices.ddcMonitors.length : 0;
        out.push({
            id: "ddc",
            label: "DDC Brightness",
            status: ddcAvail ? "ok" : "muted",
            detail: ddcAvail ? (ddcCount + (ddcCount === 1 ? " monitor" : " monitors")) : "Tool absent",
            retryLabel: ddcAvail ? "Retry" : ""
        });

        var wxStatus = "muted";
        var wxDetail = "Off";
        if (Weather.configured) {
            if (Weather.stale) {
                wxStatus = "degraded";
                wxDetail = "Stale";
            } else if (Weather.ready) {
                wxStatus = "ok";
                wxDetail = "Ready";
            } else if (Weather.phase === "offline" || Weather.phase === "error") {
                wxStatus = "degraded";
                wxDetail = "Offline";
            } else {
                wxStatus = "muted";
                wxDetail = Weather.phase || "Loading";
            }
        }
        out.push({
            id: "weather",
            label: "Weather",
            status: wxStatus,
            detail: wxDetail,
            retryLabel: Weather.configured && wxStatus === "degraded" ? "Retry" : ""
        });

        out.push({
            id: "recorder",
            label: "Recorder",
            status: ScreenRec.externalRecording ? "muted" : "ok",
            detail: ScreenRec.externalRecording ? "External active" : (ScreenRec.recording ? "Recording" : "Idle"),
            retryLabel: ""
        });

        out.push({
            id: "theme",
            label: "Theme Palette",
            status: "ok",
            detail: (Dyn.resolvedMode || "dark") + " · " + (Dyn.themeSource || "dynamic"),
            retryLabel: ""
        });

        var rmErr = RemovableMedia.lastError || "";
        out.push({
            id: "removable",
            label: "Removable Media",
            status: !RemovableMedia.available ? "muted" : (rmErr.length > 0 ? "degraded" : "ok"),
            detail: !RemovableMedia.available
                ? "Gio absent"
                : (rmErr.length > 0 ? (RemovableMedia.busy ? "Drive busy" : "Check error") : (RemovableMedia.mountedCount + " mounted")),
            retryLabel: RemovableMedia.available ? "Refresh" : ""
        });

        var pStatus = "muted";
        var pDetail = "Disabled";
        if (PaseoStatus.enabled) {
            if (!PaseoStatus.available) {
                pStatus = "muted";
                pDetail = "CLI absent";
            } else if (!PaseoStatus.ok) {
                pStatus = "degraded";
                pDetail = PaseoStatus.error || "Unavailable";
            } else {
                pStatus = "ok";
                pDetail = PaseoStatus.activeCount + " active";
            }
        }
        out.push({
            id: "paseo",
            label: "Paseo Badge",
            status: pStatus,
            detail: pDetail,
            retryLabel: PaseoStatus.enabled && pStatus === "degraded" ? "Retry" : ""
        });

        return out;
    }

    readonly property int issueCount: {
        var n = 0;
        for (var i = 0; i < rows.length; i++) {
            if (rows[i].status === "degraded")
                n++;
        }
        return n;
    }

    readonly property bool hasIssues: issueCount > 0
    readonly property string summaryText: hasIssues
        ? (issueCount + (issueCount === 1 ? " issue" : " issues"))
        : "Healthy"

    function retry(id) {
        if (id === "ddc") {
            Devices.refreshDdcMonitors();
            return true;
        }
        if (id === "weather" && Weather.configured) {
            Weather.fetchWeather();
            return true;
        }
        if (id === "removable") {
            RemovableMedia.refresh();
            return true;
        }
        if (id === "paseo" && PaseoStatus.enabled) {
            PaseoStatus.refresh();
            return true;
        }
        return false;
    }

    /**
     * Strict allowlist plain-text diagnostics summary.
     * Contains only build label, drift state, theme mode/source, and coarse
     * backend status/count fields. Zero paths, serials, SSIDs, or secrets.
     */
    function buildAllowlistedReport() {
        var lines = [
            "Sparrow Diagnostics",
            "build: " + (buildId || "unknown"),
            "drift: " + (driftLabel || "Unknown"),
            "status: " + summaryText
        ];
        for (var i = 0; i < rows.length; i++) {
            var r = rows[i];
            lines.push(r.id + ": " + r.status + " (" + r.detail + ")");
        }
        return lines.join("\n");
    }

    function copyDiagnostics() {
        var report = buildAllowlistedReport();
        lastCopiedText = report;
        Quickshell.clipboardText = report;
        diagnosticsCopied(report);
        return report;
    }
}
