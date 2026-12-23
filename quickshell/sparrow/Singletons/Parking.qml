pragma Singleton
import QtQuick
import Quickshell
import "."

/**
 * Sets windows aside on a "parking-<output>" workspace and brings them back.
 * The workspace is named only while it holds something, so it never shifts
 * Super+1..9. Niri stays the only owner of windows; where each one came from is
 * remembered for this session only.
 *
 * Uses the Niri owner's acknowledged ID-based action queue (moveWindow and
 * enqueueNativeAction). Without it `available` is false and every park control
 * stays hidden.
 */
Singleton {
    id: root

    readonly property string prefix: "parking-"
    readonly property bool available: typeof Niri.moveWindow === "function"
        && typeof Niri.enqueueNativeAction === "function"
    property var origins: ({})

    readonly property var spaces: Niri.workspaces.filter(function(w) { return root.isParking(w); })
    readonly property var windows: Niri.windows.filter(function(w) { return root.isParked(w.id); })
    readonly property int count: windows.length

    function isParking(ws) {
        return !!ws && typeof ws.name === "string" && ws.name.indexOf(root.prefix) === 0;
    }

    function isParked(windowId) {
        var win = Niri.windowById(windowId);
        return !!win && root.isParking(Niri.workspaceById(win.workspace_id));
    }

    function spaceForOutput(output) {
        return spaces.find(function(w) { return w.output === output; }) || null;
    }

    function windowsForOutput(output) {
        var space = spaceForOutput(output);
        return space ? Niri.windowsForWorkspace(space.id) : [];
    }

    /** The window last in use: the launcher holds keyboard focus while open. */
    function lastFocused() {
        var best = null;
        var stamp = function(w) {
            var t = w.focus_timestamp;
            return t ? t.secs * 1e9 + t.nanos : 0;
        };
        Niri.windows.forEach(function(w) {
            var ws = Niri.workspaceById(w.workspace_id);
            if (!ws || root.isParking(ws) || ws.output !== Niri.focusedOutput)
                return;
            if (w.is_focused || !best || (!best.is_focused && stamp(w) > stamp(best)))
                best = w;
        });
        return best;
    }

    function nameSpace(workspaceId, name) {
        Niri.enqueueNativeAction({ SetWorkspaceName: { name: name, workspace: { Id: workspaceId } } },
            "name parking workspace", function() { return !!Niri.workspaceById(workspaceId); });
    }

    function unnameSpace(workspaceId) {
        Niri.enqueueNativeAction({ UnsetWorkspaceName: { reference: { Id: workspaceId } } },
            "unname parking workspace", function() {
                return root.isParking(Niri.workspaceById(workspaceId))
                    && Niri.windowsForWorkspace(workspaceId).length === 0;
            });
    }

    function park(windowId) {
        if (!available) return false;
        var win = Niri.windowById(windowId);
        var from = win ? Niri.workspaceById(win.workspace_id) : null;
        if (!from || isParking(from)) return false;
        var space = spaceForOutput(from.output);
        var fresh = false;
        if (!space) {
            // Niri keeps an empty, unnamed workspace at the end of every output.
            var list = Niri.workspacesForOutput(from.output);
            var last = list.length ? list[list.length - 1] : null;
            if (!last || last.name || Niri.windowsForWorkspace(last.id).length) return false;
            space = last;
            fresh = true;
        }
        var next = Object.assign({}, origins);
        next[win.id] = { workspace: from.id, output: from.output };
        origins = next;
        var spaceId = space.id, name = prefix + from.output;
        // Named only once Niri has accepted the move.
        return Niri.moveWindow(win.id, spaceId, false, fresh ? function(ok) {
            if (ok) root.nameSpace(spaceId, name);
        } : null);
    }

    /** Back to where it came from, else the active workspace of that output. */
    function restore(windowId) {
        if (!available || !isParked(windowId)) return false;
        var here = Niri.workspaceById(Niri.windowById(windowId).workspace_id);
        var origin = origins[windowId] || { workspace: -1, output: here.output };
        var target = Niri.workspaceById(origin.workspace);
        if (!target || isParking(target)) {
            var output = Niri.workspacesForOutput(origin.output).length ? origin.output : here.output;
            target = Niri.activeWorkspaceForOutput(output);
            if (!target || isParking(target))
                target = Niri.workspacesForOutput(output).find(function(w) { return !root.isParking(w); });
        }
        if (!target) return false;
        return Niri.moveWindow(windowId, target.id, true, function(ok) {
            if (!ok) return;
            Niri.focusWindow(windowId);
            var next = Object.assign({}, root.origins);
            delete next[windowId];
            root.origins = next;
        });
    }

    function toggle(windowId) {
        return isParked(windowId) ? restore(windowId) : park(windowId);
    }

    /** Keybind entry point: park the focused window, or return it if it is parked. */
    function toggleFocused() {
        var id = Niri.focusedWindowId;
        if (id > 0) return toggle(id);
        var win = lastFocused();
        return win ? park(win.id) : false;
    }

    // Drop the name once a parking workspace empties, so Niri can reclaim it.
    function release() {
        if (!available) return;
        spaces.forEach(function(ws) {
            if (Niri.windowsForWorkspace(ws.id).length === 0)
                root.unnameSpace(ws.id);
        });
    }

    Connections {
        target: Niri
        // Deferred so a move and its naming have both been applied.
        function onWindowsChanged() { settle.restart(); }
    }

    Timer {
        id: settle
        interval: 600
        onTriggered: root.release()
    }
}
