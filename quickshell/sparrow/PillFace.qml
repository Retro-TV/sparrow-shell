import QtQuick

/**
 * One face of the Pill. It is laid out at its own final size and centred in the
 * capsule, so a morph uncovers it instead of re-flowing it every frame. The host
 * owns the only content opacity and lends it to whichever face is shown.
 *
 * Lazy faces set `sourceComponent` and flip `active`; simple ones just declare
 * children.
 */
Item {
    id: frame

    required property var host
    required property string face
    property real insetX: 0
    property real insetY: 0

    property alias active: loader.active
    property alias item: loader.item
    property alias sourceComponent: loader.sourceComponent

    readonly property bool shown: host.face === face
    readonly property bool wanted: host.mode === face

    width: Math.max(0, (shown ? host.stageW : host.goalW) - 2 * insetX)
    height: Math.max(0, (shown ? host.stageH : host.goalH) - 2 * insetY)
    x: (host.width - width) / 2
    y: insetY + (shown && wanted ? (1 - host.faceOpacity) * 3 * host.s : 0)

    enabled: wanted
    opacity: shown ? host.faceOpacity : 0
    // Visible as soon as it is wanted, so a field can take focus while the
    // capsule is still growing. Zero opacity is not drawn.
    visible: shown || wanted

    Loader {
        id: loader
        active: false
        anchors.fill: parent
    }
}
