import { createRequire } from "node:module";
import assert from "node:assert/strict";
import test from "node:test";

const { read, resolve, set, reset } = createRequire(import.meta.url)("./pill-modules.js");

test("heritage defaults, allowlist and boolean validation", () => {
    const defaults = resolve(null, null, "expanded");
    assert.equal(defaults.tray, true);
    assert.equal(defaults.paseo, true);
    assert.equal(defaults.dnd, false);
    assert.deepEqual(resolve({ expanded: { settings: false, clock: false,
        workspaces: false, tray: "false", weather: 0, recording: false } }, null, "expanded"), defaults);
    assert.deepEqual(resolve(null, null, "rest"), {
        weather: false, battery: false, paseo: true, dnd: false, awake: false
    });
    for (const raw of [null, [], "bad", { typo: true }, { tray: 1 }])
        assert.equal(read({ expanded: raw }, "expanded"), null);
});

test("output takes a sparse snapshot of one face and survives shared edits", () => {
    const shared = { expanded: { tray: false }, rest: { weather: true } };
    const output = set(shared, null, true, "expanded", "mixer", false);
    assert.deepEqual(output, { expanded: { tray: false, mixer: false } });
    assert.deepEqual(shared, { expanded: { tray: false }, rest: { weather: true } });
    const updated = set(shared, null, false, "expanded", "tray", true);
    assert.equal(resolve(updated, output, "expanded").tray, false);
    assert.equal(resolve(updated, null, "expanded").tray, true);
    assert.equal(resolve(updated, output, "rest").weather, true);
    const both = set(updated, output, true, "rest", "battery", true);
    assert.deepEqual(reset(both, "expanded"), { rest: { weather: true, battery: true } });
    assert.equal(reset(output, "expanded"), null);
});

test("explicit heritage still overrides and resets to inheritance", () => {
    const shared = { expanded: { tray: false } };
    const output = set(shared, null, true, "expanded", "tray", true);
    assert.deepEqual(output, { expanded: {} });
    assert.equal(resolve(shared, output, "expanded").tray, true);
    assert.equal(resolve(shared, reset(output, "expanded"), "expanded").tray, false);
    assert.equal(resolve(shared, { expanded: { tray: 0 } }, "expanded").tray, false);
    assert.equal(set(shared, output, true, "expanded", "clock", false), output);
    assert.equal(set(shared, output, true, "expanded", "tray", 0), output);
});
