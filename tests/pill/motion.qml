import QtQuick
import Quickshell
import "Singletons"

// Steps the real Pill's choreography by hand, so every frame of every morph is
// inspected and no result depends on machine speed.
ShellRoot {
    id: test
    property int failures: 0
    property int frames: 0
    property var list: []
    readonly property string shots: Quickshell.env("SPARROW_SHOTS")

    function check(condition, message) {
        if (!condition) { failures++; console.error("NOT OK " + message); }
        else console.log("ok " + message);
    }
    function faces(item, out) {
        if (item.host !== undefined && item.face !== undefined && item.wanted !== undefined)
            out.push(item);
        for (let i = 0; i < item.children.length; i++)
            faces(item.children[i], out);
        return out;
    }
    property string broken: ""
    function inspect(label) {
        frames++;
        const lit = list.filter(f => f.opacity > 0 && f.visible);
        if (lit.length > 1)
            broken = label + ": two faces " + lit.map(f => f.face);
        if (lit.length === 1 && lit[0].face !== p.face)
            broken = label + ": wrong face";
        const live = list.filter(f => f.enabled);
        if (live.length !== 1 || live[0].face !== p.mode)
            broken = label + ": input goes to " + live.map(f => f.face);
        if (p.morphing !== p.children[p.children.length - 1].clip)
            broken = label + ": clip does not follow the morph";
    }
    function run(ms, hz, label) {
        for (let t = 0; t < ms; t += 1000 / hz) {
            p.advanceMotion(1 / hz);
            inspect(label);
        }
    }
    function go(name) {
        p.surface = name === "rest" || name === "hover" ? "" : name;
        p.forcePinned = name === "hover";
    }
    function settledOn(name) {
        return p.mode === name && p.face === name && p.faceOpacity === 1 && !p.morphing
            && Math.abs(p.width - p.targetW) <= 2 && Math.abs(p.height - p.targetH) <= 1;
    }

    FloatingWindow {
        implicitWidth: 1000
        implicitHeight: 760
        color: "#30343a"
        Item {
            id: stage
            anchors.fill: parent
            Rectangle { anchors.fill: parent; color: "#30343a" }
            Pill {
                id: p
                screenName: "A"
                manualMotion: true
                anchors.horizontalCenter: parent.horizontalCenter
                y: 20
            }
        }
    }

    // Film: freeze the morph at chosen times and photograph the real scene.
    property var film: []
    property int shot: 0
    function shoot() {
        if (shot >= film.length || !shots) { finish(); return; }
        const f = film[shot++];
        if (f.from) { go(f.from); run(900, 240, "film"); go(f.to); }
        run(f.ms, 240, "film");
        paint.name = f.name;
        paint.restart();
    }
    Timer {
        id: paint
        property string name
        interval: 90
        onTriggered: stage.grabToImage(r => { r.saveToFile(test.shots + "/" + name + ".png"); test.shoot(); })
    }
    function finish() {
        console.log(frames + " frames inspected");
        console.log("PILL_MOTION_" + (failures ? "FAIL" : "PASS"));
        Qt.quit();
    }

    // A second Pill on the real clock: the driver must start and stop itself.
    Pill { id: auto; screenName: "B"; visible: false }
    property double began: 0

    Timer {
        interval: 600
        running: true
        onTriggered: {
            list = faces(p, []);
            check(list.length === Object.keys(p.surfaces).length + Object.keys(p.modeSize).length + 1,
                "every mode has a face: " + list.length);
            run(500, 240, "boot");
            check(settledOn("rest"), "starts at rest");

            const names = ["launcher", "settings", "look", "display", "calendar", "mixer", "power",
                "recorder", "sysmon", "battery", "keybinds", "appearance", "link", "diagnostics", "agents", "cast"];
            for (const n of names) {
                const before = Date.now();
                go(n);
                console.log("cold open " + n + " " + (Date.now() - before) + " ms");
                run(1000, 240, "rest>" + n);
                if (!settledOn(n)) check(false, "settles on " + n + " " + [p.mode, p.face, p.width, p.targetW, p.height, p.targetH]);
                go("hover"); run(1000, 60, n + ">hover");
                if (!settledOn("hover")) check(false, "returns to peek from " + n);
                go("rest"); run(1000, 144, "hover>rest");
                if (!settledOn("rest")) check(false, "returns to rest from " + n);
            }
            for (let i = 0; i < names.length; i++) {
                go(names[i]);
                run(1000, 240, names[(i || names.length) - 1] + ">" + names[i]);
            }
            check(broken === "", "one face, one input target, clipped in motion " + broken);

            go("rest"); run(1000, 240, "");
            for (let i = 0; i < 400; i++) {
                go(["rest", "hover"].concat(names)[(i * 7) % 18]);
                run([4, 20, 45, 90, 160][i % 5], 240, "storm " + i);
            }
            go("launcher"); run(1000, 240, "storm end");
            check(broken === "" && settledOn("launcher"), "rapid switching ends on the last request " + broken);

            const launcher = list.find(f => f.face === "launcher");
            go("rest"); run(40, 240, "");
            check(p.face === "launcher" && launcher.width === 360 && p.height === 332,
                "a leaving surface keeps its layout and the capsule waits for it");
            go("launcher"); run(1000, 240, "");
            go("settings"); go("launcher"); run(8, 240, "");
            check(p.face === "launcher" && p.faceOpacity > 0.8, "open-close-open does not blink");

            Flags.reduceMotion = true;
            check(Motion.heat === 1100, "reduced motion keeps the safety hold");
            go("rest"); run(17, 60, "reduced");
            check(p.face === "rest", "reduced motion swaps at once");
            run(300, 60, "reduced");
            check(settledOn("rest"), "reduced motion settles quickly");
            Flags.reduceMotion = false;

            began = Date.now();
            auto.surface = "launcher";
            watch.start();
        }
    }
    Timer {
        id: watch
        interval: 16
        repeat: true
        onTriggered: {
            const late = Date.now() - began > 3000;
            if (auto.morphing && !late) return;
            stop();
            check(!late && auto.face === "launcher" && auto.height === 332,
                "real clock settles and stops: " + (Date.now() - began) + " ms");
            film = [
                { from: "rest", to: "launcher", ms: 50, name: "open-050" }, { ms: 80, name: "open-130" },
                { ms: 60, name: "open-190" }, { ms: 300, name: "open-490" },
                { from: "launcher", to: "settings", ms: 45, name: "switch-045" }, { ms: 60, name: "switch-105" },
                { ms: 400, name: "switch-505" },
                { from: "look", to: "rest", ms: 45, name: "close-045" }, { ms: 55, name: "close-100" },
                { ms: 80, name: "close-180" }, { ms: 400, name: "close-580" },
                { from: "hover", to: "rest", ms: 45, name: "peek-045" }, { ms: 50, name: "peek-095" },
                { from: "rest", to: "hover", ms: 700, name: "peek-open" }
            ];
            shoot();
        }
    }
}
