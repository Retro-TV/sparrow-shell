# Optional AI setup

Sparrow works without any of this. The **AI Setup** wizard shows what is already
on the machine and gives the next command for what is not. It installs nothing,
signs in to nothing, reads no credential files and changes no daemon or network
settings. You run each command yourself, with your own accounts.

It opens once after a new install or the first update that includes it (on a
new install, at the start after Getting Started). Reopen it from **Settings →
AI Setup**, from **Getting Started**, or by searching the launcher for "AI Setup".

## Fresh Arch / CachyOS

Install Sparrow as described in the README, then pick what you want.

1. **Node and npm** (needed by the Paseo CLI, Codex and Claude Code):
   `sudo pacman -S --needed nodejs npm`
2. **Paseo**: the desktop app from <https://paseo.sh/download>, and the CLI that
   Sparrow's panel reads ([docs](https://paseo.sh/docs/installation)):
   `npm install -g --prefix "$HOME/.local" @getpaseo/cli`
   Then quit and reopen Paseo.

   If an unrelated `paseo` command already exists (such as the desktop app's
   AppImage link), keep it and install into a second prefix:
   `npm install -g --prefix "$HOME/.npm-global" @getpaseo/cli`. Run that CLI by
   its full path, `~/.npm-global/bin/paseo`; plain `paseo` may still start the
   desktop app. Sparrow finds it there by itself.
3. **Any one provider, or several** (subscription sign-in; no API key needed):
   - [Codex](https://developers.openai.com/codex/cli):
     `npm install -g --prefix "$HOME/.local" @openai/codex`, then `codex login`
     and choose your ChatGPT account.
   - [Claude Code](https://code.claude.com/docs/en/setup) (paid Claude plan):
     `npm install -g --prefix "$HOME/.local" @anthropic-ai/claude-code`, then
     `claude auth login`.
   - [Antigravity](https://antigravity.google/docs/getting-started/?tab=cli):
     download the official script, read it, run it, then `agy login`:
     `curl -fsSL https://antigravity.google/cli/install.sh -o agy-install.sh`,
     `less agy-install.sh`, `bash agy-install.sh`.
4. **PATH for the login session.** A shell setting such as `fish_add_path` is
   not seen by the Paseo app or other graphical programs. Add the user prefixes
   to the session, then log out and back in:

   ```sh
   mkdir -p ~/.config/environment.d
   printf '%s\n' 'PATH=${HOME}/.local/bin:${PATH}:${HOME}/.npm-global/bin' > ~/.config/environment.d/60-sparrow-ai-path.conf
   ```

   `.npm-global` comes last so an existing `paseo` command keeps working.

**Node version managers (nvm, fnm, mise and others).** Their `node` is usually
on the interactive shell's PATH only, so graphical apps may find neither it nor
the tools installed with it. Use the distribution's `nodejs` and `npm`, or add
the manager's `bin` directory to the `environment.d` file above.

**CLI in another place.** Set `SPARROW_PASEO_CLI` to the full path of the
`@getpaseo/cli` `bin/paseo` file, in a file under `~/.config/environment.d`,
then log out and in. Do not point it at the desktop AppImage.

Desktop apps from each vendor are optional.

## Remote access (optional)

Local use needs none of this. To reach your own machine from your phone or
another computer, use your own [Tailscale](https://tailscale.com/docs/install/linux)
network:

```sh
sudo pacman -S --needed tailscale
sudo systemctl enable --now tailscaled
sudo tailscale up
```

### Show agents from multiple computers

On each computer, join your own tailnet and use the installed Paseo Node CLI
against the local daemon home that Sparrow uses. Set that daemon's password
interactively:

```sh
env -u PASEO_HOST paseo daemon set-password
```

Use the exact CLI path shown in AI Setup if `paseo` starts the desktop app.
Keep the same `PASEO_HOME` as Sparrow if you use a custom daemon home. Open
**Paseo Setup** on each computer and enable its private Tailscale listener.
Use the private `ws://` or `wss://` listener URL shown there.

On each computer, open Sparrow **AI Setup → Remote → Copy peer command**.
Paste the template into a terminal once for **each other computer**. Enter
that peer's private listener URL, a label, and its daemon password locally.
The command uses hidden password entry and passes the encoded password
briefly in a URI argument to Paseo's `host add`. The clipboard contains
only the template. Keep the populated URI out of shell history, chat, logs,
and Sparrow settings. Paseo manages its own saved authentication. [Paseo CLI connected hosts](https://github.com/getpaseo/paseo/blob/main/public-docs/cli.md).

Confirm every peer is online on **each** computer:

```sh
env -u PASEO_HOST paseo host ls --json
```

GUI **Add Host** alone does not populate the daemon directory Sparrow reads.
For three computers, A registers B and C, B registers A and C, and C registers
A and B. Sparrow queries up to four remote peers per snapshot. Extra peers,
offline peers, and failed reads produce partial coverage. Sparrow shows zero
remote jobs only when it has a complete remote count.

For phone access, use **Settings → (the host) → Pair Device** inside Paseo.
[Remote access](https://paseo.sh/docs/server/remote-access).

## Privacy and state

The readiness check runs each tool's own status command and keeps only
presence and signed-in/out states. The wizard's page, choices and "already
shown" marker are in `$XDG_STATE_HOME/sparrow-shell/ai-setup.json`. The Paseo
Pill badge stays off until you turn it on.

For optional standalone Claude Code and opt-in native Codex/Antigravity CLI
activity tracking, see [`NATIVE-ACTIVITY.md`](NATIVE-ACTIVITY.md). The installer
does not register provider hooks or grant trust.
