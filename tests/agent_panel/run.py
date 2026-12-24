#!/usr/bin/env python3
"""The real AgentSurface offscreen with fixture desktop entries and states.

Usage: run.py [directory-for-screenshots]
Temporary HOME/XDG and private D-Bus; fixture apps only write a log line.
Set SPARROW_PREVIEW_PALETTE=palette.json to render with a particular palette.
"""
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

REPO = Path(__file__).resolve().parents[2]

FAKE = r'''
import json, os, sys, time
args = sys.argv[1:]
if args[0] not in ("open", "review", "respond"):
    time.sleep(60)
base = os.environ["CONTROL"]
with open(base + ".log", "a") as log:
    log.write(json.dumps(args) + "\n")
reply = json.load(open(base))[args[0]]
if args[0] == "review" and "--request" in args:
    reply = reply.get("by", {}).get(args[args.index("--request") + 1], reply)
time.sleep(reply.pop("delay", 0))
reply.pop("by", None)
print(json.dumps(reply))
'''

QML = r"""
import QtQuick
import QtQuick.Window
import QtTest
import Quickshell
import Quickshell.Io
import "Singletons"

ShellRoot {
    id: test
    settings.watchFiles: false
    property int failures: 0
    property int closes: 0
    readonly property string shots: Quickshell.env("SHOTS")

    function check(ok, message) {
        console.log((ok ? "CHECK ok " : "CHECK NOT OK ") + message);
    }
    function find(item, name) {
        if (item.objectName === name)
            return item;
        for (let i = 0; i < item.children.length; i++) {
            const found = find(item.children[i], name);
            if (found)
                return found;
        }
        return null;
    }
    function text(name) { const item = find(panel, name); return item.visible ? item.text : ""; }
    function header() {
        return [text("headline"), text("runningScope"), text("waiting"), text("unknown")].join("|");
    }
    function job(i) {
        const j = find(panel, "job" + i);
        if (!j)
            return "";
        return ["model", "role", "where"].map(n => find(j, n + i)).filter(x => x.visible && x.width > 0).map(x => x.text).join(" ");
    }
    function ledger() {
        if (!find(panel, "ledger").visible)
            return "hidden";
        let rows = [];
        for (let i = 0; find(panel, "job" + i); i++)
            rows.push(job(i));
        const more = find(panel, "more");
        return rows.concat([more.visible ? more.text : "", text("note"), text("noDetails")]).join("|");
    }
    /** Model, role and place never overlap, and the model stays readable. */
    function fits() {
        for (let i = 0; find(panel, "job" + i); i++) {
            const j = find(panel, "job" + i);
            const model = find(j, "model" + i), role = find(j, "role" + i), where = find(j, "where" + i);
            const end = role.visible ? role.x + role.width : model.x + model.width;
            if (model.width < 55 * panel.s && model.truncated || end > where.x - 4
                    || where.x + where.width > j.width + 0.5 || role.visible && role.x < model.x + model.width)
                return false;
        }
        return true;
    }
    function click(name) {
        const item = find(panel, name);
        events.mouseClick(item, item.width / 2, item.height / 2, Qt.LeftButton, Qt.NoModifier, -1);
    }
    function state(running, waiting, unknown, jobs, omitted, detailsPartial, extra) {
        const now = new Date().toISOString();
        const payload = Object.assign({ available: true, ok: true, detail: true, running: running, waiting: waiting,
            unknown: unknown, localRunning: Math.min(1, running), remoteRunning: Math.max(0, running - 1),
            remoteHosts: 1, activityJobs: jobs, activityJobsOmitted: omitted || 0,
            activityDetailsPartial: !!detailsPartial, usage: [
            { source: "Codex", status: "available", fetchedAt: now, windows: [{ label: "5-hour", usedPct: 0 }, { label: "Weekly", usedPct: 38 }] },
            { source: "Claude", status: "available", fetchedAt: now, windows: [{ label: "Session", usedPct: 93 }, { label: "Weekly", usedPct: 5 }] },
            { source: "Antigravity", status: "available", fetchedAt: new Date(Date.now() - 7200000).toISOString(), windows: [{ label: "Gemini · 5h", usedPct: 1 }, { label: "Gemini · Weekly", usedPct: 19 }] }]
        }, extra || {});
        PaseoStatus.applyPayload(JSON.stringify(payload));
    }
    function j(model, role, origin, status, id) {
        const n = id || model;
        return { model: model, role: role, origin: origin || "local", state: status || "running",
            target: { serverId: "srv-" + (origin || "local"), agentId: "agent-" + n } };
    }
    function request(id, extra) {
        return Object.assign({ ok: true, requestId: id, fingerprint: "fp-" + id, tool: "run_command",
            detail: "pytest tests/device_health_paseo/\ncwd: ~/sparrow-shell", canAccept: true, canDeny: true,
            reason: "", moreRequests: 0 }, extra || {});
    }
    function reply(review, respond, open) {
        control.setText(JSON.stringify({ review: review, respond: respond || { ok: true }, open: open || { ok: true } }));
    }
    function calls() {
        log.reload();
        log.waitForJob();
        return log.text().split("\n").filter(x => x).map(x => JSON.parse(x).join(" "));
    }
    function sent(kind) { return calls().filter(c => c.startsWith(kind + " ")); }
    function on(name) { const item = find(panel, name); return item.visible && item.enabled; }
    function show(name) { return find(panel, name).visible; }
    FileView { id: control; path: Quickshell.env("CONTROL"); blockWrites: true; printErrors: false }
    FileView { id: log; path: Quickshell.env("CONTROL") + ".log"; blockLoading: true; printErrors: false }
    property int before: 0
    property var reviewSteps: {
        const one = [j("Opus 4.6", "fix", "remote", "waiting", "a")];
        const two = [j("Opus 4.6", "fix", "local", "running", "r"), j("Sonnet 5.6", "docs", "remote", "waiting", "b"),
            j("Haiku 4.5", "plan", "local", "waiting", "c")];
        const poll = jobs => state(1, jobs.filter(x => x.state === "waiting").length, 0, jobs);
        const long = Array.from({ length: 30 }, (_, i) => "line " + i + " of the full command").join("\n");
        return [
            () => { panel.open = true; },
            () => { reply(request("q1", { delay: 0 })); poll(two); },
            () => {
                const row = find(panel, "job0");
                before = test.closes;
                events.mouseClick(row, row.width / 2, row.height / 2, Qt.LeftButton, Qt.NoModifier, -1);
            },
            () => {},
            () => {
                check(sent("open").join() === "open --server srv-local --agent agent-r", "local exact open: " + sent("open").join());
                check(test.closes === before + 1, "confirmed open closes");
                reply(request("q1"), null, { ok: false });
                find(panel, "job0").forceActiveFocus();
                events.keyClick(Qt.Key_Return, Qt.NoModifier, -1);
            },
            () => {},
            () => {
                check(test.closes === before + 1 && text("note") === "Couldn't open chat", "failed open stays: " + text("note"));
                click("job1");
            },
            () => { check(show("review") && !show("jobList"), "review replaces only the ledger"); },
            () => {},
            () => {
                check(sent("review")[0] === "review --server srv-remote --agent agent-b", "remote exact review: " + sent("review")[0]);
                check(text("tool") === "Sonnet 5.6 · run_command" && text("position") === "1 of 2 · Remote", "header: " + text("position"));
                check(on("accept") && on("deny") && show("next") && !show("openChat"), "both capabilities");
                sized([0, 0], "review");
                shot("review-two");
            },
            () => {
                reply(request("q2", { canDeny: false, detail: "edit AgentSurface.qml", reason: "Deny needs Paseo" }));
                click("next");
            },
            () => {},
            () => {},
            () => {
                check(sent("review").slice(-1)[0] === "review --server srv-local --agent agent-c", "next goes to the other job");
                check(on("accept") && !show("deny") && text("status") === "Deny needs Paseo", "only supported action");
                // The shape the adapter sends today: no detail, no direct actions, a reason code.
                reply(request("q3", { canAccept: false, canDeny: false, detail: "", tool: "Permission request",
                    reason: "review_in_paseo" }));
                click("back");
                check(show("jobList") && !show("review"), "back returns to ledger");
                poll(one);
            },
            () => click("job0"),
            () => {},
            () => {
                check(!show("accept") && !show("deny") && on("openChat") && text("status") === "Review this request in Paseo"
                    && !show("next"), "unsupported: " + text("status"));
                shot("review-unsupported");
            },
            () => {
                reply(request("q4", { detail: "rm ‮exe.txt" }));
                click("back");
                click("job0");
            },
            () => {},
            () => {
                check(!show("accept") && !show("deny") && text("status").startsWith("Hidden characters"), "bidi text blocks direct actions");
                reply(request("q5", { detail: long }));
                click("back");
                click("job0");
            },
            () => {},
            () => {},
            () => {
                const view = find(panel, "detail");
                check(view.interactive && view.height === Math.round(96 * panel.s) && find(panel, "detailText").text === long
                    && !find(panel, "detailText").truncated, "whole action, bounded and scrollable");
                check(!on("accept") && !on("deny") && text("status") === "Scroll to the end to decide", "unread disables");
                click("accept");
                check(sent("respond").length === 0, "disabled click sends nothing");
                shot("review-long");
            },
            () => {
                const view = find(panel, "detail");
                view.forceActiveFocus();
                for (let i = 0; i < 20; i++)
                    events.keyClick(Qt.Key_Down, Qt.NoModifier, -1);
                check(on("accept") && on("deny"), "enabled after reading to the end");
                reply(request("q5", { detail: long }), { ok: true, delay: 1.2 });
                events.mouseClick(find(panel, "accept"), 10, 10, Qt.LeftButton, Qt.NoModifier, -1);
                events.mouseClick(find(panel, "accept"), 10, 10, Qt.LeftButton, Qt.NoModifier, -1);
                check(!on("accept") && !on("deny") && text("status") === "Sending…" && !PaseoStatus.respond("deny"),
                    "in flight is disabled");
            },
            () => {},
            () => {},
            () => {},
            () => {
                check(sent("respond").join() === "respond --server srv-remote --agent agent-a --request q5 --fingerprint fp-q5 --decision accept",
                    "exactly one scoped response: " + sent("respond").join());
                check(!show("review") && show("jobList"), "confirmed returns to ledger");
                reply(request("q6"), { ok: false });
                click("job0");
            },
            () => {},
            () => {},
            () => click("deny"),
            () => {},
            () => {
                check(sent("respond").length === 2 && sent("respond")[1].endsWith("--decision deny"), "deny sent once");
                check(text("status").startsWith("Outcome unconfirmed") && !show("accept") && !show("deny") && on("openChat"),
                    "unconfirmed offers no retry: " + text("status"));
                shot("review-unconfirmed");
            },
            () => {
                reply(request("q7"));
                click("back");
                click("job0");
            },
            () => {},
            () => {},
            () => {
                reply(request("q8"));
                poll(one);
            },
            () => {},
            () => {
                check(text("status") === "Request changed or expired" && !show("accept") && !show("deny"), "new request drops actions: " + text("status"));
                click("back");
                reply(request("q9", { delay: 1 }));
                click("job0");
                click("back");
            },
            () => {},
            () => {},
            () => {
                check(!show("review") && PaseoStatus.review === null, "stale reply is ignored");
                reply(request("q10"));
                click("job0");
            },
            () => {},
            () => {
                poll([j("Opus 4.6", "fix", "remote", "running", "a")]);
                check(PaseoStatus.review === null, "no longer waiting ends review");
                poll(one);
                click("job0");
            },
            () => {},
            () => {
                PaseoStatus.locked = true;
                check(PaseoStatus.review === null && !show("review") && !PaseoStatus.respond("accept"), "lock hides and blocks review");
                PaseoStatus.locked = false;
                poll(one);
                check(!show("review"), "no review after unlock");
                click("job0");
            },
            () => {},
            () => {
                state(1, 1, 0, one, 0, false, { ok: false });
                check(PaseoStatus.review === null, "disconnect ends review");
                poll(one);
                click("job0");
            },
            () => {},
            () => {
                panel.open = false;
                check(PaseoStatus.review === null, "close ends review");
                check(sent("respond").length === 2, "nothing sent on its own");
            }
        ];
    }
    function many(n) {
        return Array.from({ length: n }, (_, i) => j("Model " + (i + 1), "job", i % 2 ? "remote" : "local"));
    }
    function sized(height, label) {
        const want = panel.s === 1 ? [280, height[0]] : [350, height[1]];
        if (height[0] === 0) {
            console.log("SIZE " + label + " " + frame.width + "x" + frame.height);
            return;
        }
        check(frame.width === want[0] && Math.abs(frame.height - want[1]) <= 1,
            label + " size " + frame.width + "x" + frame.height);
    }
    function shot(name) {
        frame.grabToImage(r => r.saveToFile(test.shots + "/" + name + ".png"));
    }

    Window {
        visible: true; width: 420; height: 460; color: "transparent"
        TestEvent { id: events }
        Rectangle {
            id: frame
            width: panel.implicitWidth; height: panel.implicitHeight + 28 * panel.s
            radius: 22 * panel.s; color: Theme.cardBot; border.color: Theme.hair
            AgentSurface {
                id: panel
                s: Number(Quickshell.env("ZOOM"))
                open: true
                onRequestClose: test.closes++
            }
        }
    }

    readonly property string longModel: "unknown-model-v9-experimental-extra-long"
    property real scrolled: 0
    function quota(provider, kind, value, pace, stale, band, warning) {
        const name = "quota:" + provider + ":" + kind;
        const meter = find(panel, name), mark = find(panel, name + ":warning");
        const track = find(panel, name + ":track"), percent = find(panel, name + ":percent");
        return meter && mark && track && percent && track.width > 0
            && track.x + track.width <= mark.x - 0.5
            && mark.x + mark.width <= percent.x - 0.5 && meter.value === value && meter.pace === pace && meter.stale === stale
            && meter.band === band && meter.overPace === warning && mark.visible === warning;
    }
    function quotaColors(stale) {
        return quota("GPT", "short", 96, "onTrack", stale, "green", false)
            && quota("GPT", "week", 56, "onTrack", stale, "yellow", false)
            && quota("Claude", "short", 100, "onTrack", stale, "green", false)
            && quota("Claude", "week", 88, "onTrack", stale, "green", false)
            && quota("Gemini", "short", 100, "onTrack", stale, "green", false)
            && quota("Gemini", "week", 78, "danger", stale, "green", !stale);
    }
    property var quotaSteps: [
        () => {
            PaseoStatus.enabled = true;
            const sample = Date.now();
            const date = new Date(sample).toISOString();
            function win(label, used, seconds, elapsedFraction) {
                return { label: label, usedPct: used, paceUsedPct: used,
                    durationSeconds: seconds,
                    resetsAt: new Date(sample + seconds * 1000 * (1 - elapsedFraction)).toISOString() };
            }
            function report(source, windows) {
                return { source: source, status: "available", fetchedAt: date, forecastAt: date, windows: windows };
            }
            state(0, 0, 0, [], 0, false, { usage: [
                report("Codex", [win("5-hour", 4, 18000, 0.1), win("Weekly", 44, 604800, 0.55)]),
                report("Claude", [{label: "Session", usedPct: 0, paceUsedPct: 0}, win("Weekly", 12, 604800, 0.2)]),
                report("Antigravity", [win("Gemini · 5h", 0, 18000, 0), win("Gemini · Weekly", 22, 604800, 0.2)])
            ] });
        },
        () => {
            check(quotaColors(false), "fresh remaining colors, two untouched green windows, Gemini green plus amber pace marker");
            shot("quota-fresh");
            panel.open = false;
        },
        () => {
            check(!PaseoStatus.detailed && PaseoStatus.usage.length === 3, "detail clears while quota is retained");
            panel.open = true;
            check(!panel.ready && quotaColors(false), "reopened cached meters retain color while detail pending");
        },
        () => {
            check(quotaColors(false), "cached meters retain color during pending poll");
            PaseoStatus.applyUsage("");
        },
        () => {
            check(quotaColors(true), "refresh error retains bounded last-known amounts but suppresses warning marker");
            shot("quota-cached");
        },
        () => {
            panel.now = Date.now() + 16 * 60 * 1000;
            check(quota("GPT", "short", 96, "unknown", true, "unknown", false)
                && quota("Claude", "short", 100, "unknown", true, "unknown", false)
                && quota("Gemini", "week", 78, "unknown", true, "unknown", false), "old sample becomes neutral with age and no warning");
            panel.now = Date.now();
            PaseoStatus.locked = true;
            check(quota("GPT", "short", -1, "unknown", false, "unknown", false), "lock hides cached quotas");
            PaseoStatus.locked = false;
        },
        () => {
            const sample = new Date().toISOString();
            function win(label, remaining) {
                return { label: label, usedPct: 100 - remaining, paceUsedPct: 100 - remaining };
            }
            function report(source, windows) {
                return { source: source, status: "available", fetchedAt: sample, windows: windows };
            }
            state(0, 0, 0, [], 0, false, { usage: [
                report("Codex", [win("5-hour", 65), win("Weekly", 35)]),
                report("Claude", [win("Session", 15), win("Weekly", 14)]),
                report("Antigravity", [win("Gemini · 5h", 64), win("Gemini · Weekly", 34)])
            ] });
        },
        () => {
            check(quota("GPT", "short", 65, "unknown", false, "green", false)
                && quota("GPT", "week", 35, "unknown", false, "yellow", false)
                && quota("Claude", "short", 15, "unknown", false, "orange", false)
                && quota("Claude", "week", 14, "unknown", false, "red", false)
                && quota("Gemini", "short", 64, "unknown", false, "yellow", false)
                && quota("Gemini", "week", 34, "unknown", false, "orange", false),
                "remaining thresholds independent of unknown pace");
            shot("quota-thresholds");
        }
    ]
    property var steps: [
        () => {
            PaseoStatus.enabled = true;
            state(0, 0, 0, []);
        },
        () => {
            sized([152, 191], "idle");
            check(ledger() === "hidden", "idle has no ledger: " + ledger());
            const gpt = find(panel, "appLink:GPT"), gemini = find(panel, "appLink:Gemini");
            check(gpt.installed && find(panel, "appLink:Claude").installed && !gemini.installed, "exact ids only; decoys ignored");
            check(gpt.activeFocusOnTab && !gemini.activeFocusOnTab, "missing app is static");
            gemini.activate();
            check(test.closes === 0, "missing app does nothing");
            shot("0-idle");
        },
        () => state(1, 0, 0, [j("Opus 4.6", "review")]),
        () => {
            sized([0, 0], "one");
            check(header() === "1 running|1 local · 0 remote||", "header: " + header());
            check(ledger() === "Opus 4.6 review Local|||" && fits(), "one job: " + ledger());
            shot("1-job");
        },
        () => state(2, 1, 1, [j("Opus 4.6", "fix"), j("GPT-5.6 Sol", "", "remote"),
            j("Sonnet 5.6", "docs", "remote", "waiting")]),
        () => {
            sized([0, 0], "three");
            check(ledger() === "Opus 4.6 fix Local|GPT-5.6 Sol Remote|Sonnet 5.6 docs Waiting · Remote|||" && fits(),
                "three jobs: " + ledger());
            check(header() === "2 running|1 local · 1 remote|1|1?", "header: " + header());
            shot("3-jobs");
        },
        () => state(8, 0, 0, many(8)),
        () => {
            sized([0, 0], "eight");
            check(ledger().endsWith("|Show 5 more||") && !find(panel, "job3"), "eight collapsed: " + ledger());
            shot("8-collapsed");
        },
        () => click("more"),
        () => {
            const list = find(panel, "jobList");
            sized([0, 0], "expanded");
            check(find(panel, "job7") && ledger().endsWith("|Show less||") && fits(), "click expands: " + ledger());
            check(list.interactive && list.height === 6 * panel.jobHeight && list.activeFocusOnTab,
                "bounded, scrollable, focusable");
            shot("8-expanded");
            list.forceActiveFocus();
            events.keyClick(Qt.Key_Down, Qt.NoModifier, -1);
            events.keyClick(Qt.Key_Down, Qt.NoModifier, -1);
            test.scrolled = list.contentY;
            check(test.scrolled === 2 * panel.jobHeight, "keys scroll: " + test.scrolled);
            state(8, 0, 0, many(8));
        },
        () => {
            check(find(panel, "jobList").contentY === test.scrolled && panel.expanded, "poll keeps place");
            click("more");
        },
        () => {
            check(!panel.expanded && !find(panel, "job3") && find(panel, "jobList").contentY === 0, "click collapses");
            find(panel, "more").forceActiveFocus();
            events.keyClick(Qt.Key_Return, Qt.NoModifier, -1);
        },
        () => {
            check(panel.expanded, "Enter expands");
            state(17, 0, 0, many(12), 5, true);
        },
        () => {
            check(find(panel, "job11") && text("note") === "5+ not listed · see Paseo", "omitted: " + text("note"));
            shot("17-omitted");
        },
        () => state(20, 0, 0, many(20), 0, false, { activity: { nativeRunning: 1, nativeWaiting: 1, partial: true,
            nativeJobs: [{ deviceLabel: "Desktop", provider: "claude", state: "waiting" },
                         { deviceLabel: "Desktop", provider: "codex", state: "running", modelId: "gpt-6.2-sol", modelLabel: "GPT-6.2 Sol" },
                         { deviceLabel: "Desktop", provider: "intruder", state: "running" }] } }),
        () => {
            check(PaseoStatus.activityJobs.length === 20 && PaseoStatus.nativeJobs.length === 2, "20 + 2 listed");
            check(text("note") === "", "complete tracked list: " + text("note"));
            check(!find(panel, "coverageButton"), "no permanent tracked-activity button in normal view");
            check(!show("nativeIssue") && !show("coverageDetails"), "clean normal view has no native warning or diagnostics");
            if (!panel.expanded) click("more");
        },
        () => {
            const paseoRow = find(panel, "job19"), waits = find(panel, "job20"), runs = find(panel, "job21");
            check(paseoRow && waits && runs && !find(panel, "job22"), "all 22 rows exist");
            check(paseoRow.usable, "Paseo rows stay clickable");
            check(!waits.usable && !runs.usable && !waits.activeFocusOnTab, "native rows are inert");
            check(job(20) === "Claude Code (native) Waiting · Desktop", "legacy native row: " + job(20));
            check(job(21) === "GPT-6.2 Sol (native) Desktop", "exact native model: " + job(21));
            check(panel.waitingJobs.length === 0, "no review target for a native row");
            waits.activate();
            check(PaseoStatus.review === null && !PaseoStatus.opening, "native activate does nothing");
            click("more");
        },
        () => state(0, 0, 0, [], 0, false, {activity: {nativeRunning: 3, nativeWaiting: 0, partial: true,
            nativeJobs: [
                {deviceLabel: "Laptop", provider: "antigravity", state: "running", modelId: "gemini-4-hydrogen-low", modelLabel: "Gemini 4 Hydrogen (low)"},
                {deviceLabel: "Desktop", provider: "codex", state: "running", modelId: "gpt-6-luna", modelLabel: "Arbitrary private text"},
                {deviceLabel: "Desktop", provider: "codex", state: "running", modelId: "gemini-helium", modelLabel: "Gemini Helium"} ]}}),
        () => {
            check(PaseoStatus.nativeJobs.length === 3, "three native models accepted");
            check(PaseoStatus.nativeJobs[0].model === "Gemini 4 Hydrogen (low) (native)", "remote exact model");
            check(PaseoStatus.nativeJobs[1].model === "Codex (native)", "wrong label falls back");
            check(PaseoStatus.nativeJobs[2].model === "Codex (native)", "cross-provider ID falls back");
            check(fits(), "native model rows do not overlap");
        },
        () => state(3, 1, 0, [j(longModel, "infrastructure-reviewer", "remote", "waiting"),
            j("unknown", "documentation-writer"), j("Opus 4.6", "", "remote")], 0, true),
        () => {
            check(!panel.expanded && fits() && text("note") === "List may be incomplete", "partial: " + ledger());
            check(job(1).startsWith("Unknown model") && find(panel, "model0").truncated, "unknown and long: " + job(1));
            shot("unknown-long");
        },
        () => state(2, 0, 0, [], 0, true),
        () => { check(ledger() === "||List may be incomplete", "no details: " + ledger()); shot("no-details"); },
        () => state(0, 1, 0, [j("Opus 4.6", "plan", "local", "waiting")]),
        () => check(ledger() === "Opus 4.6 plan Waiting · Local|||", "waiting only: " + ledger()),
        () => { state(5, 0, 0, many(5)); panel.expanded = true; },
        () => state(0, 0, 0, many(5)),
        () => {
            check(ledger() === "hidden" && !panel.expanded && PaseoStatus.activityJobs.length === 0, "zero clears");
            sized([152, 191], "idle again");
        },
        () => state(0, 0, 0, [], 0, false, { activity: { nativeWithheld: 1, partial: true } }),
        () => {
            check(panel.headline === "Running unknown" && PaseoStatus.badgeLabel === "?", "withheld native zero must not look exact");
        },
        () => state(1, 0, 0, many(1), 0, false, { activity: { nativeWithheld: 1, partial: true } }),
        () => {
            check(panel.headline === "1+? running" && PaseoStatus.badgeLabel === "1+?", "withheld native lower bound must not look exact");
        },
        () => check(text("note") === "List may be incomplete", "withheld job warning"),
        () => state(1, 0, 0, many(1), 0, false, {remotePartial: true}),
        () => check(text("note") === "List may be incomplete", "remote coverage warning"),
        () => state(1, 0, 0, many(1), 0, false, {activity: {nativePeerUnavailable: true, partial: true}}),
        () => check(text("note") === "List may be incomplete", "unavailable native peer warning"),
        () => state(2, 0, 0, many(1)),
        () => check(text("note") === "List may be incomplete", "count mismatch warning"),
        () => state(0, 0, 0, [], 0, false, {activity: {partial: true, coverage: [
            {device: "Desktop", provider: "codex", reason: "stale_observation"},
            {device: "Laptop", provider: "claude", reason: "source_unavailable"},
            {device: "Desktop", provider: "antigravity", reason: "no_hook_data"}
        ]}}),
        () => {
            check(text("nativeIssue") === "Native source incomplete", "idle stale and failed sources stay visible");
            check(!show("coverageDetails"), "coverage diagnostics start collapsed");
            find(panel, "nativeIssue").forceActiveFocus();
            events.keyClick(Qt.Key_Return, Qt.NoModifier, -1);
        },
        () => {
            check(show("coverageDetails"), "coverage diagnostics open from keyboard while idle");
            check(PaseoStatus.nativeCoverage.join("|") === "Desktop · Codex: Observation stale|Laptop · Claude Code: Source unavailable|Desktop · Antigravity: No hook observations",
                "coverage keeps source reasons distinct");
            state(0, 0, 0, [], 0, false, {activity: {partial: true, coverage: [
                {device: "Desktop", provider: "codex", reason: "surfaces_unverified"},
                {device: "Desktop", provider: "antigravity", reason: "historical_stale_observation"}
            ]}});
        },
        () => {
            check(!show("nativeIssue") && !show("idleListWarning"), "scope without a source failure stays quiet");
            check(PaseoStatus.nativeCoverage.includes("Desktop · Antigravity: Historical stale observation"),
                "historical stale stays visible in diagnostics");
            check(!find(panel, "coverageButton"), "still no permanent button after source issue clears");
            state(0, 0, 0, [], 0, false, {activity: {partial: true, coverage: [
                {device: "Desktop", provider: "codex", reason: "source_unavailable"}]}});
        },
        () => {
            click("nativeIssue");
        },
        () => check(!show("coverageDetails"), "coverage disclosure closes"),
        () => state(0, 0, 0, []),
        () => check(PaseoStatus.badgeLabel === "0", "partial clears when withheld jobs clear"),
        () => { state(5, 0, 0, many(5)); panel.expanded = true; },
        () => state(5, 0, 0, many(5), 0, false, { ok: false }),
        () => {
            check(ledger() === "hidden" && !panel.expanded && PaseoStatus.activityJobs.length === 0, "disconnect clears");
            check(find(panel, "appLink:Claude").usable, "apps still open when disconnected");
            shot("offline");
        },
        () => { state(5, 0, 0, many(5)); panel.expanded = true; },
        () => {
            PaseoStatus.locked = true;
            check(ledger() === "hidden" && !panel.expanded && PaseoStatus.activityJobs.length === 0, "lock clears at once");
            check(header() === "Locked|||", "locked header: " + header());
            find(panel, "appLink:Claude").activate();
            check(test.closes === 0, "no launch while locked");
            PaseoStatus.locked = false;
            check(ledger() === "hidden", "nothing stale after unlock");
        },
        () => { state(5, 0, 0, many(5)); click("appLink:GPT"); },
        () => {
            check(test.closes === 1, "app label click opens and closes");
            panel.expanded = true;
            panel.open = false;
        },
        () => check(PaseoStatus.activityJobs.length === 0 && !panel.expanded, "close clears")
    ]
    property int index: 0
    Timer {
        interval: 500; running: true; repeat: true
        onTriggered: {
            const all = Quickshell.env("QUOTA_ONLY") === "1"
                ? test.quotaSteps : test.quotaSteps.concat(test.steps, test.reviewSteps);
            if (test.index < all.length)
                all[test.index++]();
            else
                Qt.quit();
        }
    }
}
"""


def main() -> int:
    failures = 0
    with tempfile.TemporaryDirectory(prefix="sparrow-panel-") as name:
        tmp = Path(name)
        runtime = tmp / "rt"
        shutil.copytree(REPO / "quickshell/sparrow", runtime, ignore=shutil.ignore_patterns("__pycache__"))
        # The adapter never answers here; the test sets each state itself.
        (runtime / "scripts/paseo-status.py").write_text(FAKE)
        (runtime / "panel-test.qml").write_text(QML)
        out = Path(sys.argv[1]).resolve() if len(sys.argv) > 1 else tmp / "shots"
        out.mkdir(parents=True, exist_ok=True)
        quota_only = os.environ.get("SPARROW_QUOTA_ONLY") == "1"
        for zoom in os.environ.get("SPARROW_PANEL_SCALES", "1 1.25").split():
            root = tmp / zoom
            env = {"PATH": "/usr/bin", "LANG": "C.UTF-8", "QT_QPA_PLATFORM": "offscreen", "ZOOM": zoom,
                   "SHOTS": str(out / zoom), "CONTROL": str(root / "control"), "DBUS_SYSTEM_BUS_ADDRESS": f"unix:path={root}/none"}
            for key in ("HOME", "XDG_CONFIG_HOME", "XDG_DATA_HOME", "XDG_STATE_HOME",
                        "XDG_CACHE_HOME", "XDG_RUNTIME_DIR"):
                (root / key.lower()).mkdir(mode=0o700, parents=True)
                env[key] = str(root / key.lower())
            env["XDG_DATA_DIRS"] = str(root / "none")
            env["QUOTA_ONLY"] = "1" if quota_only else "0"
            (out / zoom).mkdir(exist_ok=True)
            apps = root / "xdg_data_home/applications"
            apps.mkdir()
            launched = root / "launched"
            # Gemini has only look-alikes, so it must stay a plain label.
            for ident in ("chatgpt", "com.anthropic.Claude", "claude-web", "antigravity-usage"):
                (apps / f"{ident}.desktop").write_text(
                    f"[Desktop Entry]\nType=Application\nName={ident}\n"
                    f"Exec=sh -c \"echo {ident} >> {launched}\"\n")
            palette = os.environ.get("SPARROW_PREVIEW_PALETTE")
            if palette:
                (root / "xdg_cache_home/sparrow-shell").mkdir()
                shutil.copy(palette, root / "xdg_cache_home/sparrow-shell/palette.json")
            run = subprocess.run(["dbus-run-session", "--", "qs", "-p", str(runtime / "panel-test.qml")],
                                 env=env, capture_output=True, text=True, timeout=120)
            lines = (run.stdout + run.stderr).splitlines()
            checks = [line.split("CHECK ", 1)[1] for line in lines if "CHECK " in line]
            print("\n".join(l.split("SIZE ", 1)[1] for l in lines if "SIZE " in l))
            errors = [line for line in lines if "Error" in line and "CHECK" not in line
                      and ("qml" in line.lower() or "scene" in line)]
            print(f"--- scale {zoom}")
            print("\n".join(checks + errors))
            started = launched.read_text().split() if launched.exists() else []
            print(f"launched: {started}")
            failures += sum(c.startswith("NOT OK") for c in checks) + len(errors)
            failures += (started != [] or len(checks) < 8) if quota_only else (started != ["chatgpt"] or len(checks) < 55)
    print("AGENT_PANEL_" + ("FAIL" if failures else "PASS"))
    return 1 if failures else 0


if __name__ == "__main__":
    raise SystemExit(main())
