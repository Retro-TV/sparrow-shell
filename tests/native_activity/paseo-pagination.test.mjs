import assert from "node:assert/strict";
import { test } from "node:test";
import { collect, collectSessions } from "../../quickshell/sparrow/scripts/paseo-host-activity.mjs";

const row = (id, status, extra = {}) => ({
    agent: { id, status, provider: "codex", runtimeInfo: { model: "gpt-6" }, ...extra },
});
const first = [
    ...Array.from({ length: 95 }, (_, i) => row("closed-" + i, "closed")),
    ...Array.from({ length: 5 }, (_, i) => row("idle-" + i, "idle")),
];
const later = [
    row("run", "running", { persistence: { sessionId: "session-a" } }),
    row("wait", "idle", { pendingPermissions: [{}] }),
    row("idle-extra", "idle"),
    row("run", "running", {
        persistence: { sessionId: "session-a" },
        runtimeInfo: { model: "gpt-6", sessionId: "session-b" },
    }),
];
const page = (entries, hasMore, nextCursor) => ({ entries, pageInfo: { hasMore, nextCursor } });

function fixture(list) {
    const calls = { local: [], remote: [] };
    const agents = host => ({
        list: async options => {
            assert.equal(options.scope, "active");
            assert.equal(options.filter.includeBackground, true);
            assert.equal(options.page.limit, 100);
            calls[host].push(options.page.cursor);
            return list(options.page.cursor);
        },
    });
    const api = {
        agents: agents("local"),
        hosts: {
            list: async () => ({ self: { serverId: "local" },
                hosts: [{ serverId: "remote", enabled: true, status: "online" }] }),
            client: async () => ({ agents: agents("remote"), dispose: async () => {} }),
        },
    };
    return { api, calls };
}

async function counts(api, localOnly = false) {
    const result = { running: 0, waiting: 0, remoteHosts: 0, partial: true };
    const detail = { jobs: new Map(), localComplete: false, partial: false, localOnly,
        localJobs: new Map([["run", "running"], ["wait", "waiting"]]) };
    await collect(api, "local", result, detail);
    return { result, detail };
}

test("later pages supply local details, remote counts and exact session identities", async () => {
    const cursor = "opaque+/= token";
    const { api, calls } = fixture(value => value === undefined
        ? page(first, true, cursor) : page(later, false));
    const { result, detail } = await counts(api);
    assert.deepEqual(result, { running: 1, waiting: 1, remoteHosts: 1, partial: false });
    assert.equal(detail.localComplete, true);
    assert.equal(detail.jobs.size, 4);
    const all = await collectSessions(api, "local");
    assert.deepEqual(all.complete.sort(), ["local", "remote"]);
    for (const host of all.complete) {
        const rows = all.sessions.filter(row => row.host === host);
        assert.equal(rows.length, 8);
        assert.deepEqual(rows.find(row => row.state === "running").ids, ["session-a", "session-b"]);
        assert.deepEqual(rows.find(row => row.state === "waiting").ids, []);
        assert.deepEqual(calls[host], [undefined, cursor, undefined, cursor]);
    }
    const local = await collectSessions(api, "local", true);
    assert.deepEqual(local.complete, ["local"]);
    assert.equal(local.sessions.length, 8);
    assert.equal(calls.remote.length, 4);
    const localCounts = await counts(api, true);
    assert.equal(localCounts.detail.localComplete, true);
    assert.equal(localCounts.result.remoteHosts, 0);
    assert.equal(calls.remote.length, 4);
});

for (const [name, fetch, requests] of [
    ["missing cursor", () => page(later, true), 1],
    ["repeated cursor", () => page(later, true, "same"), 2],
    ["cursor cycle", cursor => page(later, true, cursor === "a" ? "b" : "a"), 3],
    ["page cap", cursor => page(later, true, String(Number(cursor ?? 0) + 1)), 4],
    ["RPC failure", cursor => {
        if (cursor) throw Error("failed");
        return page(later, true, "more");
    }, 2],
]) {
    test(name + " preserves observed activity and marks both hosts incomplete", async () => {
        const { api, calls } = fixture(fetch);
        const { result, detail } = await counts(api);
        assert.deepEqual(result, { running: 1, waiting: 1, remoteHosts: 1, partial: true });
        assert.equal(detail.localComplete, false);
        assert.equal(detail.jobs.size, 4);
        const listing = await collectSessions(api, "local");
        assert.deepEqual(listing.complete, []);
        assert.equal(listing.sessions.length, 6);
        for (const host of ["local", "remote"])
            assert.equal(calls[host].length, requests * 2);
    });
}

test("provider suffix is a configured model fallback, not an invented runtime model", async () => {
    const requested = row("run", "running", {provider: "antigravity/claude-sonnet-5-5", runtimeInfo: {}, model: ""});
    const explicit = row("wait", "idle", {provider: "antigravity/claude-opus-5-5", runtimeInfo: {model: "gemini-4-carbon"}, pendingPermissions: [{}]});
    const { api } = fixture(() => page([requested, explicit], false));
    const { detail } = await counts(api, true);
    const jobs=[...detail.jobs.values()];
    assert.equal(jobs.find(x=>x.state==="running").model,"Claude Sonnet 5.5 (set)");
    assert.equal(jobs.find(x=>x.state==="waiting").model,"Gemini 4 Carbon");
});

test("unknown provider suffix stays unknown; recognized Opus is labeled as configured", async () => {
    const entries=[row("run", "running", {provider:"antigravity/claude-opus-5-5",runtimeInfo:{},model:""}),row("wait","idle",{provider:"antigravity/not-a-model",runtimeInfo:{},model:"",pendingPermissions:[{}]})];
    const {api}=fixture(()=>page(entries,false));
    const {detail}=await counts(api,true);
    const jobs=[...detail.jobs.values()];
    assert.equal(jobs.find(x=>x.state==="running").model,"Claude Opus 5.5 (set)");
    assert.match(jobs.find(x=>x.state==="waiting").model,/model unknown/i);
});
