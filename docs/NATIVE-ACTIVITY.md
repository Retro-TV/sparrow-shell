# Agent activity outside Paseo

`paseo-status.py snapshot --native [--detail]` returns the existing snapshot
plus an optional `activity` block. Without `--native` the output is unchanged.
Existing `running`, `waiting`, `localRunning`, `remote*`, `partial` and
`activityJobs` keep their Paseo-only meaning.

## Snapshot contract

| Field | Meaning |
| --- | --- |
| `activity.running`, `waiting` | Paseo jobs plus unmatched native jobs. `null` when Paseo exists but cannot be read. |
| `nativeRunning`, `nativeWaiting` | The native share of those totals. |
| `nativeJobs[]` | One `{deviceLabel, provider, state}` per counted native job; `provider` is `claude`, `codex` or `antigravity`, `state` is `running` or `waiting`. At most 50, with no identity, so rows are not openable. Codex and Antigravity rows may add `modelId` and `modelLabel` only for exact allowlisted catalog models; otherwise the row keeps the generic source name. |
| `nativeJobsOmitted` | Counted native jobs beyond that bound. |
| `nativeWithheld` | Active native jobs not counted because Paseo identity was unverifiable. |
| `nativePeerUnavailable` | Present and true when a configured peer did not return a usable native snapshot. |
| `partial` | Always `true` for now because native surfaces have limited coverage. The panel’s Tracked activity control opens per-source diagnostics. Missing tracked jobs and stale or unavailable sources have separate warnings. |
| `paseoPartial` | Paseo's own coverage is incomplete. |
| `devices[]` | `{label, online, running, waiting, partial}`. `null` counts mean unknown, not zero. |
| `coverage[]` | `{device, provider, native: "partial"\|"unknown", reason}`. |

`label` is `Desktop`, `Laptop`, `This device` or `Remote`. Set the local one in
`~/.config/sparrow/activity.json`: `{"deviceLabel": "Desktop"}`. Remote labels
come from the Paseo host registry only when they are `desktop`, `laptop` or
`sparrow`. The block holds no session IDs, hostnames, paths or titles.

`reason` is one of `surfaces_unverified`, `no_hook_data`, `not_installed`,
`source_unavailable`, `stale_observation`, `historical_stale_observation`,
`paseo_identity_unverified`,
`no_remote_feed`.

## Deduplication

A job's key is host, provider and provider session ID. Paseo's IDs come from
the SDK's `persistence.sessionId` and `runtimeInfo.sessionId`, including the
`plugin:{…}` wrapper used for Antigravity. A matched job follows Paseo's state.
A native job is counted only if the host's Paseo listing was complete and every
Paseo job of that provider has an ID. Otherwise it is withheld.

## Supported surfaces

| Surface | Coverage |
| --- | --- |
| Claude Code sessions listed by `claude agents --json` | Collected. `busy`, `idle`; `waiting` accepted but not live-verified. |
| Claude Desktop Code tab | Can be counted when it exposes a native Claude session to the CLI; not guaranteed for every build. |
| Codex CLI | Lifecycle verified with opt-in trusted hooks, on two separate machines. |
| Antigravity CLI | Lifecycle verified with opt-in hooks, including a concurrent native job on a peer and a Paseo job locally. |
| ChatGPT Desktop local Work/Codex tasks and Antigravity GUI | Official lifecycle hooks support local Desktop Work and Antigravity App. Real GUI compatibility is not yet live-verified. |
| Claude Desktop Chat/Cowork, ChatGPT Chat, cloud tasks | Not detectable. |
| Native jobs on one configured peer | Collected over SSH (below). Other machines report `no_remote_feed`. |

Other limits: a short-lived internal agent that Paseo does not list could be
counted as native. Native model names use only allowlisted root-turn hook metadata
(`model` from Codex user-prompt events, `modelName` from Antigravity root events).
Unknown IDs, old records and Claude Code sessions keep the generic source name.
Cloud-orchestrated personal Work cannot use these local hooks. Native collection
runs only when Paseo integration is enabled.
See the [Codex hook contract](https://learn.chatgpt.com/docs/hooks) and
[Antigravity hook contract](https://antigravity.google/docs/hooks/). New model IDs
remain generic until the exact provider catalog is updated; do not infer them
from private session data. The QML catalog is verified against the Python catalog.

The shared Paseo `activityJobs` cap is now 50 (previously 12), with
`activityJobsOmitted` counting the rest. `nativeJobs` has its own cap of 50.

## Peer (optional, private)

Add to `~/.config/sparrow/activity.json` (mode 0600; any group or world permission disables the peer):

    {"deviceLabel": "Desktop", "peer": {"address": "<tailscale IPv4>", "label": "Laptop"}}

`user` is optional. The address must be in 100.64.0.0/10, the labels must be
`Desktop` and `Laptop`, and unknown keys disable the peer. `snapshot --native`
then runs one fixed `ssh` command (batch mode, strict host keys, no forwarding,
4.5 s limit, 64 KiB limit) calling `paseo-status.py native-local` in the peer's
installed runtime. That mode reads only its own host and never reads the peer
setting, so two configured machines cannot recurse.

The reply carries counts, provider, state, optional catalog model and coverage;
no session IDs, titles or paths.
The peer deduplicates against its own Paseo daemon. Its native jobs are added to
the totals and to its device row. An unreachable, old or unverifiable peer adds
nothing: coverage says `source_unavailable` and a zero in its row becomes
`null`. Totals stay a lower bound (`partial`). The Pill does not show per-device
rows, so it does not flag an unreachable peer.

## Optional provider hooks (not auto-installed)

The Sparrow installer does **not** change provider settings, sign in, store
credentials, grant hook trust, or register any global hooks. On a device
where you want native tracking, use the provider's normal configuration UI or
configuration file. Back up your existing hook file and merge only the new
entries. Enable the events below and use the exact installed recorder path
for your own home directory (normally the path under `~/.config/quickshell/sparrow/scripts/`).
For example a hook command can use the current user's home:

```sh
python3 -I "$HOME/.config/quickshell/sparrow/scripts/native-activity.py" hook --provider codex
```

Use the respective provider argument and a bounded command timeout (for example 3 seconds).
Never register this as an approval or policy override. Ensure the recorder is
readable by your user and write access to it is restricted to that user.

- [Codex hooks documentation](https://learn.chatgpt.com/docs/hooks): global hook
  events go in `~/.codex/hooks.json` (or the configured Codex home); add the
  command handler to the selected event group without replacing unrelated
  commands. In Codex, use `/hooks` to review and trust the exact commands via
  the normal trust prompt. Sparrow cannot silently trust them for you.
  A minimal *single event* example to merge, not a complete replacement:

```json
{"hooks":{"UserPromptSubmit":[{"hooks":[{"type":"command","command":"python3 -I \"$HOME/.config/quickshell/sparrow/scripts/native-activity.py\" hook --provider codex","timeout":3}]}]}}
```

- [Antigravity hooks documentation](https://antigravity.google/docs/hooks/?tab=cli):
  use the `/hooks` UI or a new named group in `~/.gemini/config/hooks.json`;
  preserve existing groups. The CLI must be signed in through its own normal
  account workflow. For tracking, register `SessionStart`, `PreInvocation`,
  `PostInvocation` and `Stop` as command handlers in a named group. A minimal
  *single event* example to merge:

```json
{"sparrow-activity":{"PreInvocation":[{"command":"python3 -I \"$HOME/.config/quickshell/sparrow/scripts/native-activity.py\" hook --provider antigravity","timeout":3}]}}
```

The examples assume shell expansion of `$HOME`; if the provider executes
commands without a shell, use your own absolute path instead. The examples
contain no credentials. Keep your actual global hook settings local and
private; to disable tracking, remove only the entries you added for Sparrow.

Use these events to start and clear native lifecycle tracking:

Command: `python3 <scripts>/native-activity.py hook --provider codex|antigravity`,
one JSON object on stdin. It always exits 0, makes no permission decision,
prints nothing for Codex and `{}` for Antigravity.

| Provider | Active | Waiting | Idle |
| --- | --- | --- | --- |
| Codex (`session_id`) | `UserPromptSubmit`, `PreToolUse`, `PostToolUse`, `PreCompact` | `PermissionRequest` | `SessionStart`, `Stop`, `Interrupt`, `SessionEnd` |
| Antigravity (`conversationId`, optional `rootConversationId`) | `PreInvocation`, `PostInvocation`, `PostToolUse`, `Stop` with `fullyIdle: false` | none | `SessionStart`, root `Stop` with `fullyIdle: true` |

Do not register Antigravity `PreToolUse`: it expects a permission decision.
The CLI lifecycle and no-op responses have been verified with opt-in hooks.
Antigravity's documented `Stop.fullyIdle` value is required; malformed values
are ignored. A child conversation can refresh its root's active observation
but cannot mark that root idle.

State is one mode-0600 file per session in `$XDG_RUNTIME_DIR/sparrow-activity/`
(mode 0700), holding provider, session ID, state and time. Without a known owner
process, `active` expires to `stale` after 10 minutes and `waiting` after 1 hour.
A tool call longer than that therefore drops out until its next event. Beyond
one hour, an expired active or waiting hook observation without owner or terminal
evidence remains unknown and appears as **Historical stale observation** in
coverage details, without an inline failure warning. This classification does
not change the stored record or its existing retention policy. Current stale
observations and source failures still warn. Codex
automatic compaction preserves the preceding turn state and observation time.

## External consumers

This repository ships the desktop shell, not a phone app or a remote status
server. External consumers may request `--native`, validate and allowlist the
`activity` block, and keep the original Paseo-only fields unchanged. Treat
unavailable per-device counts as unknown and partial totals as lower bounds.

## Test

    python3 -B tests/native_activity/test_native_activity.py
    python3 -B tests/device_health_paseo/test_device_health_paseo.py
    python3 -B tests/audio_devices/run_osd_gate.py
