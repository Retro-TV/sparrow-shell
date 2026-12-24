import QtQuick
import Quickshell
import "."

ShellRoot {
    id: test
    property int speakerFlashes: 0
    property int micFlashes: 0
    property int checks: 0
    property int failures: 0
    property var selected: speaker
    property var captured: microphone

    component FakeAudio: QtObject {
        property real volume: 0
        property bool muted: false
        signal volumesChanged()
        function setLevel(value) {
            volume = value;
            volumesChanged();
        }
    }
    component FakeNode: QtObject {
        property bool ready: false
        property QtObject audio: FakeAudio {}
    }
    FakeNode { id: speaker }
    FakeNode { id: transientSink }
    FakeNode { id: otherSink }
    FakeNode { id: microphone }
    FakeNode { id: notificationStream }
    AudioOsdGate {
        node: test.selected
        onChanged: test.speakerFlashes++
    }
    AudioOsdGate {
        node: test.captured
        onChanged: test.micFlashes++
    }
    function expect(description, output, input) {
        checks++;
        let ok = speakerFlashes === output && micFlashes === input;
        console.log((ok ? "PASS " : "FAIL ") + description + ": " + speakerFlashes + "/" + micFlashes);
        if (!ok) failures++;
    }
    Timer {
        running: true
        interval: 10
        onTriggered: {
            // Live capture showed initial volumesChanged occurring before ready.
            speaker.audio.setLevel(1.0);
            microphone.audio.setLevel(0.88);
            speaker.ready = true;
            microphone.ready = true;
            expect("initial parameter population", 0, 0);

            speaker.audio.volumesChanged();
            speaker.audio.mutedChanged();
            microphone.audio.volumesChanged();
            notificationStream.ready = true;
            notificationStream.audio.setLevel(0.75);
            expect("unchanged events and new notification stream", 0, 0);
            speaker.audio.setLevel(0.99999);
            expect("invisible float roundoff", 0, 0);

            speaker.audio.setLevel(0.9);
            expect("real volume hotkey", 1, 0);
            speaker.audio.volumesChanged();
            expect("repeated stable level", 1, 0);
            speaker.audio.muted = true;
            speaker.audio.mutedChanged();
            speaker.audio.muted = false;
            expect("real mute and unmute only", 3, 0);

            // Recreate the observed private audio tunnel restart, including
            // 100% parameter population and unready 0% on removal.
            speaker.ready = false;
            speaker.audio.setLevel(0);
            selected = transientSink;
            transientSink.audio.setLevel(1.0);
            transientSink.ready = true;
            transientSink.ready = false;
            transientSink.audio.setLevel(0);
            selected = null;
            selected = speaker;
            speaker.audio.setLevel(1.0);
            speaker.ready = true;
            expect("transient default sink removal and recreation", 3, 0);
            speaker.audio.setLevel(0.8);
            expect("hotkey after reconnect", 4, 0);

            otherSink.audio.setLevel(0.42);
            otherSink.ready = true;
            selected = otherSink;
            expect("already-ready replacement establishes baseline", 4, 0);
            otherSink.audio.setLevel(0.52);
            expect("real change on replacement", 5, 0);
            microphone.audio.muted = true;
            microphone.audio.setLevel(0.74);
            expect("independent mic mute and volume", 5, 2);
            microphone.ready = false;
            microphone.audio.setLevel(0);
            microphone.audio.muted = false;
            microphone.audio.setLevel(0.74);
            microphone.ready = true;
            expect("mic readiness loss and repopulation", 5, 2);
            microphone.audio.muted = true;
            expect("real mic hotkey after reconnect", 5, 3);

            console.log("AUDIO_OSD_GATE " + (test.failures ? "FAIL" : "PASS") + " " + test.checks);
            Qt.quit();
        }
    }
}
