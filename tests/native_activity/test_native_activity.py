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

    def test_codex_compaction_preserves_turn_and_model_until_stop(self):
        def event(name, offset, **fields):
            return native.hook_event("codex", {
                "hook_event_name": name, "session_id": "s1", **fields,
            }, NOW + offset)

        started = event("UserPromptSubmit", 0, model="gpt-6-luna")
        self.assertEqual(started["modelId"], "gpt-6-luna")
        self.assertIsNone(event("SessionStart", 1, source="compact"))
        self.assertEqual(native.current_state(started, NOW + 1), "active")
        waiting = native.reduce_event(started, event("PermissionRequest", 2))
        self.assertIsNone(event("SessionStart", 3, source="compact"))
        self.assertEqual(native.current_state(waiting, NOW + 3), "waiting")
        stopped = native.reduce_event(waiting, event("Stop", 4))
        self.assertEqual(native.current_state(stopped, NOW + 4), "idle")
        self.assertEqual(event("SessionStart", 5, source="resume")["state"], "idle")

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

    def test_stale_observation_survives_unverified_identity(self):
        out = summary([record("stale", "stale", "codex"), record("busy", "active", "codex")],
                      listing(complete=()))
        reasons = {c["provider"]: c["reason"] for c in out["coverage"]}
        self.assertEqual(reasons["codex"], "stale_observation")
        self.assertEqual(out["nativeWithheld"], 1)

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

    def test_hook_history_preserves_unknown_and_current_stale_takes_precedence(self):
        directory = native.state_dir()
        for state in ("active", "waiting"):
            native.store_event(directory, record(state, state, "antigravity", NOW))
        files = {path: path.read_bytes() for path in directory.glob("*.json")}
        at_boundary, _ = native.read_hooks(directory, NOW + 3600)
        self.assertEqual({r["state"] for r in at_boundary}, {"stale", "waiting"})
        aged, sources = native.read_hooks(directory, NOW + 3601)
        self.assertEqual([(r["state"], r["historicalStale"]) for r in aged],
                         [("unknown", True), ("unknown", True)])
        self.assertEqual({p: p.read_bytes() for p in directory.glob("*.json")}, files)
        data = summary(aged, listing(), sources={**sources, "claude": "ok"})
        self.assertEqual((data["nativeRunning"], data["nativeWaiting"], data["nativeWithheld"]), (0, 0, 0))
        self.assertEqual(next(c["reason"] for c in data["coverage"] if c["provider"] == "antigravity"),
                         "historical_stale_observation")
        current = summary(aged + [record("current", "stale", "antigravity", NOW + 2000)],
                          listing(), sources={**sources, "claude": "ok"})
        self.assertEqual(next(c["reason"] for c in current["coverage"] if c["provider"] == "antigravity"),
                         "stale_observation")
        ambiguous = summary(aged + [record("current-active", "active", "antigravity", NOW + 3500)],
                            listing(managed(None, "antigravity")), sources={**sources, "claude": "ok"})
        self.assertEqual(next(c["reason"] for c in ambiguous["coverage"] if c["provider"] == "antigravity"),
                         "paseo_identity_unverified")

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

    def test_peer_preserves_historical_stale_reason(self):
        data = reply()
        row = next(c for c in data["coverage"] if c["provider"] == "antigravity")
        row.update(native="partial", reason="historical_stale_observation")
        out, _ = self.merged(data)
        self.assertIn({"device": "Laptop", **row}, out["coverage"])

    def test_separate_snapshots_never_accumulate_peer_counts(self):
        data = reply("running")
        a, _ = self.merged(data)
        b, _ = self.merged(data)
        self.assertEqual(a, b)
        self.assertEqual(a["nativeRunning"], 1)
        offline, rows = self.merged(None)
        self.assertEqual(offline["nativeRunning"], 0)
        self.assertTrue(offline["nativePeerUnavailable"])
        self.assertNotIn("nativePeerUnavailable", a)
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
            fake.read_native.return_value = ([record("a"),
                                              {**record("b", provider="codex"), "modelId": "gpt-6-luna"}],
                                             {p: "ok" for p in native.PROVIDERS})
            fake.summarize, fake.local_label.return_value = native.summarize, "Laptop"
            out = paseo.native_local()
            peer.assert_not_called()
            fake.peer_config.assert_not_called()
            sessions.assert_called_once_with("/fake", status, local_only=True)
            peer_out = native.parse_peer(out, "Laptop")
            self.assertIsNotNone(peer_out)
            self.assertEqual(out["nativeRunning"], 1)
            self.assertEqual(out["nativeJobs"][0]["modelId"], "gpt-6-luna")
            self.assertEqual(peer_out["nativeJobs"][0]["modelLabel"], "GPT-6 Luna")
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


class Model(unittest.TestCase):
    """Synthetic model fields: exact catalog IDs only, root-owned, never leaked."""

    def hook_event(self, provider, payload, now=NOW):
        return native.hook_event(provider, payload, now)

    def load_dict(self, data):
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "record.json"
            path.write_text(json.dumps(data))
            path.chmod(0o600)
            return native.load_record(path)

    def test_known_ids_map_to_curated_labels(self):
        self.assertEqual(native.model_fields("codex", "gpt-6.3-astra"),
                         {"modelId": "gpt-6.3-astra", "modelLabel": "GPT-6.3 Astra"})
        self.assertEqual(native.model_fields("antigravity", "gemini-4-neon-xhigh"),
                         {"modelId": "gemini-4-neon-xhigh", "modelLabel": "Gemini 4 Neon (xhigh)"})
        self.assertEqual(native.model_fields("antigravity", "gemini-3.6-flash-medium"),
                         {"modelId": "gemini-3.6-flash-medium",
                          "modelLabel": "Gemini 3.6 Flash (medium)"})
        self.assertEqual(native.model_fields("antigravity", "claude-sonnet-5-5-high")["modelLabel"],
                         "Claude Sonnet 5.5 (high)")

    def test_effort_suffixes_follow_verified_variants_only(self):
        self.assertEqual(native.model_fields("antigravity", "gemini-4-carbon-xhigh"), {})
        self.assertEqual(native.model_fields("antigravity", "claude-opus-5-5-xhigh"), {})
        self.assertEqual(native.model_fields("antigravity", "gemini-helium-xhigh")["modelId"],
                         "gemini-helium-xhigh")
        self.assertEqual(native.model_fields("antigravity", "gemini-pro-orchestrator-xhigh"), {})
        self.assertEqual(native.model_fields("antigravity", "gemini-pro-orchestrator-neon-low"), {})
        self.assertEqual(native.model_fields("codex", "gpt-6.3-astra-high"), {})

    def test_unknown_malformed_and_cross_provider_values_fall_back(self):
        bad = [None, 5, ["gpt-6-sol"], {"id": "gpt-6-sol"}, "", "gpt-7", "gpt-6-sol ",
               "gemini-4-neon-ultra", "gemini-4-neon/../x", "GPT-6-SOL", "claude-opus-5-5"]
        for value in bad:
            self.assertEqual(native.model_fields("codex", value), {}, value)
        self.assertEqual(native.model_fields("antigravity", "gpt-6-sol"), {})
        self.assertEqual(native.model_fields("codex", "gemini-helium"), {})
        self.assertEqual(native.model_fields("claude", "claude-opus-5-5"), {})
        self.assertEqual(native.model_fields(None, "gpt-6-sol"), {})

    def test_hook_reads_provider_specific_field_only(self):
        codex = self.hook_event("codex", {"hook_event_name": "UserPromptSubmit", "session_id": "s1",
                                          "model": "gpt-6-sol", "modelName": "gemini-helium"})
        self.assertEqual(codex["modelId"], "gpt-6-sol")
        anti = self.hook_event("antigravity", {"hook_event_name": "PreInvocation",
                                               "conversationId": "r1", "model": "gpt-6-sol",
                                               "modelName": "gemini-helium"})
        self.assertEqual(anti["modelId"], "gemini-helium")
        mismatch = self.hook_event("codex", {"hook_event_name": "PostToolUse", "session_id": "s1",
                                             "modelName": "gemini-helium"})
        self.assertNotIn("modelId", mismatch)

    def test_malicious_model_values_never_leave_the_module(self):
        event = self.hook_event("codex", {"hook_event_name": "PostToolUse", "session_id": "s1",
                                          "model": SECRET})
        self.assertNotIn("modelId", event)
        self.assertNotIn(SECRET, json.dumps(event))
        rec = {**record("s1", "active", "codex"), "modelId": SECRET}
        self.assertNotIn(SECRET, json.dumps(self.load_dict(rec)))
        out = summary([{**record("s2", "active", "codex"), "modelId": "gpt-6-sol"}],
                      listing())
        self.assertEqual(out["nativeJobs"][0]["modelLabel"], "GPT-6 Sol")
        self.assertNotIn(SECRET, json.dumps(out))

    def test_child_never_overwrites_root_model(self):
        root = self.hook_event("antigravity", {"hook_event_name": "PreInvocation",
                                               "conversationId": "r1", "modelName": "gemini-4-neon"})
        child = self.hook_event("antigravity", {"hook_event_name": "PreInvocation",
                                                "conversationId": "c1", "rootConversationId": "r1",
                                                "modelName": "gemini-helium"}, NOW + 1)
        state = native.reduce_event(native.reduce_event(None, root), child)
        self.assertEqual(state["sessionId"], "r1")
        self.assertEqual(state["modelId"], "gemini-4-neon")
        self.assertEqual(state["state"], "active")

    def test_child_before_parent_stays_generic_until_root_reports(self):
        child = self.hook_event("antigravity", {"hook_event_name": "PreInvocation",
                                                "conversationId": "c1", "rootConversationId": "r1",
                                                "modelName": "gemini-helium"})
        state = native.reduce_event(None, child)
        self.assertNotIn("modelId", state)
        root = self.hook_event("antigravity", {"hook_event_name": "Stop", "conversationId": "r1",
                                               "fullyIdle": False, "modelName": "gemini-helium"},
                               NOW + 2)
        state = native.reduce_event(state, root)
        self.assertEqual(state["modelId"], "gemini-helium")

    def test_model_switch_and_missing_root_model_replace_stale_value(self):
        steps = [("UserPromptSubmit", "gpt-6-sol"), ("PostToolUse", "gpt-6-luna"),
                 ("UserPromptSubmit", "gpt-6-luna"), ("UserPromptSubmit", None)]
        state = None
        for step, (name, model) in enumerate(steps):
            payload = {"hook_event_name": name, "session_id": "s1"}
            if model:
                payload["model"] = model
            state = native.reduce_event(state, self.hook_event("codex", payload, NOW + step))
            if step == 0:
                self.assertEqual(state["modelId"], "gpt-6-sol")
            if step == 1:
                self.assertEqual(state["modelId"], "gpt-6-sol")
            if step == 2:
                self.assertEqual(state["modelId"], "gpt-6-luna")
        self.assertIsNone(state["modelId"])
        self.assertIsNone(native.model_of("codex", state["modelId"]))

    def test_codex_child_or_ambiguous_callback_cannot_label_parent(self):
        root = self.hook_event("codex", {"hook_event_name": "UserPromptSubmit",
                                          "session_id": "s1", "model": "gpt-6-sol"})
        for name in ("PostToolUse", "PermissionRequest", "UserPromptSubmit"):
            child = self.hook_event("codex", {"hook_event_name": name,
                                               "session_id": "s1", "agent_id": "child",
                                               "model": "gpt-6-luna"}, NOW + 1)
            self.assertNotIn("modelId", child)
            self.assertEqual(native.reduce_event(root, child)["modelId"], "gpt-6-sol")
            self.assertNotIn("modelId", native.reduce_event(None, child))
        ambiguous = self.hook_event("codex", {"hook_event_name": "PostToolUse",
                                                "session_id": "s1", "model": "gpt-6-luna"}, NOW + 1)
        self.assertNotIn("modelId", ambiguous)
        self.assertEqual(native.reduce_event(root, ambiguous)["modelId"], "gpt-6-sol")

    def test_mid_turn_root_event_without_model_keeps_known_model(self):
        start = self.hook_event("antigravity", {"hook_event_name": "PreInvocation",
                                                "conversationId": "r1", "modelName": "gemini-4-neon"})
        post = self.hook_event("antigravity", {"hook_event_name": "PostToolUse",
                                               "conversationId": "r1"}, NOW + 1)
        self.assertEqual(native.reduce_event(start, post)["modelId"], "gemini-4-neon")

    def test_legacy_records_and_peers_without_model_decode_unchanged(self):
        legacy = {"provider": "codex", "sessionId": "s1", "observedAt": NOW, "state": "active"}
        self.assertEqual(self.load_dict(legacy), legacy)
        out = summary([record("s1", "active", "codex")], listing())
        self.assertEqual(set(out["nativeJobs"][0]), {"deviceLabel", "provider", "state"})
        data = reply("running")
        self.assertEqual(set(native.parse_peer(data, "Laptop")["nativeJobs"][0]),
                         {"deviceLabel", "provider", "state"})

    def test_peer_model_requires_matching_catalog_label(self):
        data = reply("running")
        job = data["nativeJobs"][0]
        job.update(provider="antigravity", modelId="gemini-helium", modelLabel="Gemini Helium")
        self.assertEqual(native.parse_peer(data, "Laptop")["nativeJobs"][0]["modelLabel"],
                         "Gemini Helium")
        for label in ("Gemini 4 Neon", "<img src=x>", 5, None):
            job.update(modelLabel=label)
            row = native.parse_peer(data, "Laptop")["nativeJobs"][0]
            self.assertNotIn("modelId", row, label)
            self.assertNotIn("modelLabel", row, label)
        job.update(modelId="gemini-helium-ultra", modelLabel="Gemini Helium")
        self.assertEqual(set(native.parse_peer(data, "Laptop")["nativeJobs"][0]),
                         {"deviceLabel", "provider", "state"})
        job.update(modelId=SECRET, modelLabel=SECRET)
        self.assertNotIn(SECRET, json.dumps(native.parse_peer(data, "Laptop")))

    def test_dedupe_keeps_counts_and_latest_model_per_session(self):
        older = {**record("s1", "active", "codex", NOW), "modelId": "gpt-6-sol"}
        newer = {**record("s1", "active", "codex", NOW + 5), "modelId": "gpt-6-luna"}
        other = {**record("s2", "waiting", "codex", NOW), "modelId": "gpt-6-sol"}
        out = summary([older, newer, other], listing())
        self.assertEqual((out["nativeRunning"], out["nativeWaiting"]), (1, 1))
        labels = sorted(j["modelLabel"] for j in out["nativeJobs"])
        self.assertEqual(labels, ["GPT-6 Luna", "GPT-6 Sol"])
        mixed = summary([newer, other], listing(managed("s1", "codex")),
                        {"running": 1, "waiting": 0, "localRunning": 1, "localWaiting": 0})
        self.assertEqual((mixed["running"], mixed["nativeRunning"], mixed["nativeWaiting"]), (1, 0, 1))
        self.assertEqual([j["modelId"] for j in mixed["nativeJobs"]], ["gpt-6-sol"])

    def test_store_round_trip_clears_model_on_new_root_turn(self):
        with tempfile.TemporaryDirectory() as tmp, \
                mock.patch.dict(os.environ, {"XDG_RUNTIME_DIR": tmp}):
            directory = native.state_dir()
            native.store_event(directory, self.hook_event("codex", {
                "hook_event_name": "UserPromptSubmit", "session_id": "s1", "model": "gpt-6-sol"}))
            records, _ = native.read_hooks(directory, NOW)
            self.assertEqual(records[0]["modelId"], "gpt-6-sol")
            native.store_event(directory, self.hook_event("codex", {
                "hook_event_name": "UserPromptSubmit", "session_id": "s1", "model": "gpt-7"}, NOW + 1))
            records, _ = native.read_hooks(directory, NOW + 1)
            self.assertNotIn("modelId", records[0])


class QmlLabelMapping(unittest.TestCase):
    """The QML trust boundary accepts exactly the same catalog as the helper."""

    def test_qml_catalog_matches_python(self):
        source = (SCRIPTS.parent / "Singletons/PaseoStatus.qml").read_text()
        literal = source.split("readonly property var nativeModelCatalog: (", 1)[1]
        catalog, _ = json.JSONDecoder().raw_decode(literal)
        self.assertEqual(catalog, native.MODEL_LABELS)


if __name__ == "__main__":
    unittest.main()
