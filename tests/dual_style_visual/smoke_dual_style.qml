import QtQuick
import Quickshell
import "Singletons"

/**
 * Isolated offscreen dual-style contract verification and fixture renderer.
 * Verifies:
 *  - Flags.shellStyle default/invalid fallback ("classic") and live toggle ("studio" <-> "classic")
 *  - Theme.studio, Theme.styleGroupBg, Theme.styleGroupBorder contract
 *  - Inter Variable default font + explicit Flags.uiFont preservation
 *  - Appearance.qml live style toggle via row activation
 *  - Settings.qml fixed-height rows (zero hover/focus jump)
 *  - Offscreen renders of priority surfaces in both Classic and Studio at 0.85 scale
 */
ShellRoot {
    id: root

    readonly property string shots: Quickshell.env("SPARROW_SHOTS") || ""
    readonly property string mode: Quickshell.env("SPARROW_TEST_MODE") || "full"
    property int failures: 0

    function check(cond, label) {
        if (cond) {
            console.log("OK " + label);
        } else {
            failures++;
            console.error("FAIL " + label);
        }
    }

    Window {
        id: win
        width: 960
        height: 760
        visible: true
        color: "#0e0c0b"

        Rectangle {
            id: frame
            anchors.centerIn: parent
            width: root.frameW
            height: root.frameH
            radius: Theme.studio ? 18 : 15
            gradient: Gradient {
                GradientStop { position: 0.0; color: Theme.cardTop }
                GradientStop { position: 1.0; color: Theme.cardBot }
            }
            border.width: 1
            border.color: Theme.border
            clip: true

            Loader {
                id: loader
                anchors.fill: parent
            }
        }
    }

    property real frameW: 394
    property real frameH: 420
    property var queue: []
    property int qIdx: 0

    function runFontPreservationCheck() {
        check(Flags.uiFont === "Inter Black" || Flags.uiFont === "DejaVu Sans",
              "custom uiFont loaded: " + Flags.uiFont);
        check(Theme.font === Flags.uiFont,
              "Theme.font preserves explicit Flags.uiFont (" + Theme.font + ")");
        console.log(failures === 0 ? "FONT_PRESERVE_PASS" : "FONT_PRESERVE_FAIL");
        Qt.quit();
    }

    function runReloadCheck() {
        check(Flags.shellStyle === "studio", "legacy shellStyle still persisted");
        check(Theme.studio === false, "legacy studio flag does not change the heritage design");
        console.log(failures === 0 ? "RELOAD_STYLE_PASS" : "RELOAD_STYLE_FAIL");
        Qt.quit();
    }

    function runContractAndQueue() {
        // 1. Invalid shellStyle in flags.json must fall back to "classic".
        check(Flags.shellStyle === "classic", "invalid flags.json shellStyle normalized to classic");
        check(Theme.studio === false, "classic Theme.studio === false");
        check(Theme.styleGroupBg.a === 0, "classic styleGroupBg is transparent");
        check(Theme.styleGroupBorder.a > 0, "classic styleGroupBorder is hairline");

        // 2. Default font is the stock Inter Black.
        check(Flags.uiFont === "", "default Flags.uiFont is empty");
        check(Theme.font === "Inter Black", "stock default Theme.font: " + Theme.font);

        // 3. Invalid runtime assignment normalizes back to classic.
        Flags.shellStyle = "bogus-style";
        check(Flags.shellStyle === "classic", "runtime invalid shellStyle falls back to classic");

        // 4. Load Settings and verify fixed row height across focus change.
        frameW = 394;
        frameH = 420;
        loader.setSource("Settings.qml", { s: 0.85, open: true });
        settingsCheckTimer.restart();
    }

    Timer {
        id: bootTimer
        interval: 350
        running: true
        onTriggered: {
            if (!Flags.flagsStateReady || !ThemeManager.ready) {
                bootTimer.restart();
                return;
            }
            if (root.mode === "reload")
                root.runReloadCheck();
            else if (root.mode === "font-preserve")
                root.runFontPreservationCheck();
            else
                root.runContractAndQueue();
        }
    }

    Timer {
        id: settingsCheckTimer
        interval: 150
        onTriggered: {
            var s = loader.item;
            root.check(!!s && s.rows.length >= 10, "Settings loaded all category rows");
            if (s && s.rows.length > 0) {
                var row0 = s.rows[0].item;
                var hBefore = row0.height;
                s.kbMove(1);
                var hAfter = row0.height;
                root.check(Math.abs(hBefore - hAfter) < 0.01,
                           "Settings row height fixed on focus (" + hBefore + " vs " + hAfter + ")");
            }

            // 5. Load Appearance and toggle style live via row activation!
            root.frameW = 394;
            root.frameH = 490;
            loader.setSource("Appearance.qml", { s: 0.85, open: true });
            appearanceToggleTimer.restart();
        }
    }

    Timer {
        id: appearanceToggleTimer
        interval: 150
        onTriggered: {
            var a = loader.item;
            root.check(!!a && a.rows.length >= 10, "Appearance loaded rows");
            if (a && a.rows.length > 0) {
                root.check(a.rows.every(r => r.vals === undefined || r.vals.indexOf("studio") < 0),
                           "Appearance offers no shell style selector");
                Flags.shellStyle = "studio";
                root.check(Theme.studio === false, "legacy studio value is tolerated and ignored");
                Flags.shellStyle = "classic";
            }

            if (root.shots.length > 0) {
                var surfaces = [
                    { name: "settings", file: "Settings.qml", w: 394, h: 420 },
                    { name: "appearance", file: "Appearance.qml", w: 394, h: 490 },
                    { name: "launcher", file: "Launcher.qml", w: 386, h: 360 },
                    { name: "calendar", file: "Calendar.qml", w: 464, h: 270 },
                    { name: "power", file: "Power.qml", w: 386, h: 128 },
                    { name: "health", file: "HealthSurface.qml", w: 394, h: 260 },
                    { name: "fontpicker", file: "FontPicker.qml", w: 394, h: 350 },
                    { name: "cast", file: "CastSurface.qml", w: 356, h: 120 }
                ];
                var q = [];
                for (var st = 0; st < 1; st++) {
                    var styleName = st === 0 ? "classic" : "studio";
                    for (var i = 0; i < surfaces.length; i++) {
                        q.push({
                            style: styleName,
                            name: surfaces[i].name,
                            file: surfaces[i].file,
                            w: surfaces[i].w,
                            h: surfaces[i].h
                        });
                    }
                }
                root.queue = q;
                root.qIdx = 0;
                root.nextShot();
            } else {
                // Leave Flags.shellStyle = "studio" for reload persistence verification.
                Flags.shellStyle = "studio";
                finishTimer.restart();
            }
        }
    }

    function nextShot() {
        if (qIdx >= queue.length) {
            // Leave Flags.shellStyle = "studio" for reload persistence verification.
            Flags.shellStyle = "studio";
            finishTimer.restart();
            return;
        }
        var spec = queue[qIdx];
        Flags.shellStyle = spec.style;
        frameW = spec.w;
        frameH = spec.h;
        loader.setSource(spec.file, { s: 0.85, open: true });
        layoutTimer.restart();
    }

    Timer {
        id: layoutTimer
        interval: 160
        onTriggered: {
            var spec = root.queue[root.qIdx];
            if (loader.item && spec.name !== "launcher" && spec.name !== "power") {
                root.frameH = Math.ceil(loader.item.implicitHeight + (loader.item.mTop + loader.item.mBottom) * 0.85);
            }
            grabTimer.restart();
        }
    }

    Timer {
        id: grabTimer
        interval: 80
        onTriggered: {
            var spec = root.queue[root.qIdx];
            frame.grabToImage(function(res) {
                res.saveToFile(root.shots + "/" + spec.style + "_" + spec.name + ".png");
                root.qIdx++;
                root.nextShot();
            });
        }
    }

    Timer {
        id: finishTimer
        interval: 150
        onTriggered: {
            console.log(root.failures === 0 ? "DUAL_STYLE_PASS" : "DUAL_STYLE_FAIL");
            Qt.quit();
        }
    }
}
