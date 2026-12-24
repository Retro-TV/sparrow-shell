import QtQuick

/**
 * A PipeWire volumesChanged signal also announces initial parameter population,
 * device removal and per-channel updates. Only a change to an already-ready
 * default device's level or mute state is a volume action worth showing.
 */
Item {
    id: root

    property var node: null
    readonly property var audio: node ? node.audio : null
    property var remembered: null
    signal changed()

    function observe(announce) {
        if (!node || !node.ready || !audio || !Number.isFinite(audio.volume)) {
            remembered = null;
            return;
        }
        const level = Math.round(audio.volume * 100);
        const muted = audio.muted;
        const previous = remembered;
        remembered = { node: node, level: level, muted: muted };
        if (announce && previous && previous.node === node
                && (previous.level !== level || previous.muted !== muted))
            changed();
    }

    // Replacing a sink/source establishes a baseline, not a volume action.
    // A real adjustment on the new device can announce immediately afterwards.
    onNodeChanged: observe(false)
    onAudioChanged: observe(false)
    Component.onCompleted: observe(false)

    Connections {
        target: root.node
        function onReadyChanged() { root.observe(false); }
    }
    Connections {
        target: root.audio
        function onVolumesChanged() { root.observe(true); }
        function onMutedChanged() { root.observe(true); }
    }
}
