pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import "Singletons"

/**
 * Optional, five-step AI setup. It shows what is already there and the next
 * command for what is not. Commands are copied for the owner to run in their
 * own terminal; links open only when clicked.
 */
PillSurface {
    id: root

    mTop: 15
    mLeft: 19
    mRight: 19
    mBottom: 14
    implicitHeight: content.implicitHeight

    readonly property var report: AiSetup.report
    readonly property var titles: ["Choose", "Paseo", "Providers", "Remote", "Review"]
    readonly property int page: AiSetup.page
    property string copied: ""

    readonly property var providers: [
        { id: "codex", name: "Codex (ChatGPT)", note: "Uses your ChatGPT account.",
          install: ["npm install -g --prefix \"$HOME/.local\" @openai/codex"], login: "codex login",
          docs: "https://developers.openai.com/codex/cli", app: "https://openai.com/codex/" },
        { id: "claude", name: "Claude Code", note: "Needs a paid Claude plan. Skip if you have none.",
          install: ["npm install -g --prefix \"$HOME/.local\" @anthropic-ai/claude-code"], login: "claude auth login",
          docs: "https://code.claude.com/docs/en/setup", app: "https://claude.com/download" },
        { id: "agy", name: "Antigravity (Gemini)", note: "Uses your Google account. Read the script before running it.",
          install: ["curl -fsSL https://antigravity.google/cli/install.sh -o agy-install.sh",
              "less agy-install.sh", "bash agy-install.sh"], login: "agy login",
          docs: "https://antigravity.google/docs/getting-started/?tab=cli", app: "https://antigravity.google/download" }
    ]

    function providerState(id) {
        const p = report ? report[id] : null;
        if (AiSetup.isSkipped(id))
            return "Skipped";
        if (!p)
            return "…";
        if (!p.present)
            return "Missing";
        return { "in": "Signed in", out: "Not signed in", apikey: "API key" }[p.login] || "Installed · sign-in unknown";
    }

    function providerSteps(entry) {
        const p = report ? report[entry.id] : null;
        if (!p || AiSetup.isSkipped(entry.id))
            return [];
        if (!p.present)
            return entry.install.concat([entry.login]);
        return p.login === "in" ? [] : [entry.login];
    }

    readonly property string paseoState: !report ? "…"
        : (!report.paseo.cli ? (report.paseo.desktop ? "App only · CLI missing" : "Missing")
            : (report.paseo.daemon === "running" ? "Ready"
                : (report.paseo.daemon === "offline" ? "Daemon not running" : "Installed")))

    readonly property var paseoSteps: {
        if (!report || report.paseo.cli)
            return [];
        // Never ask npm to replace an existing, unrelated `paseo`.
        const prefix = report.paseo.shim ? "$HOME/.npm-global" : "$HOME/.local";
        return ["npm install -g --prefix \"" + prefix + "\" @getpaseo/cli"];
    }

    /** The exact CLI, so a desktop `paseo` earlier on PATH is not started instead. */
    readonly property string startCommand: !report || !report.paseo.cli || report.paseo.daemon === "running"
        ? "" : (report.paseo.command || "paseo")

    readonly property string remoteState: !report ? "…"
        : (!report.tailscale.present ? "Not installed"
            : ({ connected: "Connected", signed_out: "Not signed in", stopped: "Not running" }[report.tailscale.state]
                || "Unknown"))

    readonly property var remoteSteps: {
        if (!report || report.tailscale.state === "connected")
            return [];
        const up = "sudo tailscale up";
        if (!report.tailscale.present)
            return ["sudo pacman -S --needed tailscale", "sudo systemctl enable --now tailscaled", up];
        return report.tailscale.state === "signed_out" ? [up]
            : ["sudo systemctl enable --now tailscaled", up];
    }

    readonly property string remoteCli: report && report.paseo.cli
        ? (report.paseo.command || "paseo") : ""

    function shellQuote(value) {
        return "'" + value.replace(/'/g, "'\\''") + "'";
    }

    readonly property string remoteCliShell: remoteCli.startsWith("~/")
        ? '"$HOME"/' + shellQuote(remoteCli.slice(2)) : shellQuote(remoteCli)

    // Only the template goes to the clipboard. The owner enters values in a terminal.
    readonly property string peerCommand: !remoteCli ? "" : `python3 -c '
import getpass, os, subprocess, sys, warnings
from urllib.parse import quote, urlsplit

warnings.simplefilter("error", getpass.GetPassWarning)
peer = input("Peer private ws:// or wss:// listener URL: ").strip()
label = input("Peer label: ").strip()
try:
    url = urlsplit(peer)
    valid = url.scheme in ("ws", "wss") and url.hostname and not any(
        (url.username, url.password, url.query, url.fragment))
except ValueError:
    valid = False
if not valid or not label or any(c.isspace() for c in peer) or "?" in peer or "#" in peer:
    sys.exit("Enter a private listener URL without credentials or query, and a label.")
try:
    password = getpass.getpass("Peer daemon password: ")
except (getpass.GetPassWarning, EOFError):
    sys.exit("Run this in an interactive terminal for hidden password entry.")
if not password:
    sys.exit("A peer daemon password is required.")
env = os.environ.copy()
env.pop("PASEO_HOST", None)
cli = os.path.expanduser(sys.argv[1])
result = subprocess.run([cli, "host", "add", peer + "?password=" + quote(password, safe=""),
                         "--label=" + label], env=env, stdout=subprocess.DEVNULL,
                        stderr=subprocess.DEVNULL)
if result.returncode:
    sys.exit("Registration failed. Check the listener address and password.")
print("Check host ls for Online.")
' ` + shellQuote(remoteCli)

    onOpenChanged: if (open) {
        copied = "";
        AiSetup.check();
    }
    onPageChanged: scroll.contentY = 0

    function copy(command) {
        Quickshell.clipboardText = command;
        copied = command;
    }

    component Label: Text {
        textFormat: Text.PlainText
        wrapMode: Text.Wrap
        color: Theme.secondaryText
        font.family: Theme.font
        font.pixelSize: Theme.px(10, root.s, 9.5)
        width: parent ? parent.width : 0
    }

    component Heading: Item {
        property alias title: name.text
        property string status: ""
        width: parent ? parent.width : 0
        height: Math.round(22 * root.s)

        Label {
            id: name
            anchors.verticalCenter: parent.verticalCenter
            width: parent.width * 0.55
            elide: Text.ElideRight
            wrapMode: Text.NoWrap
            color: Theme.primaryText
            font.pixelSize: Theme.px(11.5, root.s, 10.5)
            font.weight: Font.DemiBold
        }
        Label {
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            width: parent.width * 0.45
            horizontalAlignment: Text.AlignRight
            elide: Text.ElideRight
            wrapMode: Text.NoWrap
            text: parent.status
            color: ["Ready", "Signed in", "Connected"].indexOf(parent.status) >= 0 ? Theme.accentText : Theme.mutedText
            font.weight: Font.DemiBold
        }
    }

    component Command: Rectangle {
        id: command
        required property string modelData
        width: parent ? parent.width : 0
        height: Math.max(copyButton.height, line.implicitHeight) + 8 * root.s
        radius: Motion.rSmall * root.s
        color: Theme.tileBg
        border.width: 1
        border.color: Theme.hairSoft

        Text {
            id: line
            anchors.left: parent.left
            anchors.right: copyButton.left
            anchors.margins: 8 * root.s
            anchors.verticalCenter: parent.verticalCenter
            text: command.modelData
            textFormat: Text.PlainText
            wrapMode: Text.WrapAtWordBoundaryOrAnywhere
            color: Theme.primaryText
            font.family: "monospace"
            font.pixelSize: Theme.px(9.5, root.s, 9)
        }
        ActionButton {
            id: copyButton
            anchors.right: parent.right
            anchors.rightMargin: 4 * root.s
            anchors.verticalCenter: parent.verticalCenter
            s: root.s
            compact: true
            text: root.copied === command.modelData ? "Copied" : "Copy"
            onClicked: root.copy(command.modelData)
        }
    }

    component Link: ActionButton {
        property string url
        s: root.s
        compact: true
        variant: "ghost"
        onClicked: Qt.openUrlExternally(url)
    }

    Column {
        id: content
        width: parent.width
        spacing: 8 * root.s

        Item {
            width: parent.width
            height: Theme.settingsHeaderHeight * root.s

            Text {
                anchors.left: parent.left
                anchors.right: closeButton.left
                anchors.verticalCenter: parent.verticalCenter
                text: "AI SETUP · " + (root.page + 1) + "/5 " + root.titles[root.page].toUpperCase()
                textFormat: Text.PlainText
                elide: Text.ElideRight
                color: Theme.isLight ? Theme.secondaryText : Theme.subtle
                font.family: Theme.font
                font.pixelSize: Theme.headingSize * root.s
                font.weight: Theme.headingWeight
                font.letterSpacing: Theme.headingTracking * root.s
            }
            ActionButton {
                id: closeButton
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                s: root.s
                compact: true
                variant: "ghost"
                text: "Close"
                onClicked: root.requestClose()
            }
        }

        Rectangle { width: parent.width; height: 1; color: Theme.hairSoft }

        Label {
            visible: AiSetup.failed
            color: Theme.danger
            text: "The readiness check failed. Press Check again."
        }

        Flickable {
            id: scroll
            width: parent.width
            height: Math.min(body.implicitHeight, 340 * root.s)
            contentWidth: width
            contentHeight: body.implicitHeight
            boundsBehavior: Flickable.StopAtBounds
            interactive: contentHeight > height
            clip: true

            Column {
                id: body
                width: scroll.width - 8 * root.s

                // 1. Choose
                Column {
                    visible: root.page === 0
                    width: parent.width
                    spacing: 6 * root.s

                    Label { text: "Everything here is optional. Sparrow installs and signs in to nothing; you run each command yourself, with your own accounts." }

                    Repeater {
                        model: root.providers

                        Item {
                            id: choice
                            required property var modelData
                            width: body.width
                            height: Math.round(28 * root.s)

                            Label {
                                anchors.verticalCenter: parent.verticalCenter
                                width: parent.width - 90 * root.s
                                text: choice.modelData.name
                                color: Theme.primaryText
                            }
                            ActionButton {
                                anchors.right: parent.right
                                anchors.verticalCenter: parent.verticalCenter
                                s: root.s
                                compact: true
                                active: !AiSetup.isSkipped(choice.modelData.id)
                                text: AiSetup.isSkipped(choice.modelData.id) ? "Skipped" : "Include"
                                onClicked: AiSetup.toggleSkipped(choice.modelData.id)
                            }
                        }
                    }

                    Label { text: "Remote access from a phone or another computer is a separate optional step. Local use needs none." }
                }

                // 2. Paseo
                Column {
                    visible: root.page === 1
                    width: parent.width
                    spacing: 6 * root.s

                    Heading { title: "Paseo CLI + daemon"; status: root.paseoState }
                    Heading { title: "Paseo desktop app"; status: !root.report ? "…" : (root.report.paseo.desktop ? "Ready" : "Missing") }
                    Label {
                        visible: !!root.report && !root.report.npm && root.paseoSteps.length > 0
                        text: "First install Node and npm:"
                    }
                    Repeater {
                        model: root.report && !root.report.npm && root.paseoSteps.length > 0
                            ? ["sudo pacman -S --needed nodejs npm"] : []
                        Command {}
                    }
                    Repeater {
                        model: root.paseoSteps
                        Command {}
                    }
                    Label {
                        visible: root.paseoSteps.length > 0 && !!root.report && root.report.paseo.shim
                        text: "A different paseo command already exists. It is left alone; the CLI goes in ~/.npm-global."
                    }
                    Label {
                        visible: root.paseoSteps.length > 0
                        text: "After installing, quit and reopen Paseo, then press Check again."
                    }
                    Label {
                        visible: root.startCommand !== ""
                        text: "Open the Paseo app to start the daemon, or run:"
                    }
                    Repeater {
                        model: root.startCommand !== "" ? [root.startCommand] : []
                        Command {}
                    }
                    Row {
                        spacing: 4 * root.s
                        Link { text: "Desktop download ↗"; url: "https://paseo.sh/download" }
                        Link { text: "CLI docs ↗"; url: "https://paseo.sh/docs/installation" }
                    }
                }

                // 3. Providers
                Column {
                    visible: root.page === 2
                    width: parent.width
                    spacing: 6 * root.s

                    Label {
                        visible: !!root.report && !root.report.npm
                        text: "Codex and Claude need Node and npm first:"
                    }
                    Repeater {
                        model: root.report && !root.report.npm ? ["sudo pacman -S --needed nodejs npm"] : []
                        Command {}
                    }

                    Repeater {
                        model: root.providers

                        Column {
                            id: card
                            required property var modelData
                            readonly property var steps: root.providerSteps(modelData)
                            width: body.width
                            spacing: 4 * root.s

                            Heading { title: card.modelData.name; status: root.providerState(card.modelData.id) }
                            Label {
                                visible: card.steps.length > 0
                                text: card.modelData.note
                            }
                            Label {
                                readonly property var p: root.report ? root.report[card.modelData.id] : null
                                visible: !!p && !AiSetup.isSkipped(card.modelData.id) && (p.login === "apikey" || !!p.apiKeyEnv)
                                color: Theme.danger
                                text: "An API key is configured. It can bill you; use your subscription sign-in instead."
                            }
                            Repeater {
                                model: card.steps
                                Command {}
                            }
                            Row {
                                visible: !AiSetup.isSkipped(card.modelData.id)
                                spacing: 4 * root.s
                                Link { text: "Setup docs ↗"; url: card.modelData.docs }
                                Link { text: "Optional app ↗"; url: card.modelData.app }
                            }
                        }
                    }

                    Label { text: "So that apps and Paseo find these tools too, add them to the login session PATH, then log out and in:" }
                    Repeater {
                        model: ["mkdir -p ~/.config/environment.d",
                            "printf '%s\\n' 'PATH=${HOME}/.local/bin:${PATH}:${HOME}/.npm-global/bin' > ~/.config/environment.d/60-sparrow-ai-path.conf"]
                        Command {}
                    }
                }

                // 4. Remote
                Column {
                    visible: root.page === 3
                    width: parent.width
                    spacing: 6 * root.s

                    Heading { title: "Tailscale (optional)"; status: root.remoteState }
                    Label { text: "Skip this for local use. Sign in to your own tailnet, on the phone too. Paseo stays local until you change it in Paseo." }
                    Repeater {
                        model: root.remoteSteps
                        Command {}
                    }
                    Label { text: "On each computer, set its daemon password in a terminal, then open Paseo Setup and enable its private Tailscale listener." }
                    Repeater {
                        model: root.remoteCli ? [
                            "env -u PASEO_HOST " + root.remoteCliShell + " daemon set-password"
                        ] : []
                        Command {}
                    }
                    Label { text: "On each computer, register every other computer. GUI Add Host alone does not update the daemon directory." }
                    ActionButton {
                        objectName: "copyPeerCommand"
                        s: root.s
                        compact: true
                        enabled: root.peerCommand !== ""
                        text: root.copied === root.peerCommand && enabled ? "Copied" : "Copy peer command"
                        onClicked: root.copy(root.peerCommand)
                    }
                    Label { text: "Paste into a terminal. Enter the peer’s private listener URL, label and daemon password locally. Password entry is hidden. Paseo briefly receives the URI as an argument." }
                    Repeater {
                        model: root.remoteCli ? [
                            "env -u PASEO_HOST " + root.remoteCliShell + " host ls --json"
                        ] : []
                        Command {}
                    }
                    Label { text: "Confirm each peer is Online. Sparrow checks up to four remote peers per snapshot. Extra or offline peers mean partial coverage." }
                    Label { text: "Phone only: in Paseo, Settings › (host) › Pair Device." }
                    Row {
                        spacing: 4 * root.s
                        Link { text: "Tailscale ↗"; url: "https://tailscale.com/docs/install/linux" }
                        Link { text: "Remote access ↗"; url: "https://paseo.sh/docs/server/remote-access" }
                        Link { text: "Permissions ↗"; url: "https://paseo.sh/docs/server/access-and-permissions" }
                    }
                }

                // 5. Review
                Column {
                    visible: root.page === 4
                    width: parent.width
                    spacing: 6 * root.s

                    Heading { title: "Paseo"; status: root.paseoState }
                    Repeater {
                        model: root.providers
                        Heading {
                            required property var modelData
                            title: modelData.name
                            status: root.providerState(modelData.id)
                        }
                    }
                    Heading { title: "Tailscale"; status: root.remoteState }

                    Row {
                        spacing: 6 * root.s
                        ActionButton {
                            s: root.s
                            compact: true
                            enabled: !!root.report && root.report.paseo.cli && AiSetup.quota !== "checking"
                            text: AiSetup.quota === "checking" ? "Checking…" : "Check usage"
                            onClicked: AiSetup.checkQuota()
                        }
                        ActionButton {
                            s: root.s
                            compact: true
                            enabled: !!root.report && root.report.paseo.desktop
                            text: "Open Paseo"
                            onClicked: AiSetup.openPaseo()
                        }
                        ActionButton {
                            s: root.s
                            compact: true
                            active: Flags.paseoEnabled
                            text: Flags.paseoEnabled ? "Pill badge: on" : "Pill badge: off"
                            onClicked: Flags.paseoEnabled = !Flags.paseoEnabled
                        }
                    }
                    Label {
                        visible: AiSetup.quota !== "" && AiSetup.quota !== "checking"
                        text: AiSetup.quota
                    }
                }
            }

            ScrollCue {
                flick: scroll
                s: root.s
                parent: scroll
            }
        }

        Item {
            width: parent.width
            height: Math.round(28 * root.s)

            ActionButton {
                anchors.left: parent.left
                anchors.verticalCenter: parent.verticalCenter
                s: root.s
                compact: true
                enabled: !AiSetup.checking
                text: AiSetup.checking ? "Checking…" : "Check again"
                onClicked: AiSetup.check()
            }
            Row {
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                spacing: 6 * root.s

                ActionButton {
                    s: root.s
                    compact: true
                    visible: root.page > 0
                    text: "Back"
                    onClicked: AiSetup.setPage(root.page - 1)
                }
                ActionButton {
                    s: root.s
                    compact: true
                    variant: "primary"
                    text: root.page < 4 ? "Next" : "Finish"
                    onClicked: {
                        if (root.page < 4) {
                            AiSetup.setPage(root.page + 1);
                        } else {
                            AiSetup.setPage(0);
                            root.requestClose();
                        }
                    }
                }
            }
        }
    }
}
