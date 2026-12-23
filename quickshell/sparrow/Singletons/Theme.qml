pragma Singleton
import QtQuick
import Quickshell
import "../lib/contrast.js" as Contrast

/**
 * Stable design tokens mapped from the current canonical semantic palette.
 * Static and dynamic source selection happens upstream; this singleton never
 * recolors or adjusts Matugen roles on its own.
 */
Singleton {
    readonly property var tokens: ThemeManager.tokens
    readonly property var variants: ThemeManager.variants
    /** Single heritage design; a persisted legacy shellStyle is tolerated and ignored. */
    readonly property bool studio: false
    readonly property color styleGroupBg: studio ? Qt.alpha(cream, isLight ? 0.055 : 0.048) : "transparent"
    readonly property color styleGroupBorder: studio ? "transparent" : hairSoft
    readonly property real styleGroupRadius: studio ? 11 : 0
    readonly property real styleControlRadius: studio ? 8 : 7
    readonly property color styleActiveBg: studio ? accentFill : accentContainer
    readonly property color styleActiveInk: studio ? accentFillInk : accentContainerInk
    readonly property color styleActiveBorder: studio ? "transparent" : Qt.alpha(onGlow, 0.45)
    readonly property color styleHoverBg: studio ? Qt.alpha(cream, isLight ? 0.08 : 0.065) : frameBg
    readonly property color styleWellBg: studio ? Qt.alpha(cream, isLight ? 0.06 : 0.05) : tileBg
    readonly property color styleRowDivider: studio ? Qt.alpha(cream, isLight ? 0.06 : 0.045) : hairSoft
    readonly property real styleHeadingSize: studio ? 13 : headingSize
    readonly property real styleHeadingTracking: studio ? 0 : headingTracking
    readonly property int styleHeadingCaps: studio ? Font.MixedCase : Font.AllUppercase
    readonly property color styleHeadingColor: studio ? primaryText : sectionText
    readonly property real settingsRowRadius: tokens.geometry ? tokens.geometry.settingsRowRadius : 9
    readonly property real settingsHeaderHeight: tokens.geometry ? tokens.geometry.settingsHeaderHeight : 22
    readonly property real headingSize: tokens.typography ? tokens.typography.heading.size : 10
    readonly property int headingWeight: tokens.typography ? tokens.typography.heading.weight : Font.DemiBold
    readonly property real headingTracking: tokens.typography ? tokens.typography.heading.tracking : 1.6
    readonly property color onGlow: Dyn.primary
    readonly property color verm: Dyn.primaryContainer
    readonly property color vermLit: Dyn.primary
    readonly property color vermDeep: Dyn.primaryContainer
    readonly property color cream: Dyn.cream
    readonly property color bright: Dyn.bright
    // `cream` is the existing, live-verified on-surface foreground token.
    // Keep this semantic alias on that token so primary labels use the same
    // generated Matugen value consistently throughout the shell.
    readonly property color primaryText: cream
    readonly property bool isLight: Dyn.resolvedMode === "light"
    /** The two ends of the Pill body gradient: every text role is measured on both. */
    readonly property var cardColors: [Dyn.surfaceContainerHigh, Dyn.surfaceContainerLow]
    readonly property color secondaryText: !isLight ? Dyn.onSurfaceVariant : Contrast.pick([Dyn.onSurfaceVariant, Dyn.surfaceInk], cardColors, 4.5)
    /** Quietest readable text. `faint` stays for decorative and disabled marks only. */
    readonly property color mutedText: !isLight ? Dyn.outline : Contrast.pick([Dyn.outline, Dyn.onSurfaceVariant, Dyn.surfaceInk], cardColors, 4.5)
    readonly property color disabledText: Dyn.outlineVariant
    readonly property color sectionText: Dyn.onSurfaceVariant
    readonly property color accentText: !isLight ? Dyn.primary : Contrast.pick([Dyn.primary, Dyn.surfaceInk], cardColors, 4.5)
    readonly property color accentFill: Dyn.primary
    readonly property color accentFillInk: Dyn.primaryInk
    readonly property color accentContainer: Dyn.primaryContainer
    readonly property color accentContainerInk: Contrast.pick([Dyn.primaryContainerInk, Dyn.surfaceInk, Dyn.surface], [Dyn.primaryContainer], 4.5)
    readonly property color danger: Contrast.pick([Dyn.error, Dyn.surfaceInk], cardColors, 4.5)
    readonly property color focusRing: Qt.alpha(Dyn.primary, 0.9)
    readonly property color trackBg: Qt.alpha(Dyn.surfaceInk, 0.18)
    readonly property color dim: Dyn.dim
    readonly property color cardTop: Dyn.surfaceContainerHigh
    readonly property color cardBot: Dyn.surfaceContainerLow
    readonly property color border: Dyn.outlineVariant
    readonly property color shadow:     Qt.rgba(0, 0, 0, 0.55)
    readonly property color tileBg: Dyn.surface
    readonly property color subtle: Dyn.subtle
    readonly property color faint: Dyn.faint
    readonly property color iconDim: Dyn.iconDim
    readonly property color hair:     Qt.alpha(cream, 0.13)
    readonly property color hairSoft: Qt.alpha(cream, 0.08)
    readonly property color sheen:    isLight ? Qt.alpha("#ffffff", 0.70) : Qt.alpha(cream, 0.07)
    readonly property color vermDim: Dyn.secondaryContainer
    readonly property color vermDimDeep: Dyn.surfaceContainerLowest
    readonly property color vermBurn: Dyn.primaryContainer
    readonly property color tickRest: Dyn.tickRest
    readonly property color threadBg:  Qt.alpha(cream, 0.13)
    readonly property color flameCore: Dyn.onPrimary
    readonly property color flameGlow: onGlow

    /**
     * Flame canvas ramp: literal hex strings (color type won't work), fed
     * directly to Canvas addColorStop/strokeStyle. A color property serializes
     * to #aarrggbb and corrupts the gradient render, so the dynamic branch passes
     * matugen's raw hex strings through untouched rather than any Qt.darker math.
     */
    readonly property string flameInk: Dyn.primary
    readonly property string flameEmber: Dyn.primaryContainer
    readonly property string flameBurn: Dyn.primaryContainer
    readonly property string flameTip: Dyn.onPrimaryContainer
    readonly property color todayWarm: onGlow
    readonly property color ghost: Dyn.surfaceContainerHighest
    readonly property color frameBg:      Qt.alpha(cream, 0.055)
    readonly property color frameBorder:  Qt.alpha(cream, 0.10)
    readonly property color creamMenu:     Qt.alpha(cream, 0.82)
    readonly property real shadowOpacity: isLight ? 0.18 : 0.5
    /** Snapshot of installed system families for the font picker and font validation. */
    property var fontFamilies: Qt.fontFamilies()
    // Inter Black is the product default used by Sparrow's canonical desktop.
    // Keep a saved font choice when installed; an empty/missing preference on a
    // fresh account (or after Reset in Look) resolves to the same default.
    readonly property string defaultFont: tokens.typography && fontFamilies.indexOf(tokens.typography.body.family) >= 0 ? tokens.typography.body.family : "Inter Black"
    readonly property string font: (Flags.uiFont.length > 0 && fontFamilies.indexOf(Flags.uiFont) >= 0) ? Flags.uiFont : defaultFont

    /** Scaled text size that never collapses below a readable pixel floor. */
    function px(base, s, floor) {
        return Math.max(floor, Math.round(base * s * 2) / 2);
    }

    /**
     * MPRIS trackArtists arrives as a JS array from some players and as a
     * plain string from others (Spotify); calling join on the string throws
     * and kills the whole binding. Handles both, falls back to trackArtist.
     */
    function joinArtists(artists, single) {
        if (artists && typeof artists.join === "function" && artists.length > 0)
            return artists.join(", ");
        if (artists && String(artists).length > 0)
            return String(artists);
        return single ? String(single) : "";
    }
}
