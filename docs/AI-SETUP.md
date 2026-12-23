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

Install Tailscale on the other device with the same account. Tailscale being
connected does not mean Paseo is paired; pair inside Paseo:

- **Phone:** on the host computer, **Settings → (the host) → Pair Device**.
- **Another computer:** there, **Settings → Add host → Remote SSH**.

Use your own tailnet, keep daemon authentication (password or device
invitation) on, and never bind the daemon to a public address. See Paseo's
[remote access](https://paseo.sh/docs/server/remote-access) and
[access and permissions](https://paseo.sh/docs/server/access-and-permissions)
guides.

## Privacy and state

The readiness check runs each tool's own status command and keeps only
presence and signed-in/out states. The wizard's page, choices and "already
shown" marker are in `$XDG_STATE_HOME/sparrow-shell/ai-setup.json`. The Paseo
Pill badge stays off until you turn it on.
