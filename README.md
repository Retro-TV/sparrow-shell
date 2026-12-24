<div align="center">

# Sparrow Shell

**Your Niri desktop, gathered into one morphing pill.**

A focused Wayland desktop experience built with Quickshell. Open what you need, then let it disappear.

[Wayland](https://wayland.freedesktop.org/) · [Niri](https://github.com/niri-wm/niri) · [Quickshell](https://quickshell.org/) · [GPL-3.0-only](LICENSE)

[Install](#install) · [Explore the desktop](#the-desktop) · [Optional AI setup](#optional-ai-setup) · [Shortcuts](#shortcuts) · [Update](#update-and-restore)

<img src="docs/assets/v2/hero.webp" alt="Sparrow's expanded pill over a real Niri desktop with normal Kitty, Thunar and an image viewer" width="100%">

<sub>Real desktop capture using a sample workspace. Personal sidebar details are hidden.</sub>

</div>

## The desktop

Sparrow is a complete, coordinated Niri rice rather than another desktop environment. Niri manages windows, monitors and workspaces; Sparrow brings together the controls you need most in a single adaptive surface.

<p align="center">
  <img src="docs/assets/v2/motion.webp" alt="Real recording of the pill transitioning between its compact state and daily controls" width="82%"><br>
  <sub>Actual motion captured from the running shell. <a href="docs/assets/v2/motion.mp4">60 FPS video</a>.</sub>
</p>

<table>
  <tr>
    <td width="50%" valign="top"><img src="docs/assets/v2/launcher.webp" alt="App and command launcher"><br><b>Find anything</b><br><sub>Apps, open windows, settings, timers and clipboard in one keyboard-friendly launcher.</sub></td>
    <td width="50%" valign="top"><img src="docs/assets/v2/agents.webp" alt="Optional agent panel showing illustrative running tasks and remaining subscription usage"><br><b>Keep track of agents</b><br><sub>Optional cross-device activity, exact chat links and subscription usage. Illustrative task and quota data.</sub></td>
  </tr>
  <tr>
    <td width="50%" valign="top"><img src="docs/assets/v2/mixer.webp" alt="Brightness and audio mixer"><br><b>Control your devices</b><br><sub>Display brightness, audio devices and individual app volumes.</sub></td>
    <td width="50%" valign="top"><img src="docs/assets/v2/calendar.webp" alt="Calendar and weather"><br><b>Daily essentials</b><br><sub>Calendar, weather, notifications, media and session controls.</sub></td>
  </tr>
  <tr>
    <td width="50%" valign="top"><img src="docs/assets/v2/appearance.webp" alt="Sparrow appearance controls"><br><b>Make it yours</b><br><sub>Dynamic wallpaper palettes, light/dark mode, typography and motion.</sub></td>
    <td width="50%" valign="top"><img src="docs/assets/v2/display.webp" alt="Niri display configuration"><br><b>Arrange your workspace</b><br><sub>Display settings, scaling, refresh rates, per-display pill layout and Niri preferences.</sub></td>
  </tr>
</table>

**[Explore the full screenshot gallery →](docs/SHOWCASE.md)** — desktop layouts, every main control surface, recording tools, setup, and more.

## Install

Tested on a **fresh CachyOS installation**. Intended for Arch-based systems with `pacman`; other distributions and package combinations remain unverified. If `mpvpaper` is unavailable from your configured repositories, install it through your reviewed package workflow first. Sparrow does not install an AUR helper.

```sh
sudo pacman -S --needed git
git clone https://github.com/Retro-TV/sparrow-shell.git
cd sparrow-shell
./install.sh
```

The installer deploys the complete default desktop: packages, Niri integration, Quickshell, wallpaper-driven theming, Kitty/Fish/Starship, Thunar, screenshots through Rishot and optional greetd/tuigreet login. It keeps backups and asks before replacing conflicting display-manager or meaningful existing configuration. The optional login integration prepares tty2 for recovery; it does not start greetd under your current session.

On a clean compatible installation, reboot to the tuigreet login and sign in to Niri. Existing display-manager setups remain intact unless you explicitly choose Sparrow's login integration.

## What comes with Sparrow

- **One morphing pill:** launcher, workspaces, calendar, media, notifications, tray, power and lock, customizable controls and per-display overrides.
- **Desktop configuration:** Niri Look, Display, Input and Keybinds; select app roles and add custom shortcuts.
- **Capture:** GPU Screen Recorder and replay controls, screenshots through Rishot, and screen-sharing status.
- **Device controls:** brightness, audio mixer, Wi-Fi, Bluetooth, battery/peripheral controls, idle policy and diagnostics.
- **Wallpaper-led appearance:** still and animated wallpapers feed a Matugen palette shared by Sparrow, Niri, Kitty and Sparrow-integrated GTK apps. GTK4/libadwaita follows the dark color-scheme preference; it does not recolor every app.
- **Working environment:** coordinated themes, cursor/fonts, portals, Xwayland via `xwayland-satellite` for legacy apps such as Steam, and a Quickshell/PAM lockscreen (Hyprlock optional).

Hardware-dependent controls appear only when the required device or backend is available. The audio picker uses clearer built-in device names and hides confirmed disconnected onboard HDMI/DisplayPort, wired headphone and headset microphone ports. Current and preferred default devices, uncertain ports and external or virtual audio routes remain visible; the picker does not disable hardware or change routing.

## Optional AI setup

Sparrow does not install or sign into AI or remote-access services automatically. Open **Settings → AI Setup** to check your machine and see the next steps for Paseo, Codex, Claude Code, Antigravity and optional Tailscale.

<p align="center"><img src="docs/assets/v2/ai-setup.webp" alt="Optional AI setup wizard" width="475"></p>

The optional agent panel brings together:

- Running and waiting activity across your local Paseo daemon and connected remote devices, with explicit partial/offline states.
- Model, short task role and Local/Remote origin for Paseo jobs; verified native jobs show their provider, device and state in the same compact, expandable ledger.
- Clicking a Paseo row opens the matching conversation or permission review. Native rows are display-only and do not invent a model or chat link.
- Remaining five-hour and weekly usage, where the provider supplies it, with links to installed provider apps. Meter colors reflect remaining capacity: green at 65% or more, yellow from 35% to under 65%, orange from 15% to under 35%, and red below 15%. A separate small amber dot warns when the current usage pace projects exhaustion before reset. Unknown or expired readings are neutral; recently cached readings are marked stale when applicable.

The panel includes verified standalone Claude Code and opt-in Codex/Antigravity CLI activity, deduplicated against Paseo. Native coverage is partial; not every app or cloud task can be detected. See the [native tracking guide](docs/NATIVE-ACTIVITY.md) and [AI setup guide](docs/AI-SETUP.md) for optional provider hooks, private multi-device connections and limitations. No credentials or paid subscriptions are bundled.

## Shortcuts

| Shortcut | Action |
| --- | --- |
| `Super+Space` | Launcher |
| `Super+C` / `Super+B` | Wallpaper picker / next wallpaper |
| `Super+T` / `Super+E` / `Super+F` | Terminal / File manager / Browser |
| `Super+O` | Niri Overview |
| `Super+L` | Lock session |
| `Super+Shift+S` | Screenshot (Rishot) |

In **Keybinds**, Browser, Terminal and File manager are configurable application roles. Change the app without rebinding the shortcut. Add, edit or remove your own shortcuts independently of Reset.

## Update and restore

```sh
git pull --ff-only
./install.sh
```

To remove Sparrow-managed files and system integration:

```sh
./uninstall.sh
```

Uninstall preserves packages, personal state, caches, personal wallpapers, recordings and user-edited files. It normally leaves running processes until the session ends; `./uninstall.sh --stop-now` asks before stopping them immediately.

## Documentation and credits

- [Screenshot gallery](docs/SHOWCASE.md)
- [AI setup](docs/AI-SETUP.md)
- [Dependencies and package notes](docs/DEPENDENCIES.md)
- [Installer inventory](docs/INSTALL-INVENTORY.md)
- [Configuration ownership and runtime paths](docs/PORTABILITY-ARCHITECTURE.md)
- [Wallpaper and palette behavior](quickshell/sparrow/WALLPAPER-PALETTE.md)
- [Third-party licenses and attribution](THIRD_PARTY.md)

Sparrow is a young personal project tested on fresh CachyOS. For bugs, [open an issue](https://github.com/Retro-TV/sparrow-shell/issues) with your commit, distribution, Niri version, relevant display setup and logs. Remove personal paths, network names and private details before sharing.

Sparrow incorporates and adapts work from Ricelin and Qylock, includes a Papirus-derived icon subset and the Outfit font, and installs Rishot from its pinned upstream source. Licensed GPL-3.0-only except where [THIRD_PARTY.md](THIRD_PARTY.md) identifies separately licensed material.
