import { createRequire } from "node:module";
import { readFileSync } from "node:fs";
import assert from "node:assert/strict";
import test from "node:test";
const require = createRequire(import.meta.url);
const C = require("./contrast.js");

// The fallback palette declared in Singletons/Dyn.qml.
const dyn = readFileSync(new URL("../Singletons/Dyn.qml", import.meta.url), "utf8");
const role = name => dyn.match(new RegExp(`property string ${name}: "(#[0-9a-f]{6})"`))[1];

test("reference ratios", () => {
    assert.equal(Math.round(C.ratio("#000000", "#ffffff")), 21);
    assert.equal(C.ratio("#123456", "#123456"), 1);
});

test("text roles clear their floors on the default card", () => {
    const card = [role("surface_container_high"), role("surface_container_low")];
    const muted = C.pick([role("outline"), role("on_surface_variant"), role("on_surface")], card, 4.5);
    assert.ok(C.worst(muted, card) >= 4.5);
    assert.ok(C.worst(role("on_surface_variant"), card) >= 4.5);
    assert.ok(C.worst(role("outline_variant"), card) < 4.5, "outline_variant is decorative only");
    assert.ok(C.ratio(role("on_primary_container"), role("primary_container")) >= 4.5);
});

test("a weak candidate is skipped, the strongest is the fallback", () => {
    assert.equal(C.pick(["#777777", "#000000"], ["#ffffff"], 7), "#000000");
    assert.equal(C.pick(["#eeeeee", "#999999"], ["#ffffff"], 21), "#999999");
});
