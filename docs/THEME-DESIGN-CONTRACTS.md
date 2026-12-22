# Universal theme design contracts

Phase 1: design specification, not implemented theme interfaces. Only Sparrow
Default ships as a selectable definition. Palette values below for the other
three themes are art-direction anchors; complete semantic-role expansion,
contrast acceptance, fonts and assets must be reviewed before implementation.

All four retain the same actions, keybinds, navigation order, focus order,
settings, hardware capability rules and interaction semantics. Theme design and
color source are independent: every composition must remain recognizable with a
blue Dynamic/Matugen palette and with the existing Static palette. No variant
may encode semantic danger, focus or disabled state solely with a signature hue.

## Sparrow Default — stable reference

- Typography: existing installed user font wins; otherwise Inter Black. Settings
  heading 10 logical px, DemiBold, 1.6 tracking; row label 12.5 DemiBold and
  secondary text 10.5. Preserve the existing hierarchy rather than normalizing it.
- Palette: existing Dynamic/Static behavior with Use theme colors Off. Explicit
  On uses the checked-in original flame seed Tonal Spot Dark snapshot; this is
  not the wallpaper-derived upgrade palette. Material role pairs stay intact.
- Geometry: resting Pill 160x38 before content/scale expansion; resting corner 18,
  open corner 22; small/tile radii 7/13; Settings row radius 9. Preserve current
  per-surface insets and size behavior. Logical sizes are scaled by current
  output-derived base scale and user scale, not copied from screenshot pixels.
- Pill: current compact clock/date, expansion, media bud, shared morphing host and
  Ame anchors. Keep the existing material/effect treatment specifically here.
- Launcher: search above one ranked list, same fuzzy/usage ordering, calculator
  row, selected application return indicator, icon/name/description arrangement.
- Settings: current icon/label/control rows, hairline separators, header/back
  target and caption behavior. Phase 1 adds theme and color-source rows only.
- Notifications: current icon/eyebrow/summary/body/action composition within the
  Pill, same swipe, activation, dismissal, expiry and urgency behavior.
- Focus: current Ame seam/ring/caret, selected row fills and text hierarchy.
- Motion: fast 140, standard 300, morph 420, shapeshift 820, glide 260 ms; preserve
  current reduced-motion behavior. Do not retime functional deadlines.
- Wallpaper: current user/global/output selections and bundled default fallback.

## Arrakis — geometric cinematic instrument

- Typography: Inter body at 13/500; compact 10/600 tracked section labels;
  20/700 display figures where a meaningful hero value already exists. Numeric
  tables use tabular figures. Avoid tiny widely spaced body text.
- Palette anchors: charcoal `#17130f`, sand surface `#29231b`, primary text
  `#eee2cc`, secondary text `#c0af92`, amber accent `#d5a24b`, on-accent
  `#241b0b`. Error roles remain distinct and readable. Dynamic overrides replace
  color roles, never geometry or typography.
- Geometry: 4px spacing basis, 8/12/16 insets, mostly 2–4px corners; fine 1px rules
  and bounded 2px focus edges. Content panel dimensions remain compact.
- Pill: measured horizontal instrument strip, geometric end framing, clock with
  aligned secondary date; expansion resolves into the same top-center host.
  No new permanent information or decorative status machinery.
- Launcher: clear search band and ruled list; app identity aligned to one spine,
  restrained category label, selected row marked by a leading edge/frame.
- Settings: ruled rows and precisely aligned value column; heading separated by
  one deliberate rule. Existing caption visibility and control actions stay.
- Notifications: app eyebrow, framed summary/body and an aligned action rail;
  critical state adds a clear symbol/label, not more glow.
- Focus: geometric edge marker plus contrast change. No animated orbiting bead
  required; a restrained marker can fulfill the existing focus-anchor contract.
- Motion: short directional reveal (target 160–220ms), controlled resize settle,
  no idle swirl, floating dust or ornamental flight. Reduced motion suppresses
  travel; timings remain subject to interaction and performance review.
- Wallpaper: original or properly licensed desert geology/abstract sand forms,
  quiet negative space at top center, portrait and ultrawide crops. Optional.

## Backrooms — liminal utility panel

- Typography: Inter body 13/500; JetBrains Mono labels/numeric readouts at 11–12,
  labels use sentence case or restrained equipment uppercase. No fake terminal
  text and no illegible distressed type. Font packaging is a future gate.
- Palette anchors: fluorescent beige `#d5c99c`, raised paper `#e6dcb9`, dark text
  `#29291e`, muted text `#55543d`, olive accent `#5e612f`, on-accent `#fff9dc`.
  Do not render disabled text as near-invisible yellow-on-yellow.
- Geometry: square or 1px corners, 4px spacing basis, 8/12px insets, 1px utility
  rules. Clear control wells with rectangular boundaries rather than card stacks.
- Pill: compact equipment-label strip. Preserve the same clock/control order and
  expansion states, with a flat rectangular body and stable aligned numerals.
- Launcher: search field reads as a labeled input well; one utilitarian result
  list with a solid selection block and familiar application icons.
- Settings: form-like aligned rows, small rectangular segmented controls and
  switches; labels and current values remain readable at rest.
- Notifications: dispatch-slip arrangement, app/source line, clear summary and
  compact rectangular actions. Keep body/action targets and dismissal semantics.
- Focus: contrast frame or solid marker; current and hovered states are distinct.
- Motion: brisk 100–160ms changes; no fluorescent flicker, camera shake, noise
  animation, horror timing or audio. Reduced motion uses immediate state changes.
- Wallpaper: original/free-licensed empty utilitarian architecture, subdued
  fluorescent light and low-detail top-center region. Optional, never needed to
  understand the controls.

## Bleach-inspired — editorial ink composition

- Typography: Inter body 13/500; strong Outfit Black headings using the existing
  bundled OFL font only after explicit FontLoader integration; compact numeric
  annotations in a reviewed mono face. Do not substitute decorative glyphs for
  labels or add franchise-specific wording.
- Palette anchors: ink `#111111`, paper `#f5f2eb`, secondary gray `#b8b5af`, rule
  `#5f5d59`, accent red `#b92732`, light on-accent `#ffffff`. Use strong black/white
  hierarchy with red limited to selected emphasis; error also has text/symbols.
- Geometry: square corners, 4px spacing basis, 12/16px compositional margins,
  alternating strong 2px rules and lighter 1px separators. Sharp composition is
  internal to the same interaction host, not detached windows.
- Pill: compact ink strip with a deliberate clock/date division and crisp border;
  expansion reveals an editorial frame. Retain every existing control/action.
- Launcher: typography-led search header and list; selected row inverts or uses
  a clear margin bar. App name stays primary and description remains available.
- Settings: narrow label hierarchy, aligned controls and decisive section rules;
  avoid oversized magazine headings consuming useful settings space.
- Notifications: headline/body/action hierarchy with a source eyebrow and firm
  dividing rule. Keep all actions reachable and full critical/error information.
- Focus: inversion plus margin bar, not red alone. Pressed, checked and disabled
  states each have a deliberate treatment.
- Motion: crisp 100–180ms reveal/resize, restrained linear or ease-out movement;
  no slash particles, speed lines or idle animation. No delayed functional action.
- Wallpaper: original abstract ink/paper compositions with calm control backdrop;
  no manga panels, characters, logos or franchise assets. Optional.

## Cross-theme acceptance before any variant is declared complete

Use the same applications, text, data and controls in side-by-side screenshots.
Review rest/hover/focus/pressed/selected/checked/disabled/loading/empty/error,
expanded editors, nested menus and long labels. Test authored colors, the same
blue Dynamic wallpaper, Static, explicit user fonts and reduced motion. Check
light/dark Dynamic modes even when the art-directed palette has one fixed mode.

Review at 1080p, 1440p/4K, fractional/user scale, portrait/ultrawide and multiple
outputs. Preserve fullscreen gaming suppression, masks, hover targets and reserved
space. Font licenses, contrast, performance, control-state coverage and manual
acceptance are release gates. Different row framing or color alone is insufficient:
Pill, launcher, Settings and notifications must form a coherent composition.
