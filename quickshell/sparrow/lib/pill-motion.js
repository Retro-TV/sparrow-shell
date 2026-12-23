/* Pill choreography as one pure, framerate-independent step function.
 *
 * Geometry is a critically damped spring per axis: it never overshoots, and an
 * interrupted morph keeps its velocity instead of restarting. Content has one
 * opacity, `reveal`, that belongs to one face at a time. A new mode first fades
 * the shown face out, then swaps to whatever mode is current at that moment.
 * Two faces can therefore never be visible together, and nothing is queued. */

var HOLD = 0.055;          // a shrinking axis waits while the old face fades
var FIT_MIN = 0.72;        // incoming content waits for this much of its frame
var FIT_MAX_W = 1.6;
var FIT_MAX_H = 3;
var MAX_DT = 1 / 30;       // a hitch slows the morph instead of skipping it
var AXES = ["w", "h", "r"];

function settled(goal) {
    return { w: goal.w, h: goal.h, r: goal.r, vw: 0, vh: 0, vr: 0,
        hold: 0, face: goal.mode, mode: goal.mode, reveal: 1 };
}

function fits(st, goal) {
    return st.w >= goal.w * FIT_MIN && st.h >= goal.h * FIT_MIN
        && st.w <= goal.w * FIT_MAX_W && st.h <= goal.h * FIT_MAX_H;
}

/* Exact solution of x'' = w^2 (goal - x) - 2 w x' over dt. */
function spring(x, v, goal, omega, dt) {
    var d = x - goal;
    var c = v + omega * d;
    var e = Math.exp(-omega * dt);
    return { x: goal + (d + c * dt) * e, v: (v - omega * c * dt) * e };
}

/* timing: { morph, out, in } in seconds. `morph` is the time to full rest. */
function step(st, goal, dt, timing) {
    dt = Math.max(0, Math.min(MAX_DT, dt));
    var n = Object.assign({}, st);

    if (goal.mode !== n.mode) {
        n.mode = goal.mode;
        n.hold = n.face !== goal.mode && n.reveal > 0.4 && timing.out > 0 ? HOLD : 0;
    }

    var omega = 10 / Math.max(0.01, timing.morph);
    var held = Math.min(dt, n.hold);
    n.hold -= held;
    AXES.forEach(function (axis) {
        var key = "v" + axis;
        var still = goal[axis] < n[axis];
        var next = spring(n[axis], n[key], goal[axis], omega, still ? dt - held : dt);
        var done = Math.abs(next.x - goal[axis]) < 0.25 && Math.abs(next.v) < 8;
        n[axis] = done ? goal[axis] : next.x;
        n[key] = done ? 0 : next.v;
    });

    if (n.face !== goal.mode) {
        n.reveal = timing.out > 0 ? Math.max(0, n.reveal - dt / timing.out) : 0;
        if (n.reveal === 0)
            n.face = goal.mode;
    } else if (n.reveal < 1 && (n.reveal > 0 || fits(n, goal))) {
        n.reveal = timing["in"] > 0 ? Math.min(1, n.reveal + dt / timing["in"]) : 1;
    }
    return n;
}

function atRest(st, goal) {
    return st.w === goal.w && st.h === goal.h && st.r === goal.r
        && st.face === goal.mode && st.mode === goal.mode && st.reveal === 1;
}

function opacity(reveal) {
    return reveal * reveal * (3 - 2 * reveal);
}

// Only the neutral clock bridges the handoff. Full layouts never overlap.
function bridgeOpacity(reveal) {
    return 1 - opacity(Math.min(1, reveal / 0.53));
}

/* Whole-pixel sizes; even widths keep a centred capsule from jittering. */
function evenUp(value) { return 2 * Math.ceil(value / 2 - 0.001); }

if (typeof module !== "undefined" && module.exports)
    module.exports = { settled, fits, spring, step, atRest, opacity, bridgeOpacity, evenUp, HOLD };
