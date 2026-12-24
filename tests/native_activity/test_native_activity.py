#!/usr/bin/env python3
"""Synthetic fixtures only: no real CLI, daemon, hook or user state is touched."""
from __future__ import annotations

import importlib.util
import io
import json
import os
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path
from unittest import mock

SCRIPTS = Path(__file__).resolve().parents[2] / "quickshell/sparrow/scripts"


def load(name, filename):
    spec = importlib.util.spec_from_file_location(name, SCRIPTS / filename)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


native = load("native_activity", "native-activity.py")
paseo = load("paseo_status_native", "paseo-status.py")
NOW = 1_000_000.0
SECRET = "SECRET-MARKER"


def record(session, state="active", provider="claude", seen=NOW):
    return {"provider": provider, "sessionId": session, "state": state, "observedAt": seen}


def managed(session, provider="claude", host="srv-local", state="running"):
    return {"host": host, "provider": provider, "ids": [session] if session else [], "state": state}


def listing(*sessions, hosts=(), complete=("srv-local",)):
    return {"sessions": list(sessions), "hosts": list(hosts), "complete": list(complete)}


def summary(records, sessions, totals=None, sources=None):
    totals = totals or {"running": 0, "waiting": 0, "localRunning": 0, "localWaiting": 0,
                        "partial": False}
    return native.summarize(host="srv-local", label="Desktop", paseo=totals, native=records,
                            sources=sources or {p: "ok" for p in native.PROVIDERS},
                            sessions=sessions)


class Reducer(unittest.TestCase):
    def state_after(self, provider, *names, **extra):
        current = None
        for step, name in enumerate(names):
            key = "session_id" if provider == "codex" else "conversationId"
            event = native.hook_event(provider, {"hook_event_name": name, key: "s1", **extra},
                                      NOW + step)
            if event:
                current = native.reduce_event(current, event)
        return current and native.current_state(current, NOW + len(names))

    def test_codex_lifecycle(self):
        steps = ["SessionStart", "UserPromptSubmit", "PermissionRequest", "PostToolUse", "Stop"]
        self.assertEqual([self.state_after("codex", *steps[:n]) for n in range(1, 6)],
                         ["idle", "active", "waiting", "active", "idle"])
        for last in ("Interrupt", "SessionEnd"):
            self.assertEqual(self.state_after("codex", "UserPromptSubmit", last), "idle")
        self.assertEqual(self.state_after("codex", "UserPromptSubmit", "SubagentStop"), "active")

    def test_antigravity_lifecycle(self):
        self.assertEqual(self.state_after("antigravity", "PreInvocation", "Stop", fullyIdle=True), "idle")
        self.assertEqual(self.state_after("antigravity", "PreInvocation", "Stop", fullyIdle=False), "active")
        child = {"hookEventName": "Stop", "conversationId": "child", "rootConversationId": "root",
                 "fullyIdle": True}
        self.assertIsNone(native.hook_event("antigravity", child, NOW))
        child["hookEventName"] = "PreInvocation"
        self.assertEqual(native.hook_event("antigravity", child, NOW)["sessionId"], "root")

    def test_antigravity_child_background_activity_keeps_root_fresh(self):
        # Official Stop.fullyIdle=false means background work is still running.
        child = {"hookEventName": "Stop", "conversationId": "child", "rootConversationId": "root"}
        parent = record("root", provider="antigravity", seen=NOW)
        for name in ("SessionStart", "Stop"):
            self.assertIsNone(native.hook_event("antigravity", {**child, "hookEventName": name,
                                                               "fullyIdle": True}, NOW + 590))
        for malformed in (None, "false", 0):
            self.assertIsNone(native.hook_event("antigravity", {**child, "fullyIdle": malformed}, NOW + 590))
        self.assertIsNone(native.hook_event("antigravity", {**child, "conversationId": None,
                                                          "fullyIdle": False}, NOW + 590))
        for event in ({**child, "fullyIdle": False}, {**child, "hookEventName": "PostInvocation"},
                      {**child, "hookEventName": "PostToolUse"}):
            observation = native.hook_event("antigravity", event, NOW + 590)
            self.assertEqual((observation["sessionId"], observation["state"]), ("root", "active"))
            updated = native.reduce_event(parent, observation)
            self.assertEqual(native.current_state(updated, NOW + 601), "active")

    def test_malformed_events_are_ignored(self):
        for payload in (None, [], "x", {}, {"hook_event_name": "Nope", "session_id": "s"},
                        {"hook_event_name": ["Stop"], "session_id": "s"},
                        {"hook_event_name": "Stop", "session_id": "../x"},
                        {"hook_event_name": "Stop"}):
            self.assertIsNone(native.hook_event("codex", payload, NOW), payload)
        self.assertIsNone(native.hook_event("unknown", {}, NOW))

    def test_out_of_order_event_is_ignored(self):
        newer = record("s", "idle", "codex", NOW)
        self.assertIs(native.reduce_event(newer, record("s", "active", "codex", NOW - 5)), newer)

    def test_staleness_skew_and_crash(self):
        state = native.current_state
        self.assertEqual(state(record("s"), NOW + 601), "stale")
        self.assertEqual(state(record("s", "waiting"), NOW + 601), "waiting")
        self.assertEqual(state(record("s"), NOW + 601, alive=True), "active")
        self.assertEqual(state(record("s"), NOW, alive=False), "stale")
        self.assertEqual(state(record("s", seen=NOW + 3600), NOW), "stale")
        self.assertEqual(state(record("s", "weird"), NOW), "unknown")
        dead = {**record("s"), "ownerPid": os.getpid(), "ownerStart": "0"}
        self.assertFalse(native.owner_alive(dead), "a reused PID is not the owner")

    def test_claude_projection(self):
        payload = [
            {"sessionId": "a", "status": "busy", "pid": os.getpid(), "name": SECRET, "cwd": SECRET},
            {"sessionId": "b", "status": "compacting"},
            {"sessionId": "c", "status": "busy", "pid": 2 ** 22 + 1},
        ]
        records, status = native.claude_records(payload, NOW)
        self.assertEqual([r["state"] for r in records], ["active", "unknown", "stale"])
        self.assertEqual(status, "ok")
        self.assertNotIn(SECRET, json.dumps(records))
        self.assertEqual(native.claude_records({"agents": []}, NOW), ([], "error"))
        self.assertEqual(native.claude_records([{"status": "busy"}], NOW), ([], "error"))


class Dedupe(unittest.TestCase):
    def test_paseo_job_counts_once_and_native_job_is_added(self):
        totals = {"running": 1, "waiting": 0, "localRunning": 1, "localWaiting": 0}
        out = summary([record("a"), record("b"), record("b")], listing(managed("a")), totals)
        self.assertEqual((out["running"], out["nativeRunning"]), (2, 1))

    def test_paseo_idle_wins_over_native_busy(self):
        out = summary([record("a")], listing(managed("a", state="idle")))
        self.assertEqual(out["running"], 0)

    def test_identity_is_scoped_by_provider_and_host(self):
        sessions = listing(managed("a", "codex"), managed("b", host="srv-other"))
        self.assertEqual(summary([record("a"), record("b")], sessions)["nativeRunning"], 2)

    def test_missing_identity_withholds_that_provider_only(self):
        out = summary([record("a"), record("x", provider="codex")], listing(managed(None)))
        self.assertEqual((out["nativeRunning"], out["nativeWithheld"]), (1, 1))
        reasons = {c["provider"]: c["reason"] for c in out["coverage"]}
        self.assertEqual(reasons["claude"], "paseo_identity_unverified")

    def test_custom_paseo_provider(self):
        self.assertEqual(summary([record("a")], listing(managed("a", "claude-work")))["running"], 0)
        out = summary([record("a")], listing(managed(None, "claude-work")))
        self.assertEqual((out["running"], out["nativeWithheld"]), (0, 1))

    def test_unverified_listing_withholds_everything(self):
        for sessions in (None, listing(complete=())):
            out = summary([record("a")], sessions)
            self.assertEqual((out["nativeRunning"], out["nativeWithheld"]), (0, 1))

    def test_verified_zero_versus_unknown(self):
        out = summary([], listing())
        self.assertEqual((out["running"], out["waiting"]), (0, 0))
        self.assertTrue(out["partial"], "native surfaces are never all covered")
        failed = summary([record("a")], None, {"ok": False})
        self.assertIsNone(failed["running"])
        self.assertIsNone(failed["devices"][0]["running"])

    def test_without_paseo_native_jobs_count(self):
        out = summary([record("a", "waiting")], None, {"absent": True})
        self.assertEqual((out["running"], out["waiting"]), (0, 1))

    def test_offline_and_unread_remote_hosts_are_unknown_not_zero(self):
        hosts = [{"host": "srv-a", "label": "laptop", "online": False},
                 {"host": "srv-b", "label": "private-name", "online": True}]
        devices = summary([], listing(hosts=hosts))["devices"]
        self.assertEqual([(d["label"], d["running"]) for d in devices],
                         [("Desktop", 0), ("Laptop", None), ("Remote", None)])
        read = listing(managed("r", host="srv-a"), hosts=[{**hosts[0], "online": True}],
                       complete=("srv-local", "srv-a"))
        self.assertEqual(summary([], read)["devices"][1]["running"], 1)

    def test_native_rows_are_listed_per_job_and_bounded(self):
        out = summary([record("a"), record("a"), record("b"), record("m")], listing(managed("m")))
        row = {"deviceLabel": "Desktop", "provider": "claude", "state": "running"}
        self.assertEqual((out["nativeJobs"], out["nativeJobsOmitted"]), ([row, row], 0))
        many = summary([record(f"s{n}") for n in range(57)], listing())
        self.assertEqual((len(many["nativeJobs"]), many["nativeJobsOmitted"], many["running"]), (50, 7, 57))
        self.assertEqual(summary([record("a")], None, {"ok": False})["nativeJobs"], [])

    def test_public_block_carries_no_identity(self):
        hosts = [{"host": "srv-secret", "label": SECRET, "online": True}]
        out = summary([record("session-secret")], listing(hosts=hosts))
        text = json.dumps(out)
        for private in ("srv-", "session-secret", SECRET):
            self.assertNotIn(private, text)


class Store(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        patcher = mock.patch.dict(os.environ, {"XDG_RUNTIME_DIR": self.temp.name})
        patcher.start()
        self.addCleanup(patcher.stop)

    def hook(self, payload, provider="codex"):
        raw = payload if isinstance(payload, bytes) else json.dumps(payload).encode()
        with mock.patch.object(native.sys, "stdin", mock.Mock(buffer=io.BytesIO(raw))), \
                mock.patch.object(native.sys, "stdout", new_callable=io.StringIO) as out:
            self.assertEqual(native.main(["hook", "--provider", provider]), 0)
            return out.getvalue()

    def test_hook_stores_private_metadata_only(self):
        self.assertEqual(self.hook({"hook_event_name": "UserPromptSubmit", "session_id": "s1",
                                    "prompt": SECRET, "cwd": SECRET, "tool_input": SECRET}), "")
        directory = native.state_dir()
        self.assertEqual(directory.stat().st_mode & 0o777, 0o700)
        files = list(directory.glob("*.json"))
        self.assertEqual(files[0].stat().st_mode & 0o777, 0o600)
        for path in directory.iterdir():
            self.assertNotIn(SECRET, path.read_text())
        records, sources = native.read_hooks(directory, records_now := files[0].stat().st_mtime)
        self.assertEqual((records[0]["state"], sources["codex"], sources["antigravity"]),
                         ("active", "ok", "no_observations"))
        self.assertEqual(native.read_hooks(directory, records_now + 90000)[0], [])
        self.assertEqual(list(directory.glob("*.json")), [])

    def test_malformed_private_record_cannot_break_snapshot_or_retain_extra_fields(self):
        self.hook({"hook_event_name": "UserPromptSubmit", "session_id": "s1"})
        directory = native.state_dir()
        path = next(directory.glob("*.json"))
        data = json.loads(path.read_text())
        path.write_text(json.dumps({**data, "prompt": SECRET, "cwd": SECRET, "token": SECRET}))
        self.assertNotIn(SECRET, json.dumps(native.load_record(path)))
        self.hook({"hook_event_name": "Stop", "session_id": "s1"})
        self.assertNotIn(SECRET, path.read_text())
        path.write_text(json.dumps({**data, "provider": ["not hashable"]}))
        self.assertEqual(native.read_hooks(directory, NOW)[0], [])
        path.write_text(json.dumps(data))
        path.chmod(0o644)
        self.assertIsNone(native.load_record(path))

    def test_hook_never_fails_or_decides(self):
        self.assertEqual(self.hook(b"not json " + SECRET.encode()), "")
        self.assertEqual(self.hook(b"x" * (native.MAX_INPUT + 2), "antigravity"), "{}\n")

    def test_empty_runtime_after_reboot_is_unknown(self):
        records, sources = native.read_hooks(native.state_dir(), NOW)
        out = summary(records, listing(), sources={**sources, "claude": "ok"})
        states = {c["provider"]: c["native"] for c in out["coverage"]}
        self.assertEqual((states["codex"], states["antigravity"]), ("unknown", "unknown"))

    def test_shared_directory_is_rejected(self):
        directory = native.state_dir()
        directory.mkdir(mode=0o755)
        directory.chmod(0o755)
        self.assertEqual(native.read_hooks(directory, NOW)[1]["codex"], "error")


def reply(*states, label="Laptop", **extra):
    rows = [{"provider": "claude", "state": s} for s in states]
    return {"version": 1, "ok": True, "deviceLabel": label, "nativeRunning": states.count("running"),
            "nativeWaiting": states.count("waiting"), "nativeWithheld": 0, "nativeJobsOmitted": 0,
            "nativeJobs": rows,
            "coverage": [{"provider": p, "native": "partial" if p == "claude" else "unknown",
                          "reason": "surfaces_unverified" if p == "claude" else "no_hook_data"}
                         for p in native.PROVIDERS], **extra}


class Peer(unittest.TestCase):
    HOSTS = [{"host": "srv-far", "label": "laptop", "online": True}]

    def activity(self, hosts=HOSTS, sessions=(), complete=("srv-local", "srv-far"), records=()):
        return summary(list(records), listing(*sessions, hosts=hosts, complete=complete))

    def merged(self, data, **kwargs):
        peer = native.parse_peer(data, "Laptop") if data else None
        out = native.merge_peer(self.activity(**kwargs), "Laptop", peer)
        return out, [d for d in out["devices"] if d["label"] == "Laptop"]

    def test_counts_merge_into_one_named_row(self):
        out, rows = self.merged(reply("running", "waiting"), sessions=[managed("m", host="srv-far")],
                                records=[record("a")])
        self.assertEqual((len(rows), rows[0]["running"], rows[0]["waiting"]), (1, 2, 1))
        self.assertEqual((out["nativeRunning"], out["nativeWaiting"]), (2, 1))
        self.assertEqual([j["deviceLabel"] for j in out["nativeJobs"]], ["Laptop", "Desktop", "Laptop"])
        self.assertEqual([c["reason"] for c in out["coverage"] if c["device"] == "Laptop"],
                         ["surfaces_unverified", "no_hook_data", "no_hook_data"])

    def test_separate_snapshots_never_accumulate_peer_counts(self):
        data = reply("running")
        a, _ = self.merged(data)
        b, _ = self.merged(data)
        self.assertEqual(a, b)
        self.assertEqual(a["nativeRunning"], 1)
        offline, rows = self.merged(None)
        self.assertEqual(offline["nativeRunning"], 0)
        self.assertIsNone(rows[0]["running"])

    def test_verified_zero_and_unknown(self):
        self.assertEqual(self.merged(reply())[1][0]["running"], 0)
        for data, complete in ((None, ("srv-local", "srv-far")), (None, ("srv-local",)),
                               (reply(nativeWithheld=1), ("srv-local", "srv-far")),
                               (reply(), ("srv-local",))):
            self.assertIsNone(self.merged(data, complete=complete)[1][0]["running"])

    def test_offline_peer_without_paseo_row(self):
        out, rows = self.merged(None, hosts=[])
        self.assertEqual((rows[0]["online"], rows[0]["running"], out["running"]), (False, None, 0))
        self.assertEqual(len(self.merged(reply("running"), hosts=[])[1]), 1)
        self.assertIsNone(self.merged(reply(), hosts=[])[1][0]["running"], "its Paseo jobs are unseen")

    def test_multiple_hosts(self):
        hosts = self.HOSTS + [{"host": "srv-x", "label": "", "online": True}]
        out, rows = self.merged(reply("running"), hosts=hosts)
        self.assertEqual([d["label"] for d in out["devices"]], ["Desktop", "Laptop", "Remote"])
        twins = self.HOSTS + [{"host": "srv-twin", "label": "laptop", "online": True}]
        out, rows = self.merged(reply("running"), hosts=twins)
        self.assertEqual(([r["running"] for r in rows], out["running"]), ([0, None], 1))

    def test_bound(self):
        data = reply(*["running"] * 40)
        out = native.merge_peer(self.activity(records=[record(f"s{n}") for n in range(30)]),
                                "Laptop", native.parse_peer(data, "Laptop"))
        self.assertEqual((len(out["nativeJobs"]), out["nativeJobsOmitted"], out["running"]), (50, 20, 70))

    def test_reply_is_rebuilt_from_allowlist(self):
        data = reply("running", sessionId=SECRET, token=SECRET, cwd=SECRET, hostname=SECRET)
        data["nativeJobs"][0].update(title=SECRET, prompt=SECRET, path=SECRET, deviceLabel=SECRET)
        for entry in data["coverage"]:
            entry.update(device=SECRET, credential=SECRET, sessionId=SECRET)
        self.assertNotIn(SECRET, json.dumps(native.parse_peer(data, "Laptop")))
        self.assertEqual(set(native.parse_peer(data, "Laptop")),
                         {"nativeRunning", "nativeWaiting", "nativeWithheld", "nativeJobsOmitted",
                          "nativeJobs", "coverage"})
        self.assertEqual(set(native.parse_peer(data, "Laptop")["coverage"][0]),
                         {"device", "provider", "native", "reason"})
        for bad in (None, [], {}, reply(label="Desktop"), reply(ok=False), reply(nativeRunning=1),
                    reply(nativeRunning=True), reply("idle"), reply(coverage=[]),
                    reply(coverage=[*reply()["coverage"], {"provider": ["not hashable"]}]),
                    reply(coverage=[*reply()["coverage"], reply()["coverage"][0]]),
                    reply("running", nativeJobs=[{"provider": "x", "state": "running"}])):
            self.assertIsNone(native.parse_peer(bad, "Laptop"), bad)

    def test_deeply_nested_peer_json_is_unknown_not_snapshot_failure(self):
        with mock.patch.object(native, "bounded_output", return_value=b"[" * 60000):
            peer = native.fetch_peer({"address": "100.64.0.2", "label": "Laptop"})
        self.assertIsNone(peer)
        out = native.merge_peer(self.activity(records=[record("local")]), "Laptop", peer)
        self.assertEqual(out["running"], 1)
        self.assertIsNone(out["devices"][1]["running"])

    def test_config_is_strict(self):
        with tempfile.TemporaryDirectory() as temp:
            path = Path(temp) / "activity.json"

            def load(peer, own="Desktop", mode=0o600):
                path.write_text(json.dumps({"deviceLabel": own, "peer": peer}))
                path.chmod(mode)
                return native.peer_config(path)

            good = {"address": "100.64.0.2", "label": "Laptop"}
            self.assertEqual(load(good), good)
            self.assertEqual(load({**good, "user": "someone"})["user"], "someone")
            for change in ({"address": "192.168.1.2"}, {"address": "laptop.local"},
                           {"address": "-oProxyCommand=x"}, {"address": "100.64.0.2;id"},
                           {"label": "Desktop"}, {"label": "x"}, {"user": "-x"},
                           {"user": "a b"}, {"command": "id"}):
                self.assertIsNone(load({**good, **change}), change)
            for mode in (0o644, 0o640, 0o622):
                self.assertIsNone(load(good, mode=mode), oct(mode))
            self.assertEqual(load(good, mode=0o600), good)
            self.assertIsNone(load(good, own="This device"))
            path.write_text("{broken")
            self.assertIsNone(native.peer_config(path))

    def test_fixed_strict_command(self):
        argv = native.peer_argv({"address": "100.64.0.2", "label": "Laptop"})
        self.assertIn("StrictHostKeyChecking=yes", argv)
        self.assertIn("BatchMode=yes", argv)
        self.assertEqual(argv[-3:], ["--", "100.64.0.2", native.PEER_COMMAND])
        self.assertTrue(native.PEER_COMMAND.endswith(" native-local"))

    def test_transport_is_bounded(self):
        run = native.bounded_output
        self.assertEqual(run(["printf", "ok"], 2, 10), b"ok")
        self.assertIsNone(run(["false"], 2, 10))
        self.assertIsNone(run(["sleep", "5"], 0.2, 10))
        self.assertIsNone(run(["head", "-c", "100000", "/dev/zero"], 2, 1000))
        self.assertIsNone(run(["/nonexistent"], 2, 10))

    def test_native_local_never_recurses(self):
        status = {"serverId": "srv-local"}
        with mock.patch.object(paseo, "find_cli", return_value="/fake"), \
                mock.patch.object(paseo, "run_cli", return_value=status), \
                mock.patch.object(paseo, "start_peer") as peer, \
                mock.patch.object(paseo, "load_native") as load_fake, \
                mock.patch.object(paseo, "paseo_sessions", return_value=listing(managed("a"))) as sessions:
            fake = load_fake.return_value
            fake.read_native.return_value = ([record("a"), record("b")],
                                             {p: "ok" for p in native.PROVIDERS})
            fake.summarize, fake.local_label.return_value = native.summarize, "Laptop"
            out = paseo.native_local()
            peer.assert_not_called()
            fake.peer_config.assert_not_called()
            sessions.assert_called_once_with("/fake", status, local_only=True)
            self.assertIsNotNone(native.parse_peer(out, "Laptop"))
            self.assertEqual(out["nativeRunning"], 1)
            sessions.return_value = None
            self.assertEqual(paseo.native_local(), {"version": 1, "ok": False})


class Adapter(unittest.TestCase):
    def run_snapshot(self, **kwargs):
        replies = {"ls": [{"id": "p1", "provider": "claude/x", "status": "running"}],
                   "permit": [], "host": [],
                   "status": {"serverId": "srv-local", "connectedDaemon": "reachable",
                              "ownerEndpoint": "/fake.sock"}}
        fake = mock.Mock()
        fake.read_native.return_value = ([record("a"), record("b")],
                                         {p: "ok" for p in native.PROVIDERS})
        fake.summarize = native.summarize
        fake.local_label.return_value = "Desktop"
        fake.peer_config.return_value = None
        with mock.patch.object(paseo, "find_cli", return_value="/fake"), \
                mock.patch.object(paseo, "run_cli", lambda c, args, t: replies[args[0]]), \
                mock.patch.object(paseo, "load_native", return_value=fake), \
                mock.patch.object(paseo, "paseo_sessions", return_value=listing(managed("a"))):
            return paseo.snapshot(**kwargs), fake

    def test_existing_fields_are_unchanged_and_activity_is_opt_in(self):
        plain, fake = self.run_snapshot()
        self.assertNotIn("activity", plain)
        fake.read_native.assert_not_called()
        extended, _ = self.run_snapshot(native=True)
        activity = extended.pop("activity")
        self.assertEqual(extended, plain)
        self.assertEqual((activity["running"], activity["nativeRunning"]), (2, 1))

    @unittest.skipUnless(shutil.which("node"), "node is required")
    def test_sdk_session_listing(self):
        script = """
import { collectSessions } from %s;
const agent = (sessionId, extra = {}) => ({ agent: { provider: "antigravity", status: "idle",
    persistence: { sessionId }, ...extra } });
const page = entries => ({ agents: { list: async () => ({ entries, pageInfo: { hasMore: false } }) } });
const api = {
    hosts: {
        list: async () => ({ self: { serverId: "me" }, hosts: [
            { serverId: "far", label: "Laptop", enabled: true, status: "online" }] }),
        client: async () => { throw new Error("down"); },
    },
    ...page([agent('plugin:{"version":1,"data":{"sessionId":"u1"}}'),
        agent("plugin:{broken"), agent("c1", { status: "running", title: "SECRET-MARKER" }),
        agent("gone", { status: "closed" })]),
};
const local = await collectSessions(api, "me", true);
if (local.hosts.length || local.complete.join() !== "me") process.exit(1);
console.log(JSON.stringify(await collectSessions(api, "me")));
""" % json.dumps((SCRIPTS / "paseo-host-activity.mjs").as_uri())
        proc = subprocess.run(["node", "--input-type=module", "-e", script],
                              capture_output=True, text=True, timeout=20, check=True)
        result = json.loads(proc.stdout)
        self.assertEqual([s["ids"] for s in result["sessions"]], [["u1"], [], ["c1"]])
        self.assertEqual(result["complete"], ["me"])
        self.assertNotIn(SECRET, proc.stdout)


if __name__ == "__main__":
    unittest.main()
