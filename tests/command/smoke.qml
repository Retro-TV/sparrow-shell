import QtQuick
import QtTest
import Quickshell
import "Singletons"

// Real Launcher, Workspaces, Timers, Parking and ClipboardHistory against
// stubbed compositor and clipboard. run_smoke.py copies this beside the runtime.
ShellRoot {
    id: test
    property int failures: 0
    property int step: 0
    property string requested: ""
    property int closes: 0
    readonly property string shots: Quickshell.env("SPARROW_SHOTS")

    function check(ok, message) {
        if (ok) console.log("ok " + message);
        else { failures++; console.error("NOT OK " + message); }
    }
    function shot(name) {
        if (shots)
            stage.grabToImage(r => r.saveToFile(shots + "/" + name + ".png"));
    }
    function key(k, mod) { input.keyClick(k, mod || Qt.NoModifier); }
    function type(text) {
        for (const c of text)
            input.keyClick(c);
    }
    function fresh() {
        launcher.open = false;
        launcher.open = true;
    }
    function world(windows, extraNames) {
        const names = extraNames || {};
        Niri.workspaces = [
            { id: 11, idx: 1, output: "A", name: names[11] || null, is_active: true, is_focused: true },
            { id: 12, idx: 2, output: "A", name: names[12] || null, is_active: false, is_focused: false }
        ];
        Niri.windows = windows;
    }
    function win(id, ws, title, focused) {
        return { id: id, workspace_id: ws, app_id: "fixture", title: title, is_focused: focused,
            focus_timestamp: { secs: id, nanos: 0 } };
    }

    TestCase { id: input; when: false }

    FloatingWindow {
        id: window
        implicitWidth: 392
        implicitHeight: 420
        color: "#141110"
        Rectangle {
            id: stage
            anchors.fill: parent
            color: "#141110"
        Launcher {
            id: launcher
            x: 16; y: 16; width: 360; height: 332
            s: 1
            onRequestSurface: name => test.requested = name
            onRequestClose: test.closes++
        }
        Workspaces {
            id: dots
            screenName: "A"
            x: 16; y: 380
        }
        }
    }

    property var steps: [
        function () {
            Niri.windowStateAvailable = true;
            Niri.workspaceStateAvailable = true;
            Niri.focusedOutput = "A";
            Niri.focusedWindowId = -1;
            world([win(5, 11, "Editor notes", false), win(6, 11, "Chat room", true)]);
            fresh();
        },
        function () { check(launcher.mode === "all" && launcher.results.every(r => r.kind === "app"), "empty query is apps only"); shot("apps"); type("chat"); },
        function () {
            check(launcher.results[0] && launcher.results[0].kind === "window" && launcher.results[0].ref.id === 6, "window found by title");
            shot("window");
            key(Qt.Key_P, Qt.ControlModifier);
        },
        function () {},
        function () {
            check(closes === 1, "park closes the launcher");
            world([win(5, 11, "Editor notes", false), win(6, 12, "Chat room", false)], { 12: "parking-A" });
        },
        function () {
            check(Parking.count === 1 && Parking.isParked(6), "parked window counted");
            check(dots.range.length === 1 && dots.parkedCount === 1, "parking is a capsule, not a dot");
            fresh();
        },
        function () { type("w chat"); },
        function () {
            check(launcher.mode === "windows" && launcher.describe(launcher.results[0]).verb === "Return", "parked window offers return");
            shot("parked");
            key(Qt.Key_Return);
        },
        function () {},
        function () {
            world([win(5, 11, "Editor notes", false), win(6, 11, "Chat room", true)], { 12: "parking-A" });
        },
        function () {},
        function () {},
        function () { fresh(); },
        function () { type("keybinds"); },
        function () { key(Qt.Key_Return); },
        function () { check(requested === "keybinds", "settings jump asks for the surface"); fresh(); },
        function () { type("do not"); },
        function () { key(Qt.Key_Return); },
        function () { check(Flags.dnd === true, "setting switch toggles the real flag"); Flags.dnd = false; fresh(); },
        function () { type("2+3"); },
        function () { check(launcher.calcActive && launcher.calc.display === "5", "calculator intact"); fresh(); },
        function () { type("10m tea"); },
        function () { check(launcher.timerSpec && launcher.timerSpec.ms === 600000, "timer card"); shot("timer-card"); key(Qt.Key_Return); },
        function () {
            check(Timers.timers.length === 1 && Timers.next.label === "tea", "timer started");
            const chip = Activity.items.find(i => i.id === "timer");
            check(chip && chip.label === "10m" && Activity.perform(chip) === "launcher", "timer chip");
            fresh();
        },
        function () { check(launcher.mode === "timers" && launcher.results.length === 1, "chip opens timers"); key(Qt.Key_Return); },
        function () { check(Timers.timers[0].paused > 0 && !Timers.next, "enter pauses"); key(Qt.Key_Equal, Qt.ControlModifier); },
        function () { check(Timers.timers[0].paused > 600000, "plus one minute"); shot("timers"); key(Qt.Key_Return); },
        function () { check(Timers.next !== null, "enter resumes"); Timers.start(1000, "quick"); },
        function () {}, function () {},
        function () { check(Timers.finished.length === 1 && Timers.finished[0].label === "quick", "deadline fires once"); },
        function () {
            check(!ClipboardHistory.enabled && ClipboardHistory.items.length === 0, "clipboard off by default");
            fresh();
        },
        function () { type("s clipboard"); },
        function () { key(Qt.Key_Return); },
        function () {
            check(launcher.clipWarning && !ClipboardHistory.enabled, "first Enter only warns");
            shot("clipboard-warning");
        },
        function () {
            type("x");
            check(!launcher.clipWarning, "typing cancels the warning");
            fresh();
        },
        function () { type("s clipboard"); },
        function () { key(Qt.Key_Return); key(Qt.Key_Return); },
        function () { check(ClipboardHistory.enabled && launcher.mode === "clipboard", "second Enter turns it on"); },
        function () {}, function () {},
        function () {
            check(JSON.stringify(ClipboardHistory.items.map(c => c.text)) === '["plain copy"]',
                "only non-sensitive data is kept: " + ClipboardHistory.items.length);
            fresh();
        },
        function () { type("cb plain"); },
        function () { check(launcher.results.length === 1, "clipboard search"); shot("clipboard"); key(Qt.Key_D, Qt.ControlModifier); },
        function () {
            ScreenLock.locked = true;
            Quickshell.execDetached(["touch", Quickshell.env("HOME") + "/late"]);
            ClipboardHistory.add("typed while locked");
        },
        function () {}, function () {},
        function () {
            check(ClipboardHistory.items.length === 0, "nothing is captured while locked");
            Quickshell.execDetached(["sh", "-c", "echo unlock >> $HOME/order"]);
        },
        function () { ScreenLock.locked = false; },
        function () {}, function () {},
        function () {
            check(ClipboardHistory.items.some(c => c.text === "late copy"), "capture resumes after unlock");
            ClipboardHistory.clear();
        },
        function () { check(ClipboardHistory.items.length === 0, "forget"); ClipboardHistory.add("x"); Flags.clipboardHistory = false; },
        function () { check(ClipboardHistory.items.length === 0, "turning it off forgets"); fresh(); },
        function () { key(Qt.Key_Tab); },
        function () { check(launcher.mode === "windows", "tab cycles modes"); }
    ]

    Timer {
        interval: 700; running: true; repeat: true
        onTriggered: {
            if (test.step < test.steps.length) {
                try { test.steps[test.step](); }
                catch (e) { test.check(false, "step " + test.step + ": " + e); }
                test.step++;
                return;
            }
            console.log(test.failures ? "COMMAND_SMOKE_FAIL " + test.failures : "COMMAND_SMOKE_PASS");
            Qt.quit();
        }
    }
}
