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

test("modes order app name matches before windows, settings and other apps", () => {
    assert.deepStrictEqual(Modes.parseMode("w fire"), { mode: "windows", term: "fire" });
    assert.deepStrictEqual(Modes.parseMode("x", "settings"), { mode: "settings", term: "x" });
    const apps = [{ id: "a", name: "Other Di" }, { id: "d", name: "Discord" }];
    const windows = [1, 2, 3, 4].map(id => ({ id, title: "di " + id }));
    const rows = Modes.build({ mode: "all", term: "di", apps, windows,
        settings: Settings.search("di", {}) });
    assert.strictEqual(rows[0].key, "app:d");
    assert.strictEqual(rows[1].key, "app:a");
    assert.strictEqual(rows[2].kind, "window");
    assert.strictEqual(rows.at(-1).kind, "setting");
    assert.deepStrictEqual(Modes.build({ mode: "all", term: "", apps, windows, settings: [] })
        .map(r => r.kind), ["app", "app"]);
});

test("tv sett: installed app first, then the window and settings rows", () => {
    const apps = [{ id: "sparrow-tv-settings", name: "Sparrow TV Settings" }];
    const windows = [{ id: 7, title: "TV | compact settings", app_id: "paseo" }];
    const settings = Settings.search("tv sett", {});
    const rows = Modes.build({ mode: "all", term: "tv sett", apps, windows, settings });
    assert.deepStrictEqual(rows.slice(0, 2).map(r => r.key), ["app:sparrow-tv-settings", "window:7"]);
});

test("app matches do not hide a shorter query's window; word match needs every word", () => {
    const apps = [{ id: "n", name: "Notes" }, { id: "s", name: "Sparrow TV Settings" }];
    const windows = [{ id: 1, title: "tv page", app_id: "browser" }];
    const rows = Modes.build({ mode: "all", term: "tv", apps, windows, settings: [] });
    assert.deepStrictEqual(rows.map(r => r.key), ["app:s", "window:1", "app:n"]);
    // Word matching is on every word of the name, so one of two words is not a match.
    const none = Modes.build({ mode: "all", term: "tv sett", apps: [], windows: [], settings: [] });
    assert.deepStrictEqual(none, []);
});

test("dedicated tabs keep their own lists and order", () => {
    const apps = [{ id: "d", name: "Discord" }];
    const windows = [{ id: 1, title: "discord chat" }];
    const settings = Settings.search("night", { nightLight: true });
    assert.deepStrictEqual(Modes.build({ mode: "windows", term: "disc", apps, windows, settings })
        .map(r => r.key), ["window:1"]);
    assert.ok(Modes.build({ mode: "settings", term: "night", apps, windows, settings })
        .every(r => r.kind === "setting"));
});

test("duplicate app subtitles are dropped", () => {
    assert.strictEqual(Modes.appSubtitle({ name: "Files", genericName: "files", categories: "Utility;" }), "Tool");
    assert.strictEqual(Modes.appSubtitle({ name: "Zen", genericName: "Web Browser" }), "Web Browser");
});
