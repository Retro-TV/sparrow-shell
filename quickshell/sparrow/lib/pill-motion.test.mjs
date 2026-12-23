import assert from "node:assert";
import { createRequire } from "node:module";
const M = createRequire(import.meta.url)("./pill-motion.js");

const T = { morph: 0.42, out: 0.07, in: 0.14 };
const REDUCED = { morph: 0.168, out: 0, in: 0.06 };
const G = {
    rest: { mode: "rest", w: 160, h: 38, r: 18 },
    hover: { mode: "hover", w: 520, h: 58, r: 18 },
    launcher: { mode: "launcher", w: 360, h: 332, r: 22 },
    settings: { mode: "settings", w: 392, h: 470, r: 22 },
    toast: { mode: "toast", w: 342, h: 80, r: 22 }
};
function run(st, goal, seconds, hz = 240, timing = T, each = () => {}) {
    const n = Math.round(seconds * hz);
    for (let i = 1; i <= n; i++) { const p = st; st = M.step(st, goal, 1 / hz, timing); each(st, p, i / hz); }
    return st;
}
let tests = 0;
const test = (name, fn) => { fn(); tests++; console.log("ok " + name); };

test("same result at 60, 144 and 240 Hz", () => {
    const at = [60, 144, 240].map(hz => run(M.settled(G.rest), G.settings, 0.25, hz));
    for (const k of ["w", "h"]) assert(Math.abs(at[0][k] - at[2][k]) < 1.5, k);
});
test("every pair settles, monotonic, no overshoot, never two faces", () => {
    for (const a of Object.values(G)) for (const b of Object.values(G)) {
        const end = run(M.settled(a), b, 0.7, 240, T, (s, p) => {
            for (const k of ["w", "h"]) {
                assert(s[k] >= Math.min(a[k], b[k]) - 1e-6 && s[k] <= Math.max(a[k], b[k]) + 1e-6);
                assert((s[k] - p[k]) * Math.sign(b[k] - a[k]) >= -1e-6);
            }
            if (s.face !== p.face) assert.equal(s.reveal, 0, "swap only while invisible");
        });
        assert(M.atRest(end, b), a.mode + ">" + b.mode);
    }
});
test("close: old content is gone before the capsule cuts into it", () => {
    run(M.settled(G.settings), G.rest, 0.5, 240, T, (s) => {
        if (s.face === "settings") assert(M.opacity(s.reveal) < 0.2 || s.h > 0.97 * 470, `${s.h} ${s.reveal}`);
    });
});
test("open: content starts inside a mostly grown capsule, visible quickly", () => {
    let start = 0, full = 0;
    run(M.settled(G.rest), G.launcher, 0.6, 240, T, (s, p, t) => {
        if (s.face === "launcher" && s.reveal > 0 && !start) { start = t; assert(s.h >= 0.7 * 332); }
        if (s.face === "launcher" && s.reveal === 1 && !full) full = t;
    });
    assert(start < 0.13 && full < 0.27, `${start} ${full}`);
});
test("interrupted morph keeps position and velocity", () => {
    const mid = run(M.settled(G.rest), G.settings, 0.08);
    const next = M.step(mid, G.rest, 1 / 240, T);
    assert(next.h > mid.h && next.vh < mid.vh, "reverses smoothly, no jump");
});
test("coming back mid-fade reuses the face", () => {
    const mid = run(M.settled(G.launcher), G.settings, 0.03);
    assert.equal(mid.face, "launcher");
    run(mid, G.launcher, 0.3, 240, T, (s) => assert.equal(s.face, "launcher"));
});
test("rapid switches land on the last request only", () => {
    let st = M.settled(G.rest); const seen = [];
    for (const g of [G.launcher, G.settings, G.toast, G.hover])
        st = run(st, g, 0.015, 240, T, s => seen.push(s.face));
    st = run(st, G.rest, 0.7, 240, T, s => seen.push(s.face));
    assert(M.atRest(st, G.rest));
    assert(seen.every(f => f === "rest"), [...new Set(seen)].join());
});
test("random interaction storm keeps every invariant", () => {
    let seed = 7; const rnd = () => (seed = seed * 16807 % 2147483647) / 2147483647;
    const all = Object.values(G); let st = M.settled(G.rest), goal = G.rest;
    for (let i = 0; i < 40000; i++) {
        if (rnd() < 0.05) goal = all[Math.floor(rnd() * all.length)];
        const p = st; st = M.step(st, goal, rnd() * 0.05, rnd() < 0.5 ? T : REDUCED);
        assert(st.reveal >= 0 && st.reveal <= 1 && Number.isFinite(st.w + st.h + st.vw + st.vh));
        assert(st.w > 100 && st.w < 640 && st.h > 20 && st.h < 560, `${st.w} ${st.h}`);
        if (st.face !== p.face) assert(st.reveal === 0 && st.face === goal.mode);
    }
    assert(M.atRest(run(st, goal, 1), goal));
});
test("reduced motion: instant swap, short settle", () => {
    const one = M.step(M.settled(G.settings), G.rest, 1 / 60, REDUCED);
    assert(one.face === "rest" && one.reveal === 0 && one.hold === 0);
    assert(M.atRest(run(M.settled(G.settings), G.rest, 0.26, 60, REDUCED), G.rest));
});
test("a stalled frame does not skip the morph", () =>
    assert(M.step(M.settled(G.rest), G.settings, 2, T).h < 200));
console.log(tests + " motion tests passed");
