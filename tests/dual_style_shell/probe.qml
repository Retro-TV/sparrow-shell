    TestCase {
        id: input
        when: false
    }

    property int failures: 0

    function check(ok, description) {
        if (ok) {
            console.log("ok " + description);
        } else {
            ++failures;
            console.error("NOT OK " + description);
        }
    }

    function find(item, name) {
        if (item.objectName === name)
            return item;
        for (const child of item.children) {
            const found = find(child, name);
            if (found)
                return found;
        }
        return null;
    }

    function shot(pill, name) {
        const path = Quickshell.env("SPARROW_SHOTS");
        if (path)
            pill.trayLayer.grabToImage(result => result.saveToFile(path + "/" + name + ".png"));
    }

    function openTestTray(pill, name) {
        pill.trayLayer.Window.window.requestActivate();
        input.wait(60);
        input.mouseClick(find(pill, "trayIcon:" + name));
        input.wait(80);
        const menu = find(pill.trayLayer, "trayMenu");
        const card = find(menu, "trayMenuCard");
        check(menu.activeFocus, "menu initially owns keyboard focus");
        check(card.visible && card.width > 0 && card.height > 0
            && card.x >= 0 && card.y >= 0 && card.x + card.width <= pill.trayLayer.width
            && card.y + card.height <= pill.trayLayer.height, "popup geometry fits its own output");
        if (!pill.tray.menuAnchor) {
            check(false, "menu has a live icon anchor");
            return;
        }
        const source = pill.tray.menuAnchor.mapToItem(menu,
            pill.tray.menuAnchor.width / 2, 0);
        const center = Math.max(card.edge + card.width / 2,
            Math.min(source.x, menu.width - card.edge - card.width / 2));
        check(Math.abs(card.x + card.width / 2 - center) < 1, "menu tracks icon center in output coordinates");
        check(root.activeTray === pill.tray, "one owner on " + pill.screenName + " for " + name);
    }

    function nonmodal(pill) {
        const win = pill.trayLayer.Window.window;
        return !win.modal && win.mask.width < win.width;
    }

    function away(pill, outside) {
        input.mouseMove(pill.trayLayer, outside.x, outside.y);
        pill.hovered = false;
        pill.hoverLatch = false;
        input.wait(500);
    }

    function polishChecks(a, b, outside) {
        const mixer = find(a, "pillMixerButton");

        a.hoverLatch = true;
        input.wait(500);
        input.mouseClick(mixer);
        input.wait(500);
        check(root.openSurface === "mixer" && !a.pinned, "a peek button never toggles the pin");
        const mixerSurface = find(a, "mixerSurface");
        const rail = find(mixerSurface, "faderFocusRail");
        check(mixerSurface && !mixerSurface.keyboardNavigation && rail && rail.border.width === 0,
            "mouse-opened mixer never shows initial keyboard outline");
        input.keyClick(Qt.Key_Right);
        check(mixerSurface.keyboardNavigation || rail.border.width > 0,
            "genuine keyboard navigation lights a mixer target");
        root.close();
        input.wait(450);

        // Background tap pins, as a user would.
        a.hoverLatch = true;
        input.wait(500);
        input.mouseClick(a, 6, a.height / 2);
        input.wait(80);
        check(a.pinned && !b.pinned, "background tap pins this output only");
        check(nonmodal(a), "pinned-only window keeps a Pill-sized input mask");
        away(a, outside);
        check(a.pinned && a.mode === "hover", "pin holds after the pointer leaves");
        input.mouseClick(a.trayLayer, outside.x, outside.y);
        input.wait(150);
        check(a.pinned && a.mode === "hover", "outside click keeps the pin");
        shot(a, "polish-pinned");

        input.mouseClick(mixer);
        input.wait(500);
        check(root.openSurface === "mixer" && a.pinned, "first click opens a menu from the pinned Pill");
        check(!nonmodal(a), "an open menu has a backdrop");
        input.mouseClick(a.trayLayer, outside.x, outside.y);
        input.wait(500);
        check(root.openSurface === "" && a.pinned && a.mode === "hover" && nonmodal(a),
            "backdrop closes the menu and keeps the pin");

        openTestTray(a, "fixture");
        input.mouseClick(a.trayLayer, outside.x, outside.y);
        input.wait(150);
        check(root.activeTray === null && a.pinned && nonmodal(a), "tray dismissal keeps the pin");

        root.testFullscreen = "TEST-A";
        input.wait(500);
        const win = a.trayLayer.Window.window;
        check(win.monFullscreen && !win.visible && win.mask.width === 0, "fullscreen hides the pinned Pill");
        root.testFullscreen = "";
        input.wait(600);
        check(win.visible && a.pinned && a.mode === "hover" && nonmodal(a), "pin returns after fullscreen");

        input.mouseClick(find(a, "pillPinTarget"));
        input.wait(80);
        check(!a.pinned, "explicit toggle unpins");
        away(a, outside);
        check(a.mode === "rest", "unpinned Pill returns to rest");

        Flags.paseoEnabled = true;
        input.wait(900);
        const states = [
            ['{"available":false,"ok":false}', "?", "muted", true, "unavailable"],
            ['{"available":true,"ok":true,"running":0,"waiting":0,"idle":16}', "0", "muted", true, "idle"],
            ['{"available":true,"ok":true,"running":2,"waiting":0,"idle":1}', "2", "active", false, "running"],
            ['{"available":true,"ok":true,"running":1,"waiting":1,"idle":1}', "2", "accent", false, "waiting"]
        ];
        for (const state of states) {
            PaseoStatus.applyPayload(state[0]);
            input.wait(500);
            const chip = find(a, "activityChip:paseo-status");
            check(chip !== null && chip.visible && chip.width > 0 && chip.item.label === state[1]
                && chip.item.tone === state[2] && chip.item.dim === state[3], "Paseo chip at rest: " + state[4]);
            shot(a, "polish-paseo-" + state[4]);
            input.wait(60);
        }
        PaseoStatus.applyPayload(states[1][0]);
        input.wait(500);
        input.mouseClick(find(a, "activityChip:paseo-status"));
        input.wait(600);
        check(root.openSurface === "agents" && a.face === "agents" && !a.pinned,
            "Paseo chip opens the counts without pinning");
        shot(a, "polish-agents");
        input.wait(60);
        root.close();
        Flags.paseoEnabled = false;
        input.wait(500);
        check(find(a, "activityChip:paseo-status") === null, "disabled Paseo has no chip");
    }

    function moduleChecks(a, b) {
        const second = { name: "TEST-B", identity: "Fixture Panel 2", enabled: true };
        Niri.outputs = [{ name: "TEST-A", identity: "TEST-A", enabled: true }, second];
        root.toggleSurface("TEST-A", "pillsettings");
        input.wait(500);
        const page = find(a, "pillSettingsPage");
        input.mouseClick(find(page, "pillControlsEntry"));
        input.wait(500);
        check(page.controlsOpen, "native Pill Controls page opens from Pill settings");
        const trayRow = find(page, "pillControl:tray");
        input.mouseClick(trayRow, 24, trayRow.height / 2);
        check(!a.expandedModules.tray && !b.expandedModules.tray, "native row edits the shared default");
        page.selectedOutputIdentity = second.identity;
        input.mouseClick(trayRow, 24, trayRow.height / 2);
        check(!a.expandedModules.tray && b.expandedModules.tray && page.customFace,
            "display override snapshots just one face");
        Niri.outputs = [Niri.outputs[0]];
        input.wait(30);
        Niri.outputs = [Niri.outputs[0], second];
        input.wait(50);
        check(b.expandedModules.tray, "stable identity restores the override after simulated reconnect");
        page.selectedOutputIdentity = second.identity;
        const reset = find(page, "pillControlsReset");
        input.mouseClick(reset, 24, reset.height / 2);
        check(!b.expandedModules.tray && !page.customFace, "Use default clears the selected face override");
        input.mouseClick(trayRow, 24, trayRow.height / 2);
        input.wait(300);
        shot(a, "modular-display-override");
        input.wait(120);
        page.setControlsFace("rest");
        input.wait(140);
        const restWeather = find(page, "pillControl:weather");
        input.mouseClick(restWeather, 24, restWeather.height / 2);
        check(b.restModules.weather && !a.restModules.weather && b.expandedModules.tray,
            "editing Rest leaves Expanded and the other display alone");
        Flags.pillRevealMode = "hover";
        input.wait(500);
        shot(a, "modular-rest-settings");
        input.wait(120);
        a.surfaceBack();
        check(!page.controlsOpen && a.surface === "pillsettings", "Controls back returns to Pill settings");
        root.close();
        Flags.pillRevealMode = "always";

        Flags.pillModules = { expanded: { dnd: true, awake: true, tray: true } };
        a.hoverLatch = true;
        input.wait(500);
        const tray = a.tray;
        openTestTray(a, "fixture");
        Flags.pillModules = { expanded: { dnd: true, awake: true, tray: false, mixer: false } };
        input.wait(500);
        check(root.activeTray === null && a.tray === tray && !tray.visible,
            "hide an open tray dismisses its menu and retains the instance");
        check(!find(a, "pillMixerButton").enabled && !find(a, "pillMixerButton").visible,
            "hidden Mixer has no active hit region");
        shot(a, "modular-expanded-idle");
        input.wait(120);
        for (const id of ["dnd", "awake"]) {
            const name = "activityChip:" + id;
            const item = find(a, name);
            check(item.item.dim && item.title.endsWith("off"), id + " stays clickable while dim");
            input.mouseClick(item);
            input.wait(120);
            check(!find(a, name).item.dim && find(a, name).title.endsWith("on")
                && a.expandedActivity.filter(entry => entry.id === id).length === 1,
                id + " activates without a duplicate Activity chip");
            input.mouseClick(find(a, name));
            input.wait(120);
            check(find(a, name).item.dim, id + " toggles back off");
        }

        // Trigger only the visible status. Never call a recorder action.
        ScreenRec.recording = true;
        Niri.castsAvailable = true;
        Niri.casts = [{ is_active: true }];
        Flags.pillModules = { expanded: { weather: false, tray: false, wifi: false,
            bluetooth: false, battery: false, inbox: false, mixer: false, system: false,
            recorder: false, power: false, paseo: false, dnd: true, awake: true } };
        input.wait(250);
        check(a.expandedActivity.some(item => item.id === "recording"), "REC remains when recorder is hidden");
        check(a.expandedActivity.some(item => item.id === "cast")
            && a.restActivity.some(item => item.id === "cast"), "cast remains on both faces");
        ScreenRec.recording = false;
        Niri.casts = [];
        a.pinned = true;
        a.availableWidth = 210;
        for (let i = 0; i < 20 && a.face !== "hover"; ++i)
            input.wait(150);
        input.wait(450);
        const pin = find(a, "pillPinTarget");
        const pinEdge = pin.mapToItem(a, pin.width, 0).x;
        check(a.width <= 210 && pinEdge <= a.width && pin.enabled,
            "fitted narrow row keeps the pin inside the capsule: " + [a.width, pinEdge, pin.enabled, a.mode, a.face]);
        const row = find(a, "pillExpandedRow");
        const settings = find(a, "pillSettingsIcon");
        const settingsEdge = settings.mapToItem(a, settings.width, 0).x;
        check(row.scale < 1 && settings.visible && settingsEdge <= a.width,
            "narrow row fits and keeps Settings inside the capsule");
        a.availableWidth = a.trayLayer.width;
        a.pinned = false;

        Flags.pillModules = { expanded: { tray: false, settings: false, mixer: "bad" } };
        Flags.pillRevealMode = "hover";
        input.wait(250);
    }

    Timer {
        interval: 600
        running: Quickshell.env("SPARROW_MODULE_RESTART") === "1"
        onTriggered: {
            const a = find(root.testOverlays["TEST-A"], "testPill:TEST-A");
            const b = find(root.testOverlays["TEST-B"], "testPill:TEST-B");
            Niri.outputs = [{ name: "TEST-B", identity: "Fixture Panel 2", enabled: true }];
            check(!a.expandedModules.tray && a.expandedModules.mixer && b.expandedModules.tray
                && b.restModules.weather, "restart reloads valid shared and display choices and ignores malformed data");
            const win = a.trayLayer.Window.window;
            check(!a.bootSettled && a.face === "hover" && a.revealed === 0, "Hover mode starts parked on Expanded");
            win.edgeHovered = true;
            input.wait(45);
            check(a.face === "hover" && a.revealed > 0, "edge reveal during boot shows Expanded immediately");
            win.edgeHovered = false;
            input.wait(650);
            check(a.face === "hover" && a.revealed < 0.01, "edge exit hides Expanded without a clock step");
            if (!failures)
                console.log("MODULAR_RESTART_PASS");
            Qt.exit(failures > 0 ? 1 : 0);
        }
    }

    Timer {
        interval: 3800
        running: Quickshell.env("SPARROW_MODULE_RESTART") !== "1"
        onTriggered: {
            const a = find(root.testOverlays["TEST-A"], "testPill:TEST-A");
            const b = find(root.testOverlays["TEST-B"], "testPill:TEST-B");
            const mixer = find(a, "pillMixerButton");
            const outside = Qt.point(100, 430);
            const font = Theme.font;
            const palette = String(Theme.primaryText);

            check(!Theme.studio, "single heritage style");
            Flags.shellStyle = "studio";
            check(!Theme.studio, "a persisted legacy studio style is tolerated and ignored");
            check(Flags.uiFont === "" && Theme.font === "Inter Black", "stock default font is Inter Black");
            check(a.s !== b.s, "independent output UI scales");
            check(a.trayLayer.Window.window.testScreen.devicePixelRatio
                !== b.trayLayer.Window.window.testScreen.devicePixelRatio, "offscreen outputs advertise different DPRs");
            const provider = find(a, "testTrayImage:second");
            check(String(provider.source).startsWith("image://") && !provider.asynchronous,
                "image-provider tray icons load synchronously");

            for (const style of ["heritage"]) {
                check(Theme.font === font && String(Theme.primaryText) === palette, "font and palette stable");
                input.mouseMove(a.trayLayer, outside.x, outside.y);
                a.hovered = false;
                a.hoverLatch = false;
                input.wait(500);
                shot(a, style + "-rest");
                for (const scale of [0.85, 1.0]) {
                    Flags.uiScale = scale;
                    input.wait(500);
                    const row = find(a, "pillRestRow");
                    const face = row.parent;
                    for (const part of [row, find(a, "pillRestClock"), find(a, "pillRestTime")]) {
                        const mid = part.mapToItem(face, 0, part.height / 2).y;
                        console.log("centre scale=" + scale + " " + part.objectName + " off=" + (mid - a.height / 2).toFixed(2)
                            + " height=" + a.height.toFixed(2));
                        check(Math.abs(mid - a.height / 2) <= 0.5, part.objectName + " vertically centred at " + scale);
                    }
                    shot(a, style + "-rest-" + Math.round(scale * 100));
                    a.hoverLatch = true;
                    input.wait(500);
                    shot(a, style + "-peek-" + Math.round(scale * 100));
                    a.hoverLatch = false;
                    input.wait(500);
                }
                Flags.uiScale = 0.85;
                input.wait(500);
                a.hoverLatch = true;
                input.wait(500);
                shot(a, style + "-peek");
                const pin = find(a, "pillPinTarget");
                input.mouseClick(pin);
                check(a.pinned && !b.pinned, "pin applies to the clicked output only");
                input.mouseClick(pin);
                check(!a.pinned, "one click unpins");
                openTestTray(a, "fixture");
                shot(a, style + "-tray");
                input.keyClick(Qt.Key_Return);
                const menu = find(a.trayLayer, "trayMenu");
                const card = find(menu, "trayMenuCard");
                input.mousePress(a.trayLayer, outside.x, outside.y);
                input.mouseRelease(card, 32, card.height - 16);
                check(root.activeTray === a.tray, "release over Quit after outside press cannot activate it");
                check(root.activeTray === a.tray, "opening focus does not activate Quit or a row");
                a.hoverLatch = false;
                check(a.mode === "hover" && !a.pinned && b.mode === "rest", "tray hold stays local and unpinned");
                openTestTray(a, "second");
                check(a.tray.menuRevision > 1, "another tray icon replaces menu in one click");
                input.mouseClick(mixer);
                input.wait(500);
                check(root.openSurface === "mixer" && root.activeTray === null, "first Mixer click dismisses tray and opens surface");
                root.close();
                a.hoverLatch = true;
                input.wait(420);

                openTestTray(a, "fixture");
                input.mouseClick(a.trayLayer, outside.x, outside.y);
                input.wait(120);
                check(root.activeTray === null && !a.pinned, "outside click dismisses without pinning");
                a.hoverLatch = true;
                input.wait(420);
                openTestTray(a, "fixture");
                input.keyClick(Qt.Key_Escape);
                input.wait(130);
                check(root.activeTray === null && root.openSurface === "", "Escape dismisses once");

                input.mouseMove(a.trayLayer, outside.x, outside.y);
                for (const page of ["settings", "appearance", "launcher", "calendar",
                        "mixer", "sysmon", "recorder", "diagnostics", "cast", "link", "power"]) {
                    root.toggleSurface("TEST-A", page);
                    input.wait(440);
                    check(a.face === page && a.faceOpacity > 0.99
                        && Math.abs(a.height - a.targetH) < 1.5, style + " " + page + " settled inside Pill");
                    if (page === "power") {
                        const row = find(a, "powerActionRow");
                        check(row.x >= -0.5 && row.x + row.width <= row.parent.width + 0.5,
                            style + " Power tiles stay within the Pill margins");
                    }
                    if (true)
                    {
                        shot(a, style + "-" + page);
                        input.wait(60);
                    }
                }
                check(Sysmon.swapTotalGb === 8 && Sysmon.swapUsedGb === 2,
                    "real telemetry parser publishes swap used and capacity");
                root.close();
                input.wait(450);
            }

            polishChecks(a, b, outside);

            Flags.pillRevealMode = "hover";
            b.hoverLatch = true;
            input.wait(500);
            openTestTray(b, "fixture");
            b.hoverLatch = false;
            input.wait(500);
            check(b.revealed > 0.99 && b.mode === "hover" && !b.pinned, "hover reveal survives pointer leaving");
            shot(b, "heritage-scaled-output");

            root.dismissTrayMenu();
            input.wait(150);
            b.pinned = true;
            away(b, outside);
            input.mouseClick(b.trayLayer, outside.x, outside.y);
            input.wait(500);
            const hoverWin = b.trayLayer.Window.window;
            check(b.pinned && b.revealed > 0.99 && !hoverWin.modal && hoverWin.mask !== null && !a.pinned,
                "hover reveal mode holds an explicit pin, nonmodal");
            b.pinned = false;
            away(b, outside);
            check(b.revealed < 0.01, "hover reveal hides again after unpin");

            moduleChecks(a, b);
            ipc.running = true;
        }
    }

    Process {
        id: ipc
        command: ["qs", "ipc", "-p", Quickshell.env("SPARROW_TEST_QML"), "call", "pill", "page", "TEST-B", "launcher"]
        onExited: exitCode => {
            check(exitCode === 0 && root.activeTray === null && root.openMon === "TEST-B"
                && root.openSurface === "launcher", "public IPC dismisses tray and routes to requested output");
            stress.running = true;
        }
    }

    Timer {
        id: stress
        property int round: 0
        running: false
        repeat: true
        interval: 22
        onTriggered: {
            const pages = ["calendar", "mixer", "settings", "launcher", "settings", "calendar"];
            if (round === 30)
                Flags.reduceMotion = true;
            if (round === 60) {
                stop();
                root.close();
                finish.start();
                return;
            }
            root.toggleSurface(round % 3 === 0 ? "TEST-A" : "TEST-B", pages[round % pages.length]);
            ++round;
        }
    }

    Timer {
        id: finish
        interval: 900
        onTriggered: {
            check(root.activeTray === null && root.openSurface === "", "60 rapid transitions settle closed");
            if (failures === 0)
                console.log("DUAL_STYLE_PASS");
            Qt.exit(failures > 0 ? 1 : 0);
        }
    }
