import QtQuick
import "Singletons"

/** Same press-to-dismiss policy as other Sparrow surfaces. The host enables
 * the full overlay mask only for a deliberately opened, idle storage card.
 * The first outside press dismisses; never hook or replay input to another app.
 */
MouseArea {
    id: root
    property rect pillRect
    acceptedButtons: Qt.AllButtons
    onPressed: mouse => {
        const r = root.pillRect;
        if (mouse.x < r.x || mouse.x > r.x + r.width
                || mouse.y < r.y || mouse.y > r.y + r.height)
            CardHost.dismissStorage();
    }
}
