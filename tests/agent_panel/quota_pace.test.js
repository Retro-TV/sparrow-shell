const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const vm = require("node:vm");
const context = {};
vm.runInNewContext(fs.readFileSync(path.join(__dirname, "../../quickshell/sparrow/QuotaPace.js"), "utf8"), context);
const { tone, remainingValue, remainingBand, remainingColor, overPace, warningColor } = context;
for (const seconds of [18000, 604800]) {
    const reset = Date.parse("2026-01-08T03:00:00+03:00");
    const duration = seconds * 1000;
    const sampledAt = reset - duration / 2;
    const report = { status: "available", forecastAt: new Date(sampledAt).toISOString(),
        fetchedAt: new Date(sampledAt).toISOString() };
    const window = { resetsAt: "2026-01-07T19:00:00-05:00", durationSeconds: seconds };
    for (const [used, expected] of [[44.99, "onTrack"], [45, "warning"], [50, "warning"],
        [50.01, "danger"], [100, "danger"], [null, "unknown"]]) {
        assert.equal(tone({ ...window, paceUsedPct: used }, report, sampledAt + 10000), expected);
    }
    for (const [used, expected] of [[0, false], [44.99, false], [45, false], [50, false], [50.01, true], [100, true], [null, false]]) {
        const sample = { ...window, paceUsedPct: used };
        assert.equal(overPace(sample, report, sampledAt), expected);
        assert.equal(remainingValue(sample, report, sampledAt), used === null ? -1 : 100 - used);
    }
    const observed = { ...window, paceUsedPct: 20 };
    assert.equal(tone(observed, report, reset), "unknown");
    assert.equal(tone(observed, { ...report, status: "stale" }, sampledAt), "unknown");
    assert.equal(tone(observed, { ...report, status: "error", lastKnown: true }, sampledAt), "onTrack");
    assert.equal(tone(observed, { ...report, status: "error", lastKnown: true }, sampledAt + 900001), "unknown");
    assert.equal(tone(observed, { ...report, forecastAt: "" }, sampledAt), "unknown");
    assert.equal(tone(observed, report, sampledAt + 906000), "unknown");
    assert.equal(tone({ ...observed, runsOutAt: new Date(reset - 1000).toISOString() },
        report, sampledAt + 10000), "danger");
    assert.equal(overPace({ ...observed, runsOutAt: new Date(reset - 1000).toISOString() }, report, sampledAt), true);
    assert.equal(overPace({ ...observed, runsOutAt: new Date(reset).toISOString() }, report, sampledAt), false);
    assert.equal(overPace({ ...observed, paceUsedPct: 100, durationSeconds: null }, report, sampledAt), false);
    assert.equal(overPace({ ...observed, paceUsedPct: 99 }, { ...report, status: "error", lastKnown: true }, sampledAt), false);
    assert.equal(remainingValue(observed, { ...report, status: "error", lastKnown: true }, sampledAt), 80);
    assert.equal(remainingValue(observed, report, sampledAt + 900001), -1);
    assert.equal(overPace({ ...observed, paceUsedPct: 99 }, report, sampledAt + 900001), false);
    const minimum = Math.max(60000, Math.min(0.01 * duration, 3600000));
    const tooEarly = reset - duration + minimum - 1;
    const iso = new Date(tooEarly).toISOString();
    assert.equal(tone(observed, { status: "available", fetchedAt: iso, forecastAt: iso }, tooEarly), "unknown");
    const untouched = { ...window, paceUsedPct: 0 };
    assert.equal(tone(untouched, { status: "available", fetchedAt: iso, forecastAt: iso }, tooEarly), "onTrack");
    assert.equal(tone({ paceUsedPct: 0 }, { ...report, forecastAt: "" }, sampledAt), "onTrack");
    assert.equal(tone({ paceUsedPct: null }, { ...report, forecastAt: "" }, sampledAt), "unknown");
    assert.equal(tone(untouched, report, sampledAt + 900001), "unknown");
    assert.equal(tone(untouched, report, reset), "unknown");
    assert.equal(tone(untouched, { ...report, fetchedAt: "" }, sampledAt), "unknown");
    assert.equal(tone(untouched, { ...report, fetchedAt: new Date(sampledAt + 1).toISOString() }, sampledAt), "unknown");
    assert.equal(overPace(untouched, { status: "available", fetchedAt: iso, forecastAt: iso }, tooEarly), false);
    assert.equal(overPace({ ...untouched, paceUsedPct: 99 }, { status: "available", fetchedAt: iso, forecastAt: iso }, tooEarly), false);
    assert.equal(remainingValue({ paceUsedPct: 0 }, { ...report, forecastAt: "" }, sampledAt), 100);
    assert.equal(remainingValue(untouched, report, reset), -1);
}
console.log("Quota pace fixtures passed for short and weekly windows");
function luminance(hex) {
    const channels = hex.slice(1).match(/../g).map(s => parseInt(s, 16) / 255)
        .map(n => n <= 0.04045 ? n / 12.92 : ((n + 0.055) / 1.055) ** 2.4);
    return channels[0] * 0.2126 + channels[1] * 0.7152 + channels[2] * 0.0722;
}
for (const [value, band] of [[100, "green"], [65, "green"], [64.999, "yellow"], [35, "yellow"],
    [34.999, "orange"], [15, "orange"], [14.999, "red"], [0, "red"], [-1, "unknown"],
    [NaN, "unknown"], [101, "unknown"]]) {
    assert.equal(remainingBand(value), band);
}
for (const [mode, background] of [[true, "#e5e5e5"], [false, "#202020"]]) {
    for (const color of ["green", "yellow", "orange"].map(band => remainingColor(band, mode, "#777777", "#a00000")).concat([warningColor(mode)])) {
        const a = luminance(color), b = luminance(background);
        assert.ok((Math.max(a, b) + 0.05) / (Math.min(a, b) + 0.05) >= 4.5);
    }
}
assert.equal(remainingColor("red", true, "#777777", "#a00000"), "#a00000");
assert.equal(remainingColor("unknown", true, "#777777", "#a00000"), "#777777");
