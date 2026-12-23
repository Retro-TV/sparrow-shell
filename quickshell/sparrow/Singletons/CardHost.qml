pragma Singleton
import QtQuick
import Quickshell
import "../lib/notif-route.js" as Route

/**
 * Decides which card is up, which single Pill shows the transient card and for how long. Features
 * own their card's data; this owns routing, so a card never appears on two
 * monitors. It follows the toast rules: the focused usable Pill first, moving
 * only when that Pill can no longer show it.
 */
Singleton {
    id: root

    /** Face content to load; "" when nothing wants the card. */
    readonly property string kind: Cards.current ? (Cards.current.kind === "recap" ? "recap" : "capture")
        : (RemovableMedia.toastVisible ? "storage" : "")
    /** Last real kind, so the face keeps its content while it fades out. */
    property string shownKind: "storage"
    property string output: ""
    property bool hovered: false
    property int ttl: 8000

    readonly property bool storageInteractive: kind === "storage" && RemovableMedia.interactiveOpen
        && !RemovableMedia.actionRunning && !RemovableMedia.busy && !RemovableMedia.lastError

    function storageBackdropFor(screenName, mode, face, otherInteractionOpen) {
        return !otherInteractionOpen && storageInteractive && output !== "" && output === screenName
            && mode === "card" && face === "card";
    }

    function dismissStorage() {
        if (!storageInteractive)
            return false;
        RemovableMedia.dismissToast();
        return true;
    }

    function sync() {
        const nextOutput = kind === "" ? ""
            : Route.retarget([{ output: output }], Notifs.outputs, Notifs.focusedOutput)[0].output;
        // An explicitly opened panel never makes a different monitor modal
        // just because its original output disappears or enters fullscreen.
        if (kind === "storage" && output !== "" && output !== nextOutput)
            RemovableMedia.interactiveOpen = false;
        output = nextOutput;
        if (output === "")
            hovered = false;
    }

    function dismiss() {
        if (Cards.current)
            Cards.dismiss(Cards.current.id);
        else
            RemovableMedia.dismissToast();
    }

    onKindChanged: {
        // A capture/recap replacing the storage card may independently
        // retarget to another output. Don't resurrect a modal behind it.
        if (kind !== "storage")
            RemovableMedia.interactiveOpen = false;
        if (kind !== "")
            shownKind = kind;
        sync();
    }
    Component.onCompleted: sync()

    Connections {
        target: Notifs
        function onOutputsChanged() { root.sync(); }
        function onFocusedOutputChanged() { root.sync(); }
    }

    // Captures and recaps time themselves out in Cards.
    // Counts only while the card is really up: not under a toast, the pointer,
    // or an operation that is still running. Explicit idle cards stay up until
    // outside click/Escape; automatic connection cards and safety feedback
    // remain non-modal and retain the original timed dismissal.
    Timer {
        interval: root.ttl
        running: root.kind === "storage" && root.output !== "" && !root.hovered && !RemovableMedia.actionRunning
            && !root.storageInteractive
            && Notifs.popups.every(p => p.output !== root.output)
        onTriggered: root.dismiss()
    }
}
