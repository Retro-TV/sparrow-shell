# Universal themes stable baseline

Source baseline: main `c861f49e3781380e05f56f589f8f415a13337ce1`.
Captured on the desktop 2026-11-07 before installing the theme branch. Every
tracked file under the installed `~/.config/quickshell/sparrow` was compared with
main and matched byte-for-byte. This verifies installed source identity, not all
live behavior. Runtime and checkout are separate directories.

## Evidence and coverage

Fresh private local screenshots are outside the repository, because they contain
personal application content and wallpaper. They are observations, never portable
installation inputs:

- `desktop-dp2.png`
- `launcher.png`
- `settings.png`
- `appearance.png`
- `mixer.png`

Read-only output discovery found 1920x1080, 2560x1440 and 3840x2160 logical
outputs, all scale 1. Fresh surface references use the 1080p output; larger-display,
fractional-scale and all-state screenshots remain manual acceptance work.
The stable IPC opened these surfaces only for capture, then closed them. No
setting, wallpaper, device value, deployment or service was changed.

`docs/assets/hero-desktop.webp` and other existing documentation images provide
historical reference, not a substitute for current source: the old Appearance
image includes a UI-scale row that stable moved to Pill settings.

No fresh notification popup was captured: none was deliberately injected into the
user session. Toast/notification behavior is recorded from source and still needs
controlled screenshots during manual acceptance. Resting/expanded Pill source
metrics are recorded in THEME-DESIGN-CONTRACTS.md; a complete motion/state screenshot
matrix has not been captured. No after-change visual parity is claimed.

## Behavioral reference to preserve

- Pill keeps its current surface priority, rest/expanded/OSD/toast/record/drop
  states, on-demand keyboard focus, click-through mask, reserve spacing, per-output
  sizing/visibility, hover reveal and active-workspace fullscreen suppression.
- Launcher keeps fuzzy/usage ranking, keyboard and pointer selection, calculator
  copy, launch handling, empty state, clipping and elision.
- Settings retains row navigation, arrows, segment cycling, toggle direction,
  numeric scrubbing, back/escape behavior, caption behavior and current controls.
- Notifications keep urgency/default and explicit expiry, persistent critical
  behavior, action activation, click-to-app and swipe/dismiss interactions.
- Shared controls retain increments, clamping, signals, hit targets and hold
  confirmation. Theming must not retime confirmation/record/notification logic.

## Default compatibility boundary

Initial defaults are visualThemeId=sparrow-default and useThemeColors=false.
All existing palette/font/output preferences retain their meanings and values.
Legacy Theme color aliases, Canvas hex strings and artist helper remain. Shared
Settings metrics and motion token defaults equal stable's literals. Appearance's
two new compact controls intentionally increase that page's height; all other
surface composition changes are deferred.

The Phase 1 branch is uninstalled. Live verification of its appearance, devices,
fullscreen behavior and timing is pending Tadej's manual installation and review.
