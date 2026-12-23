pragma Singleton
import QtQuick
import Quickshell

Singleton {
    readonly property real mult: Flags.reduceMotion ? 0.4 : 1
    readonly property int fast:     Math.round((Theme.tokens.motion ? Theme.tokens.motion.fast : 140) * mult)
    readonly property int standard: Math.round((Theme.tokens.motion ? Theme.tokens.motion.standard : 300) * mult)
    readonly property int morph:    Math.round((Theme.tokens.motion ? Theme.tokens.motion.morph : 420) * mult)
    readonly property int shapeshift: Math.round((Theme.tokens.motion ? Theme.tokens.motion.shapeshift : 820) * mult)
    readonly property int glide:    Math.round((Theme.tokens.motion ? Theme.tokens.motion.glide : 260) * mult)
    /** Hold-to-confirm is a safeguard: reduced motion must not shorten it. */
    readonly property int heat:     1100
    /** Pill content handoff: old face out, then new face in. */
    readonly property int contentOut: Flags.reduceMotion ? 0 : 70
    readonly property int contentIn:  Flags.reduceMotion ? 90 : 110
    readonly property int easeStandard: Easing.OutCubic
    readonly property int easeMorph:    Easing.BezierSpline

    /**
     * Liquid morph curve, cubic-bezier(0.16, 1, 0.3, 1). Front-loaded like an
     * exponential chase but with a long, visible settle tail. Use with
     * easeMorph (BezierSpline).
     */
    readonly property var morphCurve: [0.16, 1, 0.3, 1, 1, 1]
    readonly property real rSmall: 7
    readonly property real rTile:  13

    /** Looping scan/pairing breath pulse. */
    readonly property int pulse: Math.round(420 * mult)
}
