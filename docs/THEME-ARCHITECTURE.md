# Universal themes: Phase 1 foundation

Status: implemented foundation, awaiting manual installation/acceptance. No deployment,
restart, commit or integration was performed. Base: stable main
`c861f49e3781380e05f56f589f8f415a13337ce1`.

## Implemented data flow

`themes/*.json -> scripts/theme_model.py catalog -> ThemeManager -> Theme -> shared styles`

`Flags.useThemeColors + visualThemeId -> wallpaper.sh -> wallcolors.py -> existing consumers`

Python's standard-library validator is the single production validator, shared by
catalog discovery and palette generation. QML receives validated JSON through one
short-lived read-only catalog process. No new daemon, executable theme, plugin
framework, arbitrary layout language or import path is introduced. Only Sparrow
Default is selectable. Arrakis, Backrooms and Bleach are design specifications in
THEME-DESIGN-CONTRACTS.md, not partially implemented themes.

## Schema and presentation contracts

`theme-v1.schema.json` is the machine-readable contract; `theme_model.validate`
enforces it at runtime without a JSON-schema package dependency. Definitions have
schemaVersion/themeApi 1, a filename-matching stable ID, display name, positive
revision, complete tokens, registered variants, one complete authored RGB palette,
and a null reserved wallpaper field. Unknown fields/versions/variants, unsafe IDs,
missing roles, non-finite or out-of-bound metrics, and symlink/oversized definitions
are rejected. Core authored text/background role pairs must reach contrast 4.5:1;
this semantic check supplements JSON Schema and does not replace rendered-state
contrast acceptance (opacity, artwork, disabled text and overlays). Names must also contain a non-whitespace character. Manifest files
are limited to 64 KiB. Only the installed bundled directory is scanned.

- Typography roles: body, heading, numeric; each has family, size, weight, tracking.
  Existing saved installed font preference wins. Missing theme body font falls back
  to Inter Black. Separate heading/numeric family renderers are future work.
- Geometry: small/tile radii, Settings row radius and header height. Spacing:
  Settings row padding and icon gap. Unconsumed fields are reserved foundation
  contracts, not claims that every surface has migrated.
- Motion: fast, standard, morph, shapeshift and glide presentation durations.
  Motion reads these roles with the exact existing Default values. Existing
  reduced-motion multiplier stays intact. Behavioral deadlines (notification
  expiry, recording countdown, confirmation holds, scan timeouts) are not tokens.
- Variant slots: pill, launcher, settings, notification, controls. Only `default`
  is registered in API 1. Adding a designed variant requires reviewed bundled QML
  and an explicit registry/API contract update; a string is never a QML URL.
- Palette roles use the complete existing Material-role vocabulary. Legacy Theme
  aliases and Canvas string colors still come from Dyn. A single canonical
  palette feeds shell, lock metadata, Niri colors, Kitty, GTK and icons.

Only Settings header metrics/heading and Settings row radius migrate in Phase 1,
plus shared presentation durations. Pill geometry, masks, fullscreen/reveal rules,
launcher layout, notification layout and actions remain stable source. Appearance
adds two compact rows; this additive page height change is intentional.

Future delegates consume content/state and emit existing semantic intents. Shared
controllers retain queries, selections, scroll/edit state and backend ownership.
Do not put another network scanner, launcher, notification server or settings
writer inside a theme. Any later Pill geometry contract must supply both painted
and interaction bounds to shell reservation/mask calculations together.

## Independent preferences and persistence

Existing `flags.json` remains the preference owner. Two fields are added:

- `visualThemeId`: `sparrow-default` when absent.
- `useThemeColors`: false when absent, for both upgrades and clean starts.

Visual selection never changes useThemeColors, paletteMode, paletteVariant,
appearanceMode, font, monitor preferences or any functional setting. Theme colors
On chooses the selected definition's authored palette. Off resumes the existing
Static/Dynamic pipeline using the saved style and appearance mode. The controls
remain available while On, labeled as saved source preferences. They never alter
the selected visual identity. Static remains the original flame-seed Tonal Spot
Dark path; Dynamic remains Matugen wallpaper source/style/Auto-Dark-Light.

Default's authored palette is a checked-in snapshot of the existing static seed
`#e0563b`, Matugen 4.2 Tonal Spot Dark. This palette is used only after an explicit
On selection. Stable's saved Dynamic palette is not replaced on upgrade.

Preferences use same-directory atomic FileView writes and block until the tiny
write completes, avoiding watched asynchronous writes replaying an older rapid
edit. Save failures surface in Appearance. This is not a compare-and-swap solution
for simultaneous writes from independent shell/idle instances: the existing
whole-file Flags ownership model still applies. No extra preference database or
migration that overwrites existing palette fields is added.

## Validation and recovery

Discovery always supplies an independent embedded recovery Default, even if the
bundle is absent or malformed. Tests require it to match the shipped definition.
Invalid definitions are omitted and diagnostic text is shown. An unavailable
saved ID resolves to Default without rewriting the requested ID; a later install
can restore it. A user attempting to select an unavailable ID is rejected.
Before/if catalog startup fails, Theme's preexisting literal Default metrics and
Dyn fallback remain usable. Catalog failures are visible, not silently hidden.

ThemeManager owns the debounced Appearance recolor request formerly located in
Appearance.qml. Requests arriving during a recolor coalesce and run after it
completes; no running writer is killed. All actual color generation still runs
through wallpaper.sh's existing lock and wallcolors.py. Wallpaper/random/startup
callers use that same lock and writer. No dependency on the unfinished Shared
Action Engine or Modes branch exists.

A requested theme palette uses the existing required-consumer validation and
fan-out rather than recoloring only QML. User-owned preference-file symlinks remain readable; symlinked theme definitions
are rejected. Invalid preference JSON fails before
consumer writes. Startup regenerates while theme colors are enabled (one normal
startup/output-restore request), ensuring authored palettes cannot use a stale
Dynamic cache. Theme palette caching by revision/hash is deferred.

This phase does not implement preview/apply/cancel, a cross-consumer journal or
a rollback watchdog. Selection/toggle is immediate, using existing appearance
semantics. Failure reports that colors may be partially applied; the previous
palette preferences are retained and toggling Off/retrying is available. Niri,
palette JSON, Kitty, GTK and icons remain non-atomic as a group. Running GTK apps
may need reopening. Do not describe this as a transaction or verified pixels.

## Ownership and deferred integrations

Portable manifests and reviewed presentation QML belong in source. Preferences
belong in state; generated palette/thumbnail output belongs in cache. Personal
wallpapers, monitor discovery, secrets and installed runtime are not inputs to Git.

Themes do not change wallpapers in Phase 1. Existing global/per-output choices,
random behavior and library are untouched. Future theme wallpapers are optional,
licensed recommendations with explicit user opt-in and per-monitor overrides.

Niri support is limited to the existing generated-colors transaction. No root
config, Look fragment, include arrangement, binds, display modes/positions, input,
workspace policy or user rules change. Theme geometry overrides in Niri require
a later constrained adapter with explicit precedence and preservation of Look
values. No theme-supplied KDL is accepted.

Accessibility and per-output scale/user font remain higher-priority user choices.
The existing reduced-motion behavior is preserved, not claimed complete. Later
variants must provide visible focus, non-color state cues, readable errors,
contrast-checked text, practical targets, long-text handling and suppressed
unnecessary looping motion. Lock authentication and WlSessionLock remain owned by
ScreenLock; no lock redesign or authentication-path change occurs here.

Future Modes can call one theme owner with an installed ID. They must not write
individual palette/Flags/Niri consumers. Theme Maker/import/export, gallery,
asset loading, automation, full lock migration and broad Niri styling are deferred.

## Validation and manual acceptance

Run from the canonical checkout:

```
PYTHONDONTWRITEBYTECODE=1 python -m unittest discover -s tests/themes -v
PYTHONDONTWRITEBYTECODE=1 python -m unittest discover -s quickshell/sparrow/scripts -p test_wallcolors.py -q
PYTHONDONTWRITEBYTECODE=1 python -m unittest discover -s installer -p test_wallpaper_runtime.py -q
/usr/lib/qt6/bin/qmllint -I /usr/lib/qt6/qml quickshell/sparrow/Singletons/ThemeManager.qml quickshell/sparrow/Singletons/Theme.qml quickshell/sparrow/Singletons/Motion.qml quickshell/sparrow/Singletons/Flags.qml quickshell/sparrow/Appearance.qml quickshell/sparrow/SettingsHeader.qml quickshell/sparrow/SettingsRow.qml
bash -n quickshell/sparrow/scripts/wallpaper.sh
git diff --check
```

Recorded Phase 1 results: foundation 9 tests (8 passed, 1 optional JSON-Schema
library check skipped because jsonschema is not installed); existing palette 13
passed; existing wallpaper runtime 3 passed. The runtime manifest/contrast validator
and schema JSON parsing were tested without optional dependencies. Qt 6.12 lint
exited 0 with the same 10 Flags adapter/unqualified-access warnings present in the
verified stable installed reference. Shell syntax and Git whitespace checks passed.
Use the explicit Qt 6 path above: `/usr/bin/qmllint` on this host is an older tool.

QML tests start a minimal offscreen Quickshell harness with temporary HOME/XDG,
no desktop session bus/socket, the five relevant singleton files, and a harmless
wallpaper recorder. These are isolated runtime checks, not live visual tests.
The full shell is never started by the tests. Existing palette tests isolate
consumer files and substitute live reload/signaling commands.

After Tadej manually installs this uncommitted branch, compare Default's Pill,
launcher, Settings, mixer and notifications against THEME-BASELINE.md. Appearance
should add Visual theme and Use theme colors, initially Off. Record existing
Static/Dynamic/style/mode choices; turn theme colors On, then Off; confirm those
choices and wallpaper survive. Change saved source/style while On, then turn Off
and confirm the new saved source is used. Repeat rapidly and reopen Settings;
check error feedback and no stale recolor. Verify font/scale/reduced motion,
keyboard rows, hover reveal, fullscreen video/game suppression and all monitors.
Only Default is available; a second visual identity is not a Phase 1 test target.

Phase 2 should first prove reviewed Pill/launcher/Settings/notification variants
with Arrakis, preserving these contracts, before extending the collection. Do not
start Phase 2 until the foundation's manual acceptance and feedback are complete.
