import QtQuick
import Quickshell
import "Singletons"

ShellRoot {
    function check(condition, message) {
        if (!condition)
            throw new Error(message);
    }
    Timer {
        interval: 100
        running: true
        repeat: true
        onTriggered: {
            if (!ThemeManager.ready || !Flags.flagsStateReady)
                return;
            try {
                check(ThemeManager.catalogError === "", ThemeManager.catalogError);
                check(ThemeManager.activeId === "sparrow-default", "default selection");
                check(ThemeManager.options.length === 2, "Default plus test-only definition");
                check(Flags.useThemeColors === false, "upgrade color preference");
                check(Flags.paletteMode === "dynamic" && Flags.paletteVariant === "content"
                    && Flags.appearanceMode === "light", "saved palette preferences");
                check(ThemeManager.selectTheme("contract-fixture"), "second validated identity");
                check(ThemeManager.activeId === "contract-fixture" && Theme.settingsRowRadius === 2
                    && Motion.fast === 170, "resolved tokens update without a shell restart");
                check(!Flags.useThemeColors && Flags.paletteVariant === "content", "visual selection preserves source");
                check(ThemeManager.selectTheme("sparrow-default"), "restore default");
                check(!ThemeManager.selectTheme("missing"), "unknown selection rejected");
                Flags.visualThemeId = "missing";
                check(ThemeManager.fallback && ThemeManager.activeId === "sparrow-default", "missing selection fallback");
                check(ThemeManager.selectTheme("sparrow-default"), "valid selection");
                check(Theme.settingsRowRadius === 9 && Theme.settingsHeaderHeight === 22
                    && Theme.headingSize === 10 && Theme.headingTracking === 1.6, "default metrics");
                check(Motion.fast === 140 && Motion.morph === 420 && Motion.heat === 1100, "default motion");
                Flags.reduceMotion = true;
                check(Motion.fast === 56 && Motion.morph === 168, "existing reduced motion: " + Motion.fast + ", " + Motion.morph + ", " + Motion.mult + ", flag=" + Flags.reduceMotion);
                Flags.reduceMotion = false;
                check(Qt.colorEqual(Theme.cream, Dyn.cream) && Qt.colorEqual(Theme.onGlow, Dyn.primary), "legacy color aliases");
                check(typeof Theme.flameInk === "string" && Theme.flameInk === Dyn.primary, "Canvas hex contract");
                check(Theme.joinArtists(["a", "b"], "") === "a, b", "legacy artist helper");
                // The runner substitutes a harmless recorder for wallpaper.sh.
                // Exercise real setters, debounce, serialization and persisted reload.
                ThemeManager.setUseThemeColors(true);
                ThemeManager.selectTheme("sparrow-default");
                check(Flags.paletteMode === "dynamic" && Flags.paletteVariant === "content"
                    && Flags.appearanceMode === "light", "toggle must preserve palette configuration");
                console.log("THEME_SMOKE_PASS");
                running = false;
                churn.restart();
                finish.restart();
            } catch (error) {
                console.error("THEME_SMOKE_FAIL: " + error);
                Qt.quit();
            }
        }
    }
    Timer {
        id: churn
        interval: 300
        onTriggered: {
            ThemeManager.setUseThemeColors(false);
            ThemeManager.setUseThemeColors(true);
            ThemeManager.setUseThemeColors(false);
            check(ThemeManager.activeId === "sparrow-default", "color changes preserve visual identity");
        }
    }
    Timer {
        id: finish
        interval: 1800
        onTriggered: Qt.quit()
    }
}
