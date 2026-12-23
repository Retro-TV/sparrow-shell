import QtQuick

// Stands in for PanelWindow: the offscreen platform has no layer-shell.
Item {
    property var screen
    property var mask
    property color color
    property var exclusionMode
    property real exclusiveZone
    property bool aboveWindows
    width: 1400
    height: 700
}
