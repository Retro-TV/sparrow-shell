import { createRequire } from "node:module";
import assert from "node:assert/strict";
import test from "node:test";
const require = createRequire(import.meta.url);
const R = require("./notif-route.js");

const out = (name, number, extra = {}) => ({ name, number, presentable: true, busy: false, ...extra });
const three = [out("DP-3", 2), out("DP-2", 1), out("HDMI-A-1", 3)];
const popup = (id, critical = false) => ({ id, critical, output: "" });

test("focused output, then lowest number, then nothing", () => {
    assert.equal(R.route(three, "DP-3"), "DP-3");
    assert.equal(R.route([out("DP-3", 2, { presentable: false }), ...three.slice(1)], "DP-3"), "DP-2");
    assert.equal(R.route([out("A", 0), out("B", 5)], ""), "B");
    assert.equal(R.route([out("A", 1, { presentable: false }), out("B", 2, { busy: true })], "A"), "");
    assert.equal(R.route([], "A"), "");
});

test("focus change never moves a toast; unplug and fullscreen do", () => {
    const list = R.enqueue([], popup(1), three, "DP-3");
    assert.equal(list[0].output, "DP-3");
    assert.equal(R.retarget(list, three, "HDMI-A-1"), list);
    assert.equal(R.retarget(list, three.slice(1), "HDMI-A-1")[0].output, "HDMI-A-1");
    const none = three.map(o => ({ ...o, presentable: false }));
    const waiting = R.retarget(list, none, "DP-3");
    assert.equal(waiting[0].output, "");
    assert.equal(R.retarget(waiting, three, "DP-2")[0].output, "DP-2");
});

test("a replacement is never a duplicate", () => {
    let list = R.enqueue([], popup(1), three, "DP-3");
    list = R.enqueue(list, popup(2), three, "DP-3");
    list = R.enqueue(list, popup(1), three, "HDMI-A-1");
    assert.deepEqual(list.map(p => [p.id, p.output]), [[2, "DP-3"], [1, "DP-3"]]);
});

test("stack cap keeps critical alerts and shows them first", () => {
    let list = R.enqueue([], popup(1, true), three, "DP-3");
    for (let id = 2; id <= 6; id++)
        list = R.enqueue(list, popup(id), three, "DP-3");
    assert.deepEqual(list.map(p => p.id), [1, 5, 6]);
    assert.equal(R.popupFor(list, "DP-3").id, 1);
    assert.equal(R.popupFor(list, "DP-2"), null);
    assert.equal(R.popupFor(list, ""), null);
});

test("missed means never drawn, not waiting, not acknowledged", () => {
    assert.equal(R.isMissed({}, false), true);
    assert.equal(R.isMissed({}, true), false);
    assert.equal(R.isMissed({ presented: true }, false), false);
    assert.equal(R.isMissed({ acknowledged: true }, false), false);
});
