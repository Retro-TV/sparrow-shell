import QtQuick
import Quickshell
import "Singletons"

// Real Osd and Players on a private D-Bus. Announcements deliberately simulate
// the browser's metadata/playback bursts, including while another OSD is visible.
ShellRoot {
    id: test
    property int failures: 0
    property int phase: 0
    function check(ok, label) {
        if (ok) console.log("PASS " + label);
        else { failures++; console.error("FAIL " + label); }
    }
    Osd {
        id: osd
        width: 250; height: 44
        screenName: Niri.focusedOutput || (Quickshell.screens.length ? Quickshell.screens[0].name : "")
    }
    Timer {
        interval: 1900; repeat: true; running: true
        onTriggered: {
            if (test.phase === 0) {
                check(osd.armed, "OSD armed");
                for (let i = 0; i < 30; i++) Players.announce(null);
                check(!osd.flashing, "media burst never expands pill");
                check(!osd.flash("track") && !osd.flashing, "legacy track request rejected");
                osd.suppressed = true;
                Players.announce(null);
                osd.suppressed = false;
                check(!osd.flashing, "no deferred media flash after menu closes");
                check(osd.flash("volume") && osd.flashing && osd.kind === "volume", "volume remains visible");
                Players.announce(null);
                check(osd.kind === "volume", "media never steals hardware OSD");
            } else if (test.phase === 1) {
                check(!osd.flashing, "hardware OSD hides with no media replay");
                check(osd.flash("microphone") && osd.kind === "microphone", "mic OSD remains");
                check(osd.flash("brightness") && osd.kind === "brightness", "brightness OSD remains");
                check(osd.flash("workspace") && osd.kind === "workspace", "workspace OSD remains");
                check(osd.flash("battery") && osd.kind === "battery", "battery OSD remains");
                check(osd.flash("record") && osd.kind === "record", "recording OSD remains");
                osd.suppressed = true;
                check(!osd.flashing, "suppression still hides hardware OSD");
                console.log(test.failures ? "PILL_MEDIA_OSD_FAIL" : "PILL_MEDIA_OSD_PASS");
                Qt.quit();
            }
            test.phase++;
        }
    }
}
