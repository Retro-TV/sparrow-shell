import test from "node:test";
import assert from "node:assert";
import { createRequire } from "node:module";

const require = createRequire(import.meta.url);
const Timer = require("./timer-parse.js");
const Settings = require("./settings-index.js");
const Modes = require("./launcher-modes.js");

test("timer queries need a unit or the word timer", () => {
    assert.deepStrictEqual(Timer.parse("10m tea"), { ms: 600000, label: "tea" });
    assert.deepStrictEqual(Timer.parse("1h30m"), { ms: 5400000, label: "" });
    assert.deepStrictEqual(Timer.parse("timer 5 eggs"), { ms: 300000, label: "eggs" });
    for (const q of ["10", "7zip", "3mf", "5 meters", "firefox", "25h", "0m", "1m 2m", "2+2"])
        assert.strictEqual(Timer.parse(q), null, q);
    assert.strictEqual(Timer.format(600000), "10:00");
    assert.strictEqual(Timer.format(3901000), "1:05:01");
});

test("settings search is capability gated and word anchored", () => {
    const ids = (q, caps) => Settings.search(q, caps).map(e => e.id);
    assert.ok(ids("night", {}).includes("display"));
    assert.ok(!ids("night", {}).includes("nightlight"));
    assert.ok(ids("night", { nightLight: true }).includes("nightlight"));
    assert.deepStrictEqual(ids("ight", {}), []);
});

test("modes order windows, prefix apps, settings, other apps", () => {
    assert.deepStrictEqual(Modes.parseMode("w fire"), { mode: "windows", term: "fire" });
    assert.deepStrictEqual(Modes.parseMode("x", "settings"), { mode: "settings", term: "x" });
    const apps = [{ id: "a", name: "Other Di" }, { id: "d", name: "Discord" }];
    const windows = [1, 2, 3, 4].map(id => ({ id, title: "di " + id }));
    const rows = Modes.build({ mode: "all", term: "di", apps, windows,
        settings: Settings.search("di", {}) });
    assert.strictEqual(rows[0].kind, "window");
    assert.strictEqual(rows[3].key, "app:d");
    assert.strictEqual(rows[4].kind, "setting");
    assert.strictEqual(rows.at(-1).key, "app:a");
    assert.deepStrictEqual(Modes.build({ mode: "all", term: "", apps, windows, settings: [] })
        .map(r => r.kind), ["app", "app"]);
});

test("duplicate app subtitles are dropped", () => {
    assert.strictEqual(Modes.appSubtitle({ name: "Files", genericName: "files", categories: "Utility;" }), "Tool");
    assert.strictEqual(Modes.appSubtitle({ name: "Zen", genericName: "Web Browser" }), "Web Browser");
});
