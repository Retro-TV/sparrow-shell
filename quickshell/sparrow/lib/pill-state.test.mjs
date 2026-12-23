import { createRequire } from "node:module";
import assert from "node:assert/strict";
import test from "node:test";
const require = createRequire(import.meta.url);
const S = require("./pill-state.js");

test("priority order", () => {
    const all = { dragActive: true, surface: "link", quickChoosing: true, quickCounting: true,
        osdActive: true, toastActive: true, cardActive: true, held: true, hoverLatch: true };
    const order = [["dragOver", "dragActive"], ["link", "surface"], ["quickChoose", "quickChoosing"],
        ["quickCount", "quickCounting"], ["osd", "osdActive"], ["toast", "toastActive"],
        ["card", "cardActive"]];
    for (const [mode, key] of order) {
        assert.equal(S.resolveMode(all), mode);
        all[key] = false;
    }
    assert.equal(S.resolveMode(all), "hover");
    assert.equal(S.resolveMode({}), "rest");
});

test("interruptions cover a pinned Pill and the pin is restored", () => {
    for (const key of ["osdActive", "toastActive", "cardActive"]) {
        const state = { held: true, [key]: true };
        assert.ok(S.isInterruption(S.resolveMode(state)));
        state[key] = false;
        assert.equal(S.resolveMode(state), "hover");
    }
});

test("hover reveal holds for every transient face, never over fullscreen", () => {
    for (const mode of ["toast", "osd", "card", "quickChoose", "quickCount", "dragOver"])
        assert.equal(S.keepRevealed({ mode }), true, mode);
    for (const key of ["edgeHovered", "hovered", "hoverLatch", "held", "surfaceOpen", "quickChoosing"])
        assert.equal(S.keepRevealed({ mode: "rest", [key]: true }), true, key);
    assert.equal(S.keepRevealed({ mode: "rest" }), false);
    assert.equal(S.keepRevealed({ mode: "toast", held: true, fullscreen: true }), false);
});

test("hover mode parks on Expanded before reveal and after pointer exit", () => {
    const state = { hoverMode: true };
    assert.equal(S.resolveMode(state), "hover");
    assert.equal(S.keepRevealed({ ...state, mode: "hover" }), false);
    assert.equal(S.keepRevealed({ ...state, mode: "hover", edgeHovered: true }), true);
    assert.equal(S.resolveMode({ ...state, osdActive: true }), "osd");
});
