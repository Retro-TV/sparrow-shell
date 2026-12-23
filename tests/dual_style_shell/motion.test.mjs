import assert from "node:assert/strict";
import { createRequire } from "node:module";
import test from "node:test";

const require = createRequire(import.meta.url);
const Motion = require("../../quickshell/sparrow/lib/pill-motion.js");
const State = require("../../quickshell/sparrow/lib/pill-state.js");
const goals = [
    { mode: "rest", w: 82, h: 31, r: 18 },
    { mode: "hover", w: 586, h: 36, r: 18 },
    { mode: "mixer", w: 392, h: 214, r: 16 },
    { mode: "settings", w: 392, h: 465, r: 16 },
    { mode: "launcher", w: 360, h: 332, r: 16 }
];

test("every frame has either face content or the bridge clock", () => {
    for (const timing of [{ morph: 0.42, out: 0.07, in: 0.11 },
        { morph: 0.168, out: 0, in: 0.09 }]) {
        for (const start of goals) for (const goal of goals) {
            let frame = Motion.settled(start);
            for (let i = 0; i < 180; ++i) {
                const prev = frame;
                frame = Motion.step(frame, goal, 1 / 240, timing);
                assert(Math.max(Motion.opacity(frame.reveal),
                    Motion.bridgeOpacity(frame.reveal)) > 0.25);
                if (frame.face === goal.mode && prev.reveal === 0 && frame.reveal > 0)
                    assert(Motion.fits(frame, goal), "the incoming layout has room before appearing");
            }
            assert(Motion.atRest(frame, goal));
        }
    }
});

test("tray hold keeps Peek visible without changing pin or fullscreen priority", () => {
    const held = { trayOpen: true, toastActive: true, held: false, hoverLatch: false };
    assert.equal(State.resolveMode(held), "hover");
    assert(State.keepRevealed(held));
    assert(!State.keepRevealed({ ...held, fullscreen: true }));
    assert.equal(State.resolveMode({ ...held, trayOpen: false }), "toast");
    assert.equal(State.resolveMode({ ...held, surface: "mixer" }), "mixer");
});
