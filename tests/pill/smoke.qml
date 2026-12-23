import QtQuick
import QtTest
import Quickshell
import Quickshell.Io
import Quickshell.Services.Notifications
import Quickshell.Services.UPower
import "Singletons"
import "lib/contrast.js" as Contrast

// Drives the real Pill, Notifs and Link against real D-Bus notifications on a
// private bus. run_smoke.py copies this beside a copy of the runtime.
ShellRoot {
    id: test

    property var steps: []
    property var drives
    property var drive
    property int failures: 0
    property int appClicks: 0
    property bool otherInteractionOpen: false
    readonly property string shots: Quickshell.env("SPARROW_SHOTS")

    function check(condition, message) {
        if (condition)
            console.log("ok " + message);
        else {
            failures++;
            console.error("NOT OK " + message);
        }
    }
    function outputs(a, b) {
        Notifs.setOutputs([
            Object.assign({ name: "A", number: 1, presentable: true, busy: false }, a || {}),
            Object.assign({ name: "B", number: 2, presentable: true, busy: false }, b || {})
        ], "A");
    }
    function send(args) { Quickshell.execDetached(["notify-send"].concat(args)); }
    function shot(item, name) {
        if (shots)
            item.grabToImage(function (result) { result.saveToFile(shots + "/" + name + ".png"); });
    }

    function find(item, name) {
        if (item.objectName === name)
            return item;
        for (let i = 0; i < item.children.length; i++) {
            const found = find(item.children[i], name);
            if (found)
                return found;
        }
        return null;
    }
    function findText(item, text) {
        if (item.text === text && item.clicked !== undefined)
            return item;
        for (let i = 0; i < item.children.length; i++) {
            const found = findText(item.children[i], text);
            if (found)
                return found;
        }
        return null;
    }
    function device(model, type, percentage, state) {
        return { model: model, type: type, percentage: percentage, state: state, ready: true,
            isPresent: true, isLaptopBattery: false, nativePath: "/fixture/" + model };
    }

    // Real pointer and key events through the window, not direct signal calls.
    TestCase { id: input; when: false }
    // Rest and peek faces each hold a copy; prefer the one that takes input.
    function chips(item, name, found) {
        if (item.objectName === name)
            found.push(item);
        for (let i = 0; i < item.children.length; i++)
            chips(item.children[i], name, found);
        return found;
    }
    function chip(name) {
        const all = chips(a, "activityChip:" + name, []);
        return all.find(c => c.actionable) || all[0] || null;
    }
    function click(name) {
        const target = chip(name);
        check(target !== null && target.actionable, "chip is actionable: " + name);
        if (target)
            input.mouseClick(target);
    }
    property string requested: ""
    Connections {
        target: a
        function onRequestSurface(name) { test.requested = name; }
    }

    // ScreenRec's process poll would reset a faked recording; keep asserting it
    // while the chip is laid out.
    Timer {
        id: holdRecording
        interval: 20
        repeat: true
        triggeredOnStart: true
        onTriggered: {
            ScreenRec.detectedOwner = "gsr-ui";
            ScreenRec.detectedCanStop = true;
            ScreenRec.recording = true;
        }
    }

    Timer {
        id: flingWatch
        property bool returned: false
        interval: 4
        repeat: true
        onTriggered: if (!a.toastActive && a.face === "toast" && a.faceOpacity > 0) returned = true
    }

    FloatingWindow {
        implicitWidth: 1400
        implicitHeight: 700
        color: "#000000"
        Item {
            id: stageA
            width: 700
            height: 520
            Rectangle { anchors.fill: parent; color: "#0d0b09" }
            MouseArea { anchors.fill: parent; onClicked: test.appClicks++ }
            StorageBackdrop {
                anchors.fill: parent
                enabled: CardHost.storageBackdropFor("A", a.mode, a.face, test.otherInteractionOpen)
                pillRect: Qt.rect(a.x, a.y, a.width, a.height)
            }
            Pill { id: a; screenName: "A"; surface: ""; anchors.horizontalCenter: parent.horizontalCenter; y: 20; s: 1 }
        }
        Item {
            id: stageB
            x: 700
            width: 700
            height: 520
            Pill { id: b; screenName: "B"; anchors.horizontalCenter: parent.horizontalCenter; s: 1 }
        }
    }

    Component.onCompleted: {
        const card = Theme.cardColors;
        for (const role of ["primaryText", "secondaryText", "mutedText", "accentText", "danger"])
            check(Contrast.worst(String(Theme[role]), card) >= 4.5, "contrast on the Pill body: " + role);
        check(Contrast.ratio(String(Theme.accentContainerInk), String(Theme.accentContainer)) >= 4.5,
            "contrast on accent chips: " + Theme.accentContainerInk + " on " + Theme.accentContainer);
        steps = [
            [600, () => { outputs(); a.forcePinned = true; }],
            [700, () => {
                check(a.mode === "hover", "pinned Pill shows peek: " + a.mode);
                send(["-a", "Chat", "-t", "900", "Ana", "Lunch at noon?"]);
            }],
            [700, () => {
                check(a.mode === "toast", "toast covers the pinned Pill: " + a.mode);
                check(b.mode === "rest", "no duplicate on the other output: " + b.mode);
                check(Notifs.missedCount === 0 && Notifs.unread === 1, "presented toast is unread, not missed");
                shot(stageA, "toast");
            }],
            [800, () => {
                check(a.mode === "hover", "pin restored after expiry: " + a.mode);
                check(Notifs.unread === 1 && Notifs.missedCount === 0, "expired unseen item stays unread");
                send(["-a", "Copy", "-t", "0", "Copying", "10%"]);
            }],
            [700, () => {
                send(["-a", "Copy", "-t", "900", "-r", String(Notifs.popupFor("A").id), "Copying", "90%"]);
            }],
            [500, () => check(Notifs.popupCount("A") === 1, "replacement does not duplicate the toast")],
            [900, () => {
                check(Notifs.missedCount === 0, "updated on-screen toast is not missed: " + Notifs.missedCount);
                a.forcePinned = false;
                outputs({ presentable: false });
                send(["-a", "Chat", "-t", "0", "Bor", "Toast on the fallback output"]);
            }],
            [700, () => {
                check(b.mode === "toast" && a.mode !== "toast", "fallback output when focused is fullscreen");
                outputs({}, { presentable: false });
            }],
            [700, () => {
                check(a.mode === "toast" && b.mode !== "toast", "retarget when an output goes away");
                Notifs.dismissPopup(Notifs.popupFor("A"));
                outputs({ presentable: false }, { presentable: false });
                send(["-a", "Mail", "-t", "500", "Invoice", "Arrived while nothing could show it"]);
                send(["-a", "Mail", "-t", "500", "Build finished", "All checks passed"]);
            }],
            [1100, () => {
                check(Notifs.missedCount === 2, "unshown expired notifications are missed: " + Notifs.missedCount);
                outputs();
                Flags.dnd = true;
                send(["-a", "Chat", "-t", "0", "Muted", "DND hides this"]);
            }],
            [700, () => {
                check(a.mode !== "toast" && b.mode !== "toast", "DND suppresses a normal notification");
                send(["-a", "System", "-u", "critical", "Battery critical", "Plug in now"]);
            }],
            [700, () => {
                check(a.mode === "toast" && Notifs.popupCount("A") === 1, "DND lets critical through once");
                Notifs.dismissPopup(Notifs.popupFor("A"));
                Flags.dnd = false;
            }],
            [900, () => {
                check(a.mode === "card" && Cards.current.kind === "recap", "uncovering a Pill offers the missed recap: " + a.mode);
                Cards.dismiss(Cards.current.id);
            }],
            [600, () => {
                check(a.mode === "rest", "back to rest: " + a.mode);
                check(Activity.ambient.some(i => i.id === "missed"), "rest Pill lists missed activity");
                shot(stageA, "rest-missed");
                a.forcePinned = true;
            }],
            [900, () => {
                shot(stageA, "peek");
                a.forcePinned = false;
                Notifs.inboxOpen = true;
                a.surface = "link";
            }],
            [1500, () => {
                check(Notifs.unread === 0, "opening the inbox marks everything seen: " + Notifs.unread);
                check(Notifs.missedCount > 0, "missed markers stay while the inbox is open");
                check(Notifs.popups.length === 0, "inbox retires toasts");
                shot(stageA, "inbox");
                send(["-a", "Chat", "While open", "Goes straight to the list"]);
            }],
            [700, () => {
                check(Notifs.popups.length === 0 && Notifs.unread === 0, "arrival while inbox open: no toast");
                Notifs.clearMissed();
                check(Notifs.missedCount === 0, "clear missed");
                Notifs.clearAll();
                check(Notifs.count === 0 && Notifs.unread === 0, "clear all");
            }],
            [700, () => shot(stageA, "inbox-empty")],
            [300, () => {
                Notifs.inboxOpen = false;
                a.surface = "";
                a.forcePinned = true;
                Peripherals.devices = [device("Silent HID", UPowerDeviceType.Mouse, 0, UPowerDeviceState.Unknown)];
            }],
            [900, () => {
                check(!find(a, "batteryEntry").shown, "no phantom indicator for a device without a reading");
                Peripherals.devices = [
                    device("Silent HID", UPowerDeviceType.Mouse, 0, UPowerDeviceState.Unknown),
                    device("Mouse", UPowerDeviceType.Mouse, 0.55, UPowerDeviceState.Discharging),
                    device("Pad", UPowerDeviceType.GamingInput, 0.15, UPowerDeviceState.Discharging)];
            }],
            [900, () => {
                Notifs.dismissPopup(Notifs.popupFor("A"));
            }],
            [900, () => {
                const entry = find(a, "batteryEntry");
                check(entry.visible && entry.peripheral.model === "Pad" && entry.low,
                    "peripheral-only battery entry shows the weakest device");
                Flags.pillModules = { expanded: { battery: false } };
                check(entry.visible, "low battery stays visible when its Expanded control is hidden");
                shot(stageA, "peek-peripheral");
                a.forcePinned = false;
                a.surface = "battery";
            }],
            [1200, () => {
                check(a.mode === "battery" && a.height > a.restH, "battery surface opens: " + a.mode);
                check(!Battery.low, "no low-battery styling without a system battery");
                shot(stageA, "battery");
                a.surface = "";
            }],
            [300, () => {
                Peripherals.devices = [];
                Flags.pillModules = {};
                requested = "";
                a.forcePinned = false;
                a.pinned = true;
                Flags.keepAwake = true;
                Flags.dnd = true;
            }],
            [900, () => {
                const awake = chip("awake");
                check(awake.Accessible.name === "Keep Awake is on. Click to turn off", awake.Accessible.name);
                const left = chip("dnd").mapToItem(a, 0, 0).x + chip("dnd").width;
                check(awake.mapToItem(a, 0, 0).x - left >= 8 * a.s - 0.5, "chip hit areas do not overlap");
                input.mouseMove(awake);
            }],
            [900, () => {
                check(chip("awake").hovered, "hover state");
                shot(stageA, "chip-tooltip");
            }],
            [400, () => {
                input.mousePress(chip("awake"));
                check(chip("awake").pressed, "pressed state");
                input.mouseRelease(chip("awake"));
            }],
            [700, () => {
                check(!Flags.keepAwake && chip("awake") === null, "Keep Awake chip turns the setting off");
                check(Flags.dnd, "neighbouring setting untouched");
                check(a.pinned && a.mode === "hover" && requested === "", "pin kept, nothing opened");
                click("dnd");
            }],
            [700, () => {
                check(!Flags.dnd && a.pinned && requested === "", "DND chip turns it off and keeps the pin");
                Flags.keepAwake = true;
            }],
            [700, () => {
                const awake = chip("awake");
                awake.forceActiveFocus();
                check(awake.activeFocus && awake.activeFocusOnTab, "keyboard focus");
                input.keyClick(Qt.Key_Space);
            }],
            [500, () => {
                check(!Flags.keepAwake, "Space activates the focused chip");
                outputs({ presentable: false }, { presentable: false });
                send(["-a", "Mail", "-t", "300", "Chip", "missed"]);
            }],
            [900, () => click("missed")],
            [500, () => {
                check(requested === "link" && Notifs.missedCount === 1, "missed chip asks for the inbox only");
                requested = "";
                ScreenRec.detectedOwner = "external";
                ScreenRec.recording = true;
            }],
            [100, () => holdRecording.start()],
            [700, () => {
                holdRecording.stop();
                holdRecording.triggered();
                check(ScreenRec.canStop, "a stop would be possible");
                // stop() on this kind of recorder bumps the capture generation.
                const generation = ScreenRec.captureGeneration;
                click("recording");
                check(requested === "recorder" && ScreenRec.recording
                    && ScreenRec.captureGeneration === generation,
                    "recording chip opens the recorder and never stops it");
            }],
            [500, () => {
                requested = "";
                a.pinned = false;
                Flags.keepAwake = true;
            }],
            [900, () => {
                const awake = chip("awake");
                if (awake) input.mouseClick(awake);
                check(!a.pinned, "chip click never pins the Pill");
                ScreenRec.recording = false;
            }],
            [900, () => {
                Notifs.inboxOpen = false;
                Notifs.clearAll();
                outputs({}, { presentable: false });
                if (Cards.current) Cards.dismiss(Cards.current.id);
                send(["-a", "Chat", "-t", "0", "Fading", "Closed by its app"]);
            }],
            [900, () => {
                check(a.face === "toast" && a.faceOpacity === 1, "toast face is up: " + a.face);
                Notifs.dismissPopup(Notifs.popupFor("A"));
                a.advanceMotion(0.02);
                check(a.face === "toast" && a.faceOpacity > 0 && a.lastToast.summary === "Fading",
                    "a closed toast fades with its text");
            }],
            [900, () => {
                check(a.face === "rest" && a.lastToast === null, "closed toast text is not kept");
                send(["-a", "Chat", "-t", "0", "Flung", "Swiped away"]);
            }],
            [900, () => {
                input.mousePress(a, a.width / 2, a.height / 2);
                input.mouseMove(a, a.width / 2 + 30, a.height / 2);
                input.mouseMove(a, a.width / 2 + 120, a.height / 2);
                check(a.swipeX > 0, "swipe moves the capsule: " + a.swipeX);
                input.mouseMove(a, a.width / 2 + 200, a.height / 2);
                input.mouseRelease(a, a.width / 2 + 200, a.height / 2);
                flingWatch.start();
            }],
            [1200, () => {
                flingWatch.stop();
                check(Notifs.popupFor("A") === null && a.face === "rest", "flung toast is gone");
                check(!flingWatch.returned, "flung toast never reappears in the centre");
                check(a.swipeX === 0 && a.swipeFade === 1, "capsule is home and opaque");
            }],
            [300, () => {
                test.drive = (id, label) => ({ id: id, label: label, mounted: true, removable: true,
                    canEject: true, canUnmount: true, totalBytes: 32e9, freeBytes: 12e9 });
                test.drives = list => RemovableMedia.applyListPayload(JSON.stringify({ ok: true, drives: list }));
                outputs();
                RemovableMedia.monitoring = false;
                check(RemovableMedia.initialized && !RemovableMedia.toastVisible && Activity.items.every(i => i.id !== "removable-media"),
                    "no drive, no chrome");
                test.drives([test.drive("u1", "Holiday Photos")]);
            }],
            [900, () => {
                check(a.mode === "card" && a.face === "card" && b.mode === "rest", "drive card on the focused Pill only: " + a.mode + "/" + b.mode);
                check(!CardHost.storageBackdropFor("A", a.mode, a.face), "automatic USB notification is non-modal");
                var before = appClicks;
                input.mouseClick(stageA, 20, 400);
                check(appClicks === before + 1 && RemovableMedia.toastVisible, "automatic card leaves app click untouched");
                check(!RemovableMedia.actionRunning && RemovableMedia.lastAction === "", "automatic outside click performs no storage action");
                shot(stageA, "storage-card");
                send(["-a", "Chat", "-t", "700", "Over", "A toast wins over the card"]);
            }],
            [500, () => check(a.mode === "toast", "toast covers the card: " + a.mode)],
            [900, () => {
                check(a.mode === "card", "card returns after the toast: " + a.mode);
                outputs({ busy: true });
            }],
            [500, () => {
                check(b.mode === "card" && a.mode === "rest", "card moves when its Pill is taken");
                outputs();
                RemovableMedia.applyActionPayload(JSON.stringify({ ok: false, action: "eject", id: "u1", busy: true,
                    error: "Drive in use — finish file transfer" }));
            }],
            [700, () => {
                shot(stageB, "storage-busy");
                check(RemovableMedia.toastVisible && RemovableMedia.busy, "busy eject keeps the card and says so");
                CardHost.ttl = 300;
            }],
            [800, () => {
                check(CardHost.kind === "" && a.mode === "rest" && b.mode === "rest", "card leaves by itself");
                a.forcePinned = true;
            }],
            [800, () => click("removable-media")],
            [650, () => {
                check(a.mode === "card" && a.face === "card", "USB chip brings back explicit card: " + a.mode);
                check(CardHost.storageBackdropFor("A", a.mode, a.face), "explicit USB card enables backdrop");
                check(!CardHost.storageBackdropFor("B", b.mode, b.face), "explicit storage backdrop is owner-only");
                check(RemovableMedia.toastVisible, "explicit card stays open past timeout");
                var before = appClicks;
                otherInteractionOpen = true;
                input.mouseClick(stageA, 20, 400);
                check(appClicks === before + 1 && RemovableMedia.toastVisible,
                    "an ordinary surface, tray or quick chooser elsewhere owns interaction; storage cannot steal it");
                otherInteractionOpen = false;
                before = appClicks;
                RemovableMedia.actionRunning = true;
                input.mouseClick(stageA, 20, 400);
                check(appClicks === before + 1 && RemovableMedia.toastVisible, "pending operation remains visible and app click passes through");
                RemovableMedia.actionRunning = false;
                RemovableMedia.applyActionPayload(JSON.stringify({ok:false, action:"unmount", id:"u1", busy:true, error:"Drive in use — finish file transfer"}));
                input.mouseClick(stageA, 20, 400);
                check(appClicks === before + 2 && RemovableMedia.toastVisible && RemovableMedia.busy, "busy warning stays visible without blocking app");
                RemovableMedia.clearError();
                input.mouseClick(stageA, 20, 400);
                check(!RemovableMedia.toastVisible && appClicks === before + 2, "first explicit outside press dismisses card using ordinary popup semantics");
                input.mouseClick(stageA, 20, 400);
                check(appClicks === before + 3, "next click passes through immediately");
                check(!RemovableMedia.actionRunning && RemovableMedia.lastAction === "", "dismissal invokes no storage operation");
            }],
            [900, () => {
                check(a.mode === "hover" && a.forcePinned, "pinned Pill returns after outside dismissal: " + a.mode);
                CardHost.ttl = 8000;
                click("removable-media");
            }],
            [650, () => {
                check(CardHost.storageBackdropFor("A", a.mode, a.face), "explicit card reopened on original display");
                outputs({ busy: true });
            }],
            [650, () => {
                check(b.mode === "card" && !RemovableMedia.interactiveOpen, "retargeted USB card becomes non-modal on other display");
                check(!CardHost.storageBackdropFor("B", b.mode, b.face), "retarget cannot steal another display's app clicks");
                RemovableMedia.dismissToast();
                outputs();
            }],
            [650, () => click("removable-media")],
            [650, () => {
                check(CardHost.storageBackdropFor("A", a.mode, a.face), "explicit storage reopened before capture");
                Cards.offer({kind:"screenshot", name:"Fixture.png", url:"", path:"/fixture", directory:"/"});
                check(!RemovableMedia.interactiveOpen && CardHost.kind === "capture", "capture preemption loses storage modal ownership");
                outputs({busy:true});
            }],
            [650, () => {
                check(CardHost.output === "B", "preempting capture retargets");
                Cards.dismiss(Cards.current.id);
            }],
            [650, () => {
                check(b.mode === "card" && CardHost.kind === "storage", "storage returns after retargeted capture");
                check(!CardHost.storageBackdropFor("B", b.mode, b.face), "storage cannot resurrect modality on capture target");
                RemovableMedia.dismissToast();
                outputs();
                test.drives([]);
                PaseoStatus.applyPayload('{"available":true,"ok":true,"running":2,"waiting":1,"idle":3}');
            }],
            [500, () => {
                check(Activity.items.every(i => i.id !== "paseo-status" && i.id !== "removable-media"),
                    "Paseo stays invisible while disabled; USB chip gone with the drive");
                PaseoStatus.enabled = true;
            }],
            [900, () => {
                requested = "";
                const item = Activity.items.find(i => i.id === "paseo-status");
                check(item && item.label === "3" && item.tone === "accent" && item.tooltip === false
                    && item.title === "1 waiting · 2 running · 3 local idle · Local daemon only",
                    "Paseo badge shows counts and local scope");
                PaseoStatus.applyPayload('{"available":true,"ok":true,"running":2,"waiting":1,"idle":3,"partial":true}');
                const partialItem = Activity.items.find(i => i.id === "paseo-status");
                check(partialItem && partialItem.label === "3+?"
                    && partialItem.title === "1 waiting · 2 running · 3 local idle · Partial coverage",
                    "Paseo badge marks incomplete counts");
                a.performActivity(item);
                check(requested === "agents", "Paseo badge opens the counts: " + requested);
                a.forcePinned = false;
                a.surface = "agents";
            }],
            [1000, () => {
                check(a.mode === "agents" && a.face === "agents", "agents surface");
                shot(stageA, "agents");
                PaseoStatus.enabled = false;
                a.surface = "diagnostics";
            }],
            [1000, () => {
                check(a.face === "diagnostics" && a.height > 200, "diagnostics surface: " + a.height);
                check(!/\/|@/.test(Health.buildAllowlistedReport()), "diagnostics report has no path or address");
                shot(stageA, "diagnostics");
                a.surface = "";
            }],
            [500, () => {
                CardHost.ttl = 8000;
                Cards.offer({ kind: "screenshot", name: "Screenshot from today.png", url: "", path: "/fixture", directory: "/" });
            }],
            [900, () => {
                check(a.mode === "card" && b.mode === "rest", "capture card on one Pill: " + a.mode + "/" + b.mode);
                shot(stageA, "capture-card");
            }],
            [300, () => { test.drives([]); test.drives([test.drive("u2", "Second")]); }],
            [300, () => {
                check(CardHost.kind === "capture" && RemovableMedia.toastVisible, "drive card waits behind the capture");
                Cards.dismiss(Cards.current.id);
            }],
            [700, () => {
                check(a.mode === "card" && CardHost.shownKind === "storage", "then the drive card follows");
                RemovableMedia.dismissToast();
                Cards.offer({ kind: "recap", count: 3 });
            }],
            [900, () => {
                check(a.mode === "card" && CardHost.shownKind === "recap", "missed recap card");
                shot(stageA, "recap-card");
            }],
            [200, () => Cards.act("open")],
            [700, () => {
                check(a.mode === "rest" && Cards.current === null, "recap closes when opened: " + a.mode);
                test.drives([]);
                Niri.castsAvailable = true;
                Niri.casts = [{ stream_id: 1, session_id: 9, kind: "PipeWire", is_active: true,
                    is_dynamic_target: true, target: { Nothing: {} } }];
            }],
            [300, () => {
                const cast = Activity.ambient.find(i => i.id === "cast");
                check(cast && Activity.perform(cast) === "cast", "casting shows on the Pill and opens its surface");
                Casts.quietWhileSharing = true;
                send(["-a", "Chat", "-t", "0", "Private", "Not while sharing"]);
                a.surface = "cast";
            }],
            [1000, () => {
                check(a.face === "cast" && a.height > 60, "cast surface: " + a.height);
                check(Notifs.popups.length === 0 && Notifs.unread > 0 && !Flags.dnd, "quiet share holds the toast, keeps the inbox, leaves DND alone");
                shot(stageA, "cast");
                a.surface = "";
                send(["-a", "System", "-u", "critical", "-t", "0", "Critical", "Still shown"]);
            }],
            [900, () => {
                check(a.mode === "toast", "critical still gets through: " + a.mode);
                Notifs.clearAll();
                Niri.casts = [];
            }],
            [400, () => check(!Notifs.quiet && !Casts.quietWhileSharing && Activity.items.every(i => i.id !== "cast"), "quiet ends with the share")],
            [600, () => {
                send(["-a", "Chat", "-t", "0", "Later", "Snooze me"]);
            }],
            [800, () => { Notifs.inboxOpen = true; a.surface = "link"; Notifs.expandedApps = { Chat: true }; }],
            [1200, () => {
                const row = findText(a, "Snooze");
                check(row !== null, "inbox row offers snooze");
                if (!row) return;
                input.mouseMove(row.parent.parent, 60, 12);
            }],
            [400, () => {
                input.mouseClick(findText(a, "Snooze"));
                shot(stageA, "snooze");
            }],
            [300, () => input.mouseClick(findText(a, "15 min"))],
            [700, () => {
                check(Notifs.snoozed.length === 1 && Notifs.tracked.length === 1 && Notifs.inboxTracked.length === 0, "15 min snoozes the notification: " + Notifs.snoozed.length);
                input.mouseClick(findText(a, "Snoozed · 1"));
            }],
            [500, () => {
                shot(stageA, "snoozed");
                Notifs.wake(Notifs.snoozed[0].id);
                check(Notifs.inboxTracked.length === 1, "restore brings it back");
                Notifs.clearAll();
            }],
            [500, () => { console.log("PILL_SMOKE_" + (failures ? "FAIL" : "PASS")); Qt.quit(); }]
        ];
        runner.start();
    }

    property int index: 0
    Timer {
        id: runner
        interval: 300
        onTriggered: {
            if (test.index > 0) {
                try { test.steps[test.index - 1][1](); }
                catch (error) { test.failures++; console.error("NOT OK " + error); }
            }
            if (test.index < test.steps.length) {
                interval = test.steps[test.index][0];
                test.index++;
                restart();
            }
        }
    }
}
