// Optional adapter over the SDK shipped with the installed Paseo CLI.
import { createHash, randomUUID } from "node:crypto";
import { lstatSync, readFileSync, realpathSync } from "node:fs";
import { createRequire } from "node:module";
import { dirname } from "node:path";
import { pathToFileURL } from "node:url";

const MAX_HOSTS = 4;
const PAGE_SIZE = 100;
const MAX_PAGES = 4;
// The Python caller accepts up to this many remote jobs per state.
const MAX_REMOTE_COUNT = MAX_HOSTS * PAGE_SIZE;
const MAX_JOBS = 50;
const ID = /^[A-Za-z0-9][A-Za-z0-9._:-]{0,199}$/;
const validId = value => typeof value === "string" && ID.test(value) && !/[\r\n]/.test(value);
const incomplete = () => ({ running: 0, waiting: 0, remoteHosts: 0, partial: true });

const ROLES = new Set(["build", "review", "design", "test", "research", "plan", "debug"]);
const GPT_FAMILIES = { luna: "Luna", sol: "Sol", astra: "Astra", terra: "Terra",
    codex: "Codex", "codex-mini": "Codex Mini", mini: "Mini", nano: "Nano" };
const CLAUDE_FAMILIES = { sonnet: "Sonnet", opus: "Opus", haiku: "Haiku" };
const GEMINI_FAMILIES = { hydrogen: "Hydrogen", helium: "Helium", neon: "Neon" };
const PROVIDER_LABELS = new Map([
    ["codex", "Codex"], ["claude", "Claude"], ["gemini", "Gemini"], ["antigravity", "Gemini"],
]);
const ANTIGRAVITY_MODELS = new Map([
    ["gemini-pro-orchestrator-neon", "Pro Orchestrator Neon"],
    ["gemini-pro-orchestrator", "Pro Orchestrator"],
    ["gemini-3.6-flash-medium", "Gemini 3.6 Flash"],
]);

function modelDisplay(provider, id) {
    // Limit both the provider families and the tokens that can reach the UI.
    if (provider === "codex") {
        const match = /^gpt-([56](?:\.[0-9])?)(?:-(luna|sol|astra|terra|codex(?:-mini)?|mini|nano))?$/.exec(id);
        if (match)
            return ["luna", "sol", "astra", "terra"].includes(match[2])
                ? GPT_FAMILIES[match[2]] + " " + match[1]
                : "GPT-" + match[1] + (match[2] ? " " + GPT_FAMILIES[match[2]] : "");
    } else if (provider === "claude") {
        const match = /^claude-(sonnet|opus|haiku)-([345](?:-[0-9])?)(?:-20[0-9]{6})?(\[1m\])?$/.exec(id);
        if (match)
            return CLAUDE_FAMILIES[match[1]] + " " + match[2].replace("-", ".")
                + (match[3] ? " 1M" : "");
        const legacy = /^claude-(3(?:-5|-7)?)-(sonnet|opus|haiku)(?:-20[0-9]{6})?$/.exec(id);
        if (legacy)
            return CLAUDE_FAMILIES[legacy[2]] + " " + legacy[1].replace("-", ".");
    } else if (provider === "antigravity" || provider === "gemini") {
        if (/^gemini-4-carbon(?:-(?:low|medium|high))?$/.test(id))
            return "Gemini 4 Carbon";
        if (provider === "antigravity") {
            if (ANTIGRAVITY_MODELS.has(id))
                return ANTIGRAVITY_MODELS.get(id);
            const claude = /^claude-(opus|sonnet)-5-5(?:-(?:low|medium|high))?$/.exec(id);
            if (claude)
                return "Claude " + CLAUDE_FAMILIES[claude[1]] + " 5.5";
        }
        const match = /^gemini-(?:(4)-)?(hydrogen|helium|neon)(?:-(low|medium|high|xhigh))?$/.exec(id);
        if (match)
            return GEMINI_FAMILIES[match[2]];
        const legacy = /^gemini-([23](?:\.[0-9])?)-(pro|flash)(-lite)?(?:-preview(?:-[0-9]{2}-[0-9]{2})?)?$/.exec(id);
        if (legacy)
            return "Gemini " + legacy[1] + (legacy[2] === "pro" ? " Pro" : " Flash")
                + (legacy[3] ? " Lite" : "");
    }
    return null;
}

function agentState(agent) {
    if (agent.archivedAt || agent.status === "closed")
        return null;
    if (agent.pendingPermissions?.length)
        return "waiting";
    return ["running", "initializing"].includes(agent.status) ? "running" : "idle";
}

function record(detail, serverId, { agent, state }, origin) {
    if (!validId(serverId) || !validId(agent.id)) {
        detail.partial = true;
        return;
    }
    const provider = typeof agent.provider === "string" ? agent.provider.split("/", 1)[0] : "";
    const runtime = typeof agent.runtimeInfo?.model === "string" ? agent.runtimeInfo.model.trim() : "";
    const configured = !runtime;
    let value = runtime || (typeof agent.model === "string" ? agent.model.trim() : "");
    // Last resort when no model field exists: the provider's own "provider/model" suffix,
    // shown as configured. modelDisplay() below only recognizes exact allowlisted ids.
    if (!value && typeof agent.provider === "string" && agent.provider.includes("/"))
        value = agent.provider.slice(agent.provider.indexOf("/") + 1).trim();
    const prefix = provider + "/";
    const model = value.startsWith(prefix) ? value.slice(prefix.length) : value;
    const roleValue = agent.labels?.["sparrow.role"];
    const normalized = typeof roleValue === "string" ? roleValue.trim().toLowerCase() : "";
    const role = ROLES.has(normalized) ? normalized : "";
    const display = modelDisplay(provider, model);
    const label = PROVIDER_LABELS.get(provider);
    const key = JSON.stringify([serverId, agent.id]);
    detail.jobs.set(key, {
        model: display ? display + (configured ? " (set)" : "") : label ? label + " (model unknown)" : "Unknown model",
        role, origin, state, target: { serverId, agentId: agent.id },
    });
}

const compare = (a, b) => a < b ? -1 : a > b ? 1 : 0;

export function activityDetails(detail, remotePartial) {
    const jobs = [...detail.jobs].sort(([a, x], [b, y]) =>
        compare(x.state, y.state) || compare(x.model, y.model) ||
        compare(x.role, y.role) || compare(a, b));
    return {
        activityJobs: jobs.slice(0, MAX_JOBS).map(([, job]) => job),
        activityJobsOmitted: Math.max(0, jobs.length - MAX_JOBS),
        activityDetailsPartial: detail.partial || !detail.localComplete || remotePartial,
    };
}

async function readAgents(client, visit) {
    const cursors = new Set();
    let cursor;
    try {
        for (let index = 0; index < MAX_PAGES; index++) {
            const { entries, pageInfo } = await client.agents.list({
                scope: "active",
                filter: { includeBackground: true },
                page: { limit: PAGE_SIZE, ...(cursor === undefined ? {} : { cursor }) },
            });
            if (!Array.isArray(entries) || entries.length > PAGE_SIZE)
                break;
            for (const { agent } of entries)
                visit(agent);
            if (pageInfo?.hasMore === false)
                return true;
            // Paseo returns an opaque nextCursor. Pass it unchanged as page.cursor.
            cursor = pageInfo?.nextCursor;
            if (pageInfo?.hasMore !== true || typeof cursor !== "string" ||
                !cursor.trim() || cursors.has(cursor))
                break;
            cursors.add(cursor);
        }
    } catch {
        // Retain the rows already observed, with incomplete coverage.
    }
    return false;
}

async function readActivity(client) {
    const agents = new Map();
    let readable = false;
    const complete = await readAgents(client, agent => {
        readable = true;
        const state = agentState(agent);
        if (state === "waiting" || (state === "running" && !agents.has(agent.id)))
            agents.set(agent.id, { agent, state });
    });
    return { agents, complete, readable: readable || complete };
}

// Provider session IDs only; used to avoid counting a Paseo job twice.
export function sessionIds(agent) {
    const ids = new Set();
    for (const value of [agent.persistence?.sessionId, agent.runtimeInfo?.sessionId]) {
        if (typeof value !== "string")
            continue;
        let id = value;
        if (value.startsWith("plugin:")) {
            try {
                const wrapped = JSON.parse(value.slice(7));
                id = wrapped.version === 1 ? wrapped.data?.sessionId : null;
            } catch {
                id = null;
            }
        }
        if (validId(id))
            ids.add(id);
    }
    return [...ids];
}

export async function collectSessions(api, serverId, localOnly = false) {
    const out = { sessions: [], hosts: [], complete: [] };
    const directory = await api.hosts.list();
    if (directory.self.serverId !== serverId)
        return null;

    async function read(id, client) {
        const rows = new Map();
        const complete = await readAgents(client, agent => {
            const state = agentState(agent);
            if (!state)
                return;
            const provider = String(agent.provider).split("/", 1)[0];
            const key = validId(agent.id) ? JSON.stringify([agent.id, provider]) : Symbol();
            const previous = rows.get(key);
            const ids = [...new Set([...(previous?.ids ?? []), ...sessionIds(agent)])];
            const bestState = [previous?.state, state].includes("waiting") ? "waiting"
                : [previous?.state, state].includes("running") ? "running" : "idle";
            rows.set(key, { host: id, provider, ids, state: bestState });
        });
        out.sessions.push(...rows.values());
        if (complete)
            out.complete.push(id);
    }

    const remotes = new Map();
    for (const host of localOnly ? [] : directory.hosts) {
        if (!host.enabled || host.status === "disabled" || !validId(host.serverId) || host.serverId === serverId)
            continue;
        const known = remotes.get(host.serverId);
        remotes.set(host.serverId, {
            host: host.serverId,
            label: ["desktop", "laptop", "sparrow"].includes(String(host.label).trim().toLowerCase())
                ? String(host.label).trim().toLowerCase() : "",
            online: known?.online === true || host.status === "online",
        });
    }
    out.hosts = [...remotes.values()].slice(0, MAX_HOSTS);

    await Promise.all([
        read(serverId, api).catch(() => {}),
        ...out.hosts.filter(h => h.online).map(async ({ host }) => {
            let route;
            try {
                route = await api.hosts.client(host);
                await read(host, route);
            } catch {
                // An unreadable host is simply not listed as complete.
            } finally {
                await route?.dispose().catch(() => {});
            }
        }),
    ]);
    return out;
}

export async function collect(api, serverId, result, detail = null) {
    const directory = await api.hosts.list();
    if (directory.self.serverId !== serverId)
        return "identity_mismatch";

    const destinations = new Map();
    let partial = false;
    for (const host of directory.hosts) {
        if (!host.enabled || host.status === "disabled" || host.serverId === serverId)
            continue;
        if (!host.serverId) {
            partial = true;
            continue;
        }
        destinations.set(host.serverId, destinations.get(host.serverId) || host.status === "online");
    }
    const online = [...destinations].filter(([, ready]) => ready).map(([id]) => id);
    partial ||= online.length !== destinations.size || online.length > MAX_HOSTS;
    const queue = detail?.localOnly ? [] : online.slice(0, MAX_HOSTS);
    if (detail?.localOnly)
        partial = false;
    result.partial = partial || queue.length > 0;

    async function readLocal() {
        if (!detail || detail.localJobs.size === 0)
            return;
        try {
            const { agents, complete } = await readActivity(api);
            let matched = 0;
            for (const [id, state] of detail.localJobs) {
                const entry = agents.get(id);
                if (entry?.state === state) {
                    record(detail, serverId, entry, "local");
                    matched++;
                }
            }
            detail.localComplete = matched === detail.localJobs.size && complete;
        } catch {
            // The local CLI counts remain available even if metadata is not.
        }
    }

    // Each worker owns at most one route, including while its RPC is pending.
    async function worker() {
        for (let id = queue.shift(); id; id = queue.shift()) {
            let route;
            try {
                route = await api.hosts.client(id);
                const { agents, complete, readable } = await readActivity(route);
                partial ||= !complete;
                for (const entry of agents.values()) {
                    if (result[entry.state] < MAX_REMOTE_COUNT)
                        result[entry.state]++;
                    else
                        partial = true;
                    if (detail)
                        record(detail, id, entry, "remote");
                }
                if (readable)
                    result.remoteHosts++;
            } catch {
                partial = true;
            } finally {
                await route?.dispose().catch(() => {});
            }
        }
    }

    await Promise.all([
        readLocal(),
        Promise.all([worker(), worker()]).then(() => { result.partial = partial; }),
    ]);
    return "sdk_ready";
}

const SAFE_TOOLS = new Set(["Bash", "Read", "Write", "Edit", "Glob", "Grep",
    "shell", "read", "write", "edit", "AskUserQuestion", "ExitPlanMode"]);

export async function inspectTarget(api, ownerServerId, action) {
    const { operation, serverId, agentId, requestId, fingerprint, decision } = action;
    if (!["open", "review", "respond"].includes(operation) ||
        !validId(ownerServerId) || !validId(serverId) || !validId(agentId) ||
        (requestId !== undefined && !validId(requestId)) ||
        (operation === "respond" && (!requestId || !/^[0-9a-f]{64}$/.test(fingerprint) ||
            !["accept", "deny"].includes(decision))))
        return { ok: false, error: "invalid_target" };

    const directory = await api.hosts.list();
    if (directory.self.serverId !== ownerServerId)
        return { ok: false, error: "identity_mismatch" };
    const remote = serverId !== ownerServerId;
    if (remote && !directory.hosts.some(host => host.serverId === serverId &&
        host.enabled && host.status === "online"))
        return { ok: false, error: "host_unavailable" };

    const route = remote ? await api.hosts.client(serverId) : api;
    try {
        const { agent } = await route.agents.ref(agentId).refresh() ?? {};
        if (agent?.id !== agentId || agent.archivedAt ||
            !["initializing", "running", "idle", "error"].includes(agent.status))
            return { ok: false, error: "gone" };
        if (operation === "open")
            return { ok: true };

        const requests = agent.pendingPermissions ?? [];
        if (requests.length === 0)
            return { ok: false, error: "no_pending_request" };
        const ids = new Map();
        for (const request of requests) {
            if (validId(request.id))
                ids.set(request.id, ids.has(request.id) ? null : request);
        }
        const selectable = [...ids.values()].filter(Boolean);
        const request = requestId ? ids.get(requestId) : selectable[0];
        if (!request)
            return { ok: false, error: "request_unavailable" };

        const digest = createHash("sha256")
            .update(JSON.stringify([serverId, agentId, request]))
            .digest("hex");
        if (operation === "respond") {
            if (digest !== fingerprint)
                return { ok: false, error: "stale_request" };
            // Installed schemas with explicit once choices do not establish that
            // the visible details cover all affected arguments or resources.
            // Keep both decisions in Paseo's native review.
            return { ok: false, error: "review_in_paseo" };
        }

        const next = selectable[selectable.indexOf(request) + 1] ?? selectable.find(item => item !== request);
        return {
            ok: true,
            requestId: request.id,
            fingerprint: digest,
            tool: SAFE_TOOLS.has(request.name) ? request.name : "Permission request",
            detail: "",
            canAccept: false,
            canDeny: false,
            reason: "review_in_paseo",
            moreRequests: requests.length - 1,
            ...(next ? { nextRequestId: next.id } : {}),
        };
    } finally {
        if (remote)
            await route.dispose();
    }
}

async function main(cli, result, { socket, serverId, action, sessions, localOnly }, detail) {
    // The local owner socket is published by `paseo status --json`.
    // Never use the daemon's public listener, a pairing URL, or credentials.
    if (typeof socket !== "string" || !socket.startsWith("/") || /[?#]/.test(socket) ||
        typeof serverId !== "string" || !serverId)
        return "owner_endpoint_unavailable";
    result.diagnostic = "owner_socket_unavailable";
    const uid = process.getuid();
    const file = lstatSync(socket);
    const parent = lstatSync(dirname(socket));
    if (!file.isSocket() || file.uid !== uid || (file.mode & 0o777) !== 0o600 ||
        !parent.isDirectory() || parent.uid !== uid || (parent.mode & 0o777) !== 0o700)
        return "owner_socket_unavailable";

    result.diagnostic = "sdk_unavailable";
    const resolve = createRequire(realpathSync(cli)).resolve;
    const { createPaseoApi } = await import(pathToFileURL(resolve("@getpaseo/client")));
    const { createHostClient } = await import(pathToFileURL(resolve("@getpaseo/client/node")));
    const quiet = { debug() {}, info() {}, warn() {}, error() {}, trace() {} };
    result.diagnostic = "sdk_construct_failed";
    const client = createHostClient(socket, {
        clientId: randomUUID(), reconnect: { enabled: false }, connectTimeoutMs: 1200, logger: quiet,
    });
    try {
        result.diagnostic = "sdk_connect_failed";
        await client.connect();
        result.diagnostic = "sdk_directory_failed";
        const api = createPaseoApi(client);
        try {
            if (action) {
                result.action = await inspectTarget(api, serverId, action);
                return "sdk_ready";
            }
            if (sessions === true) {
                result.listing = await collectSessions(api, serverId, localOnly === true);
                return "sdk_ready";
            }
            return await collect(api, serverId, result, detail);
        } finally {
            await api.dispose();
        }
    } finally {
        await client.close();
    }
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
    const result = { ...incomplete(), diagnostic: "invalid_input" };
    let input;
    try {
        input = JSON.parse(readFileSync(0, "utf8"));
    } catch {
        input = {};
    }
    const detail = Array.isArray(input.localJobs) ? {
        localJobs: new Map(input.localJobs.slice(0, PAGE_SIZE)),
        localOnly: input.localOnly === true,
        localComplete: input.localJobs.length === 0,
        partial: false,
        jobs: new Map(),
    } : null;
    let timer;
    await Promise.race([
        main(process.argv[2], result, input, detail).then(code => { result.diagnostic = code; }).catch(() => {}),
        new Promise(resolve => { timer = setTimeout(resolve, 3200); }),
    ]);
    clearTimeout(timer);
    if (detail)
        Object.assign(result, activityDetails(detail, result.partial));
    // Flush the bounded snapshot before exiting, even if a route hung.
    const output = input.action ? (result.action ?? { ok: false, error: "unconfirmed" })
        : input.sessions === true ? (result.listing ?? null) : result;
    process.stdout.write(JSON.stringify(output) + "\n", () => process.exit(0));
}
