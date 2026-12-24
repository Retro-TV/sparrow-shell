pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import "Singletons"
import "QuotaPace.js" as QuotaPace

/**
 * Glanceable Paseo pill: running counts, attention dots and the
 * quota left for GPT, Claude and Gemini. Each name opens its installed app.
 */
PillSurface {
    id: root

    mTop: 15
    mLeft: 19
    mRight: 19
    mBottom: 14

    property string iconName: "activity"
    property double now: Date.now()
    readonly property bool ready: PaseoStatus.enabled && PaseoStatus.ok && PaseoStatus.detailed

    implicitWidth: Math.round(280 * root.s)
    implicitHeight: content.implicitHeight

    readonly property var providers: [
        { name: "GPT", source: /codex|openai/i, window: null,
          app: "ChatGPT", ids: ["chatgpt", "codex"] },
        { name: "Claude", source: /^claude/i, window: null,
          app: "Claude", ids: ["com.anthropic.Claude", "claude-desktop"] },
        { name: "Gemini", source: /gemini|antigravity/i, window: /gemini/i,
          app: "Antigravity", ids: ["antigravity-app", "antigravity"] }
    ]
    readonly property real nameWidth: Math.round(58 * root.s)
    readonly property real gap: Math.round(10 * root.s)
    readonly property real cellWidth: Math.floor((content.width - nameWidth - gap) / 2)

    /** Exact desktop IDs only: a loose match could open a web page or a usage link. */
    function appEntry(ids) {
        const entries = DesktopEntries.applications.values;
        for (const id of ids) {
            const found = entries.find(e => e && e.id === id);
            if (found)
                return found;
        }
        return null;
    }

    /** Focus the running window, else start the desktop entry. */
    function openProvider(provider) {
        const entry = appEntry(provider.ids);
        if (!entry || !PaseoStatus.enabled || PaseoStatus.locked)
            return;
        if (!Niri.focusApplicationWindow(entry.id, entry.startupClass || provider.app))
            entry.execute();
        root.requestClose();
    }

    readonly property bool live: PaseoStatus.ok && !PaseoStatus.locked
    readonly property string headline: PaseoStatus.locked ? "Locked"
        : (!live ? (PaseoStatus.polled ? "No signal" : "Checking…")
            : (PaseoStatus.partial && root.runningTotal === 0 ? "Running unknown"
                : root.runningTotal + (PaseoStatus.partial ? "+? running" : " running")))
    readonly property int runningTotal: PaseoStatus.running + PaseoStatus.nativeRunning
    readonly property int waitingTotal: PaseoStatus.waiting + PaseoStatus.nativeWaiting
    readonly property string waitingText: live && waitingTotal > 0 ? String(waitingTotal) : ""
    readonly property string unknownText: live && PaseoStatus.unknown > 0
        ? PaseoStatus.unknown + "?" : ""
    readonly property string scopeText: PaseoStatus.locked ? ""
        : (!live ? "Local / remote unavailable"
            : PaseoStatus.localRunning + " local · "
                + (PaseoStatus.remotePartial
                    ? (PaseoStatus.remoteRunning > 0 ? PaseoStatus.remoteRunning + "+? remote" : "Remote incomplete")
                    : (PaseoStatus.remoteHosts > 0 ? PaseoStatus.remoteRunning + " remote" : "Remote not connected"))
                + (PaseoStatus.nativeRunning + PaseoStatus.nativeWaiting > 0
                    ? " · " + (PaseoStatus.nativeRunning + PaseoStatus.nativeWaiting) + " native" : ""))

    /** Activity ledger: one row per job, three until expanded, scrolling past six. */
    readonly property bool busy: ready && !PaseoStatus.locked
        && runningTotal + waitingTotal > 0
    readonly property var jobs: busy ? PaseoStatus.activityJobs.concat(PaseoStatus.nativeJobs) : []
    readonly property bool ledgerShown: busy && (jobs.length > 0 || runningTotal > 0)
    readonly property real jobHeight: Math.round(20 * root.s)
    property bool expanded: false
    property bool coverageExpanded: false
    readonly property bool diagnosticsAvailable: PaseoStatus.nativeObservationIssue || PaseoStatus.ledgerPartial
    onReadyChanged: if (!ready) coverageExpanded = false
    readonly property bool expandable: jobs.length > 3
    onExpandableChanged: if (!expandable) expanded = false
    readonly property var listed: expanded ? jobs : jobs.slice(0, 3)
    /** What the list cannot show, or why it may be short. */
    readonly property string ledgerNote: {
        if (jobs.length === 0)
            return "";
        if (PaseoStatus.openError !== "")
            return PaseoStatus.openError;
        const omitted = PaseoStatus.activityJobsOmitted + PaseoStatus.nativeJobsOmitted;
        if (omitted > 0)
            return omitted + (PaseoStatus.ledgerPartial ? "+" : "") + " not listed"
                + (PaseoStatus.nativeJobsOmitted > 0 ? "" : " · see Paseo");
        return PaseoStatus.ledgerPartial ? "List may be incomplete" : "";
    }

    readonly property var review: busy ? PaseoStatus.review : null
    readonly property var reviewData: review && review.data ? review.data : ({})
    readonly property bool reviewing: review !== null
    readonly property bool decidable: reviewing && (review.phase === "ready" || review.phase === "sending")
    /** Characters that could make the shown action read differently from the real one. */
    readonly property bool deceptive: /[\u0000-\u0008\u000b-\u001f\u007f-\u009f\u061c\u200b-\u200f\u202a-\u202e\u2060-\u2069\ufeff]/
        .test((reviewData.tool || "") + (reviewData.detail || ""))
    readonly property bool direct: decidable && !deceptive && !!reviewData.detail && !!reviewData.tool
    readonly property bool mayAccept: direct && reviewData.canAccept === true
    readonly property bool mayDeny: direct && reviewData.canDeny === true
    /** The backend may send a code; only a written sentence is shown as it is. */
    readonly property string reviewReason: /^[a-z_]*$/.test(reviewData.reason || "") ? "" : reviewData.reason
    readonly property var waitingJobs: jobs.filter(j => j.state === "waiting" && j.agentId !== "")
    readonly property int reviewIndex: reviewing ? waitingJobs.findIndex(
        j => j.serverId === review.serverId && j.agentId === review.agentId) : -1
    readonly property bool moreHere: !!reviewData.nextRequestId
        && review.seen.indexOf(reviewData.nextRequestId) < 0
    readonly property bool hasNext: reviewing && (moreHere || waitingJobs.length > (reviewIndex < 0 ? 0 : 1))

    /** A new or changed request starts unread and briefly disarmed. */
    readonly property string reviewKey: reviewing && review.data
        ? review.requestId + "/" + (reviewData.fingerprint || "") : ""
    property bool armed: false
    property bool readToEnd: false
    onReviewKeyChanged: {
        armed = false;
        readToEnd = false;
        detailView.contentY = 0;
        if (reviewKey !== "")
            armTimer.restart();
    }
    Timer {
        id: armTimer
        interval: 600
        onTriggered: {
            root.armed = true;
            root.noteRead();
        }
    }
    function noteRead() {
        if (armed && detailView.height > 0 && detailView.contentY >= detailView.contentHeight - detailView.height - 1)
            readToEnd = true;
    }

    function startReview(job) {
        if (PaseoStatus.startReview(job.serverId, job.agentId, job.model))
            Qt.callLater(() => back.forceActiveFocus());
    }
    function nextReview() {
        if (moreHere) {
            PaseoStatus.startReview(review.serverId, review.agentId, review.model,
                reviewData.nextRequestId, review.seen);
        } else if (waitingJobs.length > 0) {
            startReview(waitingJobs[(reviewIndex + 1) % waitingJobs.length]);
        }
    }

    Connections {
        target: PaseoStatus
        enabled: root.open
        function onChatOpened() {
            root.requestClose();
        }
        // A refresh may deliver a sample newer than the last 15-second tick.
        function onUsageChanged() {
            root.now = Date.now();
        }
    }

    property bool holding: false
    function hold(on) {
        if (on === holding)
            return;
        holding = on;
        PaseoStatus.viewers += on ? 1 : -1;
    }
    onOpenChanged: {
        if (open)
            now = Date.now();
        expanded = false;
        coverageExpanded = false;
        if (!open)
            PaseoStatus.endReview();
        hold(open);
    }
    Component.onCompleted: hold(open)
    Component.onDestruction: hold(false)

    function reportFor(provider) {
        // Detail readiness belongs to the activity ledger, not the quota
        // cache. Closing a panel drops detail while retaining quota readings.
        if (!PaseoStatus.enabled || PaseoStatus.locked || !PaseoStatus.ok)
            return null;
        return PaseoStatus.usage.find(r => provider.source.test(r.source)) || null;
    }

    /** Select the same tightest matching window for both value and pace. */
    function quotaWindow(provider, report, kind) {
        let best = null;
        for (const w of (report ? report.windows : [])) {
            if ((!provider.window || provider.window.test(w.label)) && kind.test(w.label)
                    && w.usedPct >= 0 && (!best || w.usedPct > best.usedPct
                        || (w.usedPct === best.usedPct && w.paceUsedPct > best.paceUsedPct)))
                best = w;
        }
        return best;
    }

    /** Empty while the reading is fresh. */
    function staleness(report) {
        if (!report)
            return "";
        const age = root.now - Date.parse(report.fetchedAt);
        if (report.status === "available" && age <= 900000)
            return "";
        if (!(age > 900000))
            return "stale";
        const minutes = Math.round(age / 60000);
        return (minutes < 60 ? minutes + "m" : (minutes < 1440 ? Math.floor(minutes / 60) + "h"
            : Math.floor(minutes / 1440) + "d")) + " old";
    }

    Timer {
        interval: 15000
        running: root.open
        triggeredOnStart: true
        repeat: true
        onTriggered: root.now = Date.now()
    }

    component Label: Text {
        textFormat: Text.PlainText
        elide: Text.ElideRight
        color: Theme.mutedText
        font.family: Theme.font
        font.pixelSize: Theme.px(9.5, root.s, 9)
        font.weight: Font.Medium
    }

    component Meter: Item {
        id: meter
        property int value: -1
        property bool stale: false
        property string pace: "unknown"
        // Remaining amount and rate of spending communicate different things.
        property real remaining: -1
        property bool overPace: false
        readonly property string band: QuotaPace.remainingBand(remaining)
        readonly property color amountColor: QuotaPace.remainingColor(band, Theme.isLight, Theme.mutedText, Theme.danger)
        property string title: ""
        Accessible.role: Accessible.StaticText
        Accessible.name: title + (value < 0 ? ": quota unavailable" : ": " + value + "% remaining")
            + (stale ? ", last known reading" : "")
            + (overPace ? ", pace may exhaust quota before reset" : "")
        width: root.cellWidth
        height: parent ? parent.height : 0

        Rectangle {
            id: track
            objectName: meter.objectName + ":track"
            anchors.left: parent.left
            anchors.right: warningDot.left
            anchors.rightMargin: 2 * root.s
            anchors.verticalCenter: parent.verticalCenter
            height: Math.max(3, Math.round(4 * root.s))
            radius: height / 2
            color: Theme.hair

            Rectangle {
                width: meter.value < 0 ? 0 : parent.width * (meter.remaining >= 0 ? meter.remaining : meter.value) / 100
                height: parent.height
                radius: height / 2
                color: meter.amountColor
                opacity: meter.stale ? 0.65 : 1
            }
        }

        // Amber dot sits in the existing meter cell, never replacing the
        // amount color or changing the width when a warning appears.
        Rectangle {
            id: warningDot
            objectName: meter.objectName + ":warning"
            anchors.right: percent.left
            anchors.rightMargin: 2 * root.s
            anchors.verticalCenter: parent.verticalCenter
            width: Math.max(4, Math.round(5 * root.s))
            height: width
            radius: width / 2
            color: QuotaPace.warningColor(Theme.isLight)
            visible: meter.overPace
        }

        Label {
            id: percent
            objectName: meter.objectName + ":percent"
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            width: Math.round(30 * root.s)
            horizontalAlignment: Text.AlignRight
            text: meter.value < 0 ? "—" : meter.value + "%"
            color: meter.amountColor
            font.weight: Font.DemiBold
            font.features: { "tnum": 1 }
        }
    }

    component Hairline: Rectangle {
        width: parent ? parent.width : 0
        height: 1
        color: Theme.hair
    }

    component Dot: Rectangle {
        width: Math.round(6 * root.s)
        height: width
        radius: width / 2
        anchors.verticalCenter: parent ? parent.verticalCenter : undefined
    }

    Column {
        id: content
        width: parent.width
        spacing: 4 * root.s

        Item {
            id: header
            width: parent.width
            height: Math.round(26 * root.s)
            z: 2

            GlyphIcon {
                id: activity
                anchors.left: parent.left
                anchors.verticalCenter: parent.verticalCenter
                width: 14 * root.s
                height: width
                name: "activity"
                color: root.live && root.runningTotal > 0 ? Theme.accentFill : Theme.iconDim
                stroke: 1.8
            }

            Label {
                id: headlineLabel
                objectName: "headline"
                anchors.left: activity.right
                anchors.leftMargin: 6 * root.s
                y: scopeLabel.visible ? 0 : (parent.height - height) / 2
                // The counts and the button keep their room; only the title elides.
                width: Math.min(implicitWidth, Math.max(0, openPaseo.x - x - counts.width - 12 * root.s))
                color: PaseoStatus.ok && !PaseoStatus.locked ? Theme.primaryText : Theme.mutedText
                font.pixelSize: Theme.px(11.5, root.s, 10.5)
                font.weight: Font.DemiBold
                text: root.headline
            }

            Label {
                id: scopeLabel
                objectName: "runningScope"
                anchors.left: headlineLabel.left
                anchors.right: openPaseo.left
                anchors.rightMargin: 6 * root.s
                anchors.bottom: parent.bottom
                visible: text !== ""
                text: root.scopeText
                font.pixelSize: Theme.px(8, root.s, 8)
            }

            Row {
                id: counts
                anchors.left: headlineLabel.right
                anchors.leftMargin: width > 0 ? 6 * root.s : 0
                anchors.verticalCenter: headlineLabel.verticalCenter
                height: headlineLabel.height
                spacing: 4 * root.s

                Dot {
                    visible: root.waitingText !== ""
                    color: Theme.accentFill
                }
                Label {
                    objectName: "waiting"
                    anchors.verticalCenter: parent.verticalCenter
                    visible: root.waitingText !== ""
                    text: root.waitingText
                    Accessible.name: root.waitingText + " waiting"
                }
                // Outlined, so it never reads as part of the waiting count.
                Rectangle {
                    anchors.verticalCenter: parent.verticalCenter
                    visible: root.unknownText !== ""
                    width: unknownLabel.implicitWidth + 8 * root.s
                    height: unknownLabel.implicitHeight + 2 * root.s
                    radius: height / 2
                    color: "transparent"
                    border.width: 1
                    border.color: Theme.hair

                    Label {
                        id: unknownLabel
                        objectName: "unknown"
                        anchors.centerIn: parent
                        visible: root.unknownText !== ""
                        text: root.unknownText
                        Accessible.name: PaseoStatus.unknown + " unknown"
                    }
                }
                Dot {
                    visible: root.live && (PaseoStatus.failed > 0 || PaseoStatus.permitsError !== "")
                    color: Theme.danger
                }
            }

            ActionButton {
                id: openPaseo
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                s: root.s
                compact: true
                enabled: PaseoStatus.enabled && !PaseoStatus.locked
                text: "Paseo ↗"
                Accessible.name: "Open Paseo"
                onClicked: {
                    PaseoStatus.openApp();
                    root.requestClose();
                }
            }
        }

        Label {
            objectName: "nativeIssue"
            width: parent.width
            visible: root.ready && !PaseoStatus.locked && !root.reviewing && PaseoStatus.nativeObservationIssue
            text: "Native source incomplete"
            color: Theme.danger
            activeFocusOnTab: true
            Accessible.role: Accessible.Button
            Accessible.name: root.coverageExpanded ? "Hide coverage details" : "Show coverage details"
            Keys.onReturnPressed: root.coverageExpanded = !root.coverageExpanded
            Keys.onSpacePressed: root.coverageExpanded = !root.coverageExpanded
            MouseArea {
                anchors.fill: parent
                onClicked: root.coverageExpanded = !root.coverageExpanded
            }
        }

        Flickable {
            id: coverageView
            objectName: "coverageDetails"
            width: parent.width
            visible: root.ready && !PaseoStatus.locked && !root.reviewing && root.coverageExpanded
                && root.diagnosticsAvailable
            contentHeight: coverageLines.height
            height: Math.min(contentHeight, Math.round(110 * root.s))
            clip: true
            boundsBehavior: Flickable.StopAtBounds
            activeFocusOnTab: contentHeight > height
            Accessible.role: Accessible.List
            Accessible.name: "Coverage details"
            Keys.onUpPressed: contentY = Math.max(0, contentY - 18 * root.s)
            Keys.onDownPressed: contentY = Math.min(Math.max(0, contentHeight - height), contentY + 18 * root.s)
            onVisibleChanged: if (!visible) contentY = 0

            Column {
                id: coverageLines
                width: coverageView.width
                spacing: Math.round(2 * root.s)

                Label {
                    width: parent.width
                    wrapMode: Text.WordWrap
                    text: "Only observed jobs are listed. Some app surfaces are unverified."
                }

                Repeater {
                    model: PaseoStatus.nativeCoverage
                    delegate: Label {
                        required property string modelData
                        width: parent.width
                        text: modelData
                        wrapMode: Text.WordWrap
                    }
                }
            }
        }

        Label {
            objectName: "idleListWarning"
            width: parent.width
            visible: root.ready && !PaseoStatus.locked && !root.ledgerShown && PaseoStatus.ledgerPartial
            text: "List may be incomplete"
            activeFocusOnTab: true
            Accessible.role: Accessible.Button
            Accessible.name: root.coverageExpanded ? "Hide coverage details" : "Show coverage details"
            Keys.onReturnPressed: root.coverageExpanded = !root.coverageExpanded
            Keys.onSpacePressed: root.coverageExpanded = !root.coverageExpanded
            MouseArea {
                anchors.fill: parent
                onClicked: root.coverageExpanded = !root.coverageExpanded
            }
        }

        Item {
            objectName: "ledger"
            width: parent.width
            height: (root.reviewing ? reviewColumn.height : ledger.height) + Math.round(4 * root.s)
            visible: root.ledgerShown || root.reviewing

            Column {
                id: ledger
                y: Math.round(2 * root.s)
                width: parent.width
                spacing: Math.round(3 * root.s)
                visible: !root.reviewing

                Hairline {}

                Flickable {
                    id: list
                    objectName: "jobList"
                    width: parent.width
                    height: Math.min(contentHeight, 6 * root.jobHeight)
                    contentHeight: rows.height
                    boundsBehavior: Flickable.StopAtBounds
                    clip: true
                    interactive: contentHeight > height
                    activeFocusOnTab: interactive
                    Accessible.role: Accessible.List
                    Accessible.name: "Active jobs"

                    function scrollBy(step) {
                        contentY = Math.max(0, Math.min(contentHeight - height, contentY + step));
                    }
                    Keys.onUpPressed: scrollBy(-root.jobHeight)
                    Keys.onDownPressed: scrollBy(root.jobHeight)
                    onInteractiveChanged: if (!interactive) contentY = 0

                    Column {
                        id: rows
                        width: list.width

                        Repeater {
                            model: root.listed

                            Item {
                                id: job
                                required property var modelData
                                required property int index
                                objectName: "job" + index
                                readonly property bool waits: modelData.state === "waiting"
                                readonly property bool usable: modelData.serverId !== "" && modelData.agentId !== ""
                                readonly property bool marked: usable && (jobArea.containsMouse || activeFocus)
                                width: rows.width
                                height: root.jobHeight
                                activeFocusOnTab: usable
                                Accessible.role: usable ? Accessible.Button : Accessible.StaticText
                                Accessible.name: (waits ? "Review " : usable ? "Open chat " : "")
                                    + modelData.model + " " + modelData.role + " " + (modelData.device || modelData.origin)
                                Accessible.onPressAction: activate()

                                function activate() {
                                    if (!usable)
                                        return;
                                    if (waits)
                                        root.startReview(modelData);
                                    else
                                        PaseoStatus.openAgent(modelData.serverId, modelData.agentId);
                                }
                                onActiveFocusChanged: if (activeFocus)
                                    list.contentY = Math.max(y + height - list.height, Math.min(list.contentY, y))
                                Keys.onPressed: event => {
                                    if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Space) {
                                        if (!event.isAutoRepeat)
                                            activate();
                                        event.accepted = true;
                                    }
                                }

                                Rectangle {
                                    anchors.fill: parent
                                    anchors.leftMargin: -5 * root.s
                                    anchors.rightMargin: -4 * root.s
                                    radius: Motion.rSmall * root.s
                                    color: job.marked ? Theme.frameBg : "transparent"
                                    border.width: job.activeFocus ? 1.5 : 0
                                    border.color: Theme.focusRing
                                }
                                MouseArea {
                                    id: jobArea
                                    anchors.fill: parent
                                    enabled: job.usable
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: job.activate()
                                }

                                Dot {
                                    id: mark
                                    visible: job.waits
                                    color: Theme.accentFill
                                }
                                Label {
                                    id: model
                                    objectName: "model" + job.index
                                    x: job.waits ? mark.width + 5 * root.s : 0
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: Math.min(implicitWidth, where.x - x - 8 * root.s)
                                    text: job.modelData.model === "unknown" ? "Unknown model" : job.modelData.model
                                    color: Theme.primaryText
                                    font.pixelSize: Theme.px(10, root.s, 9.5)
                                    font.weight: Font.DemiBold
                                }
                                Label {
                                    objectName: "role" + job.index
                                    readonly property real room: where.x - model.x - model.width - 14 * root.s
                                    anchors.left: model.right
                                    anchors.leftMargin: 6 * root.s
                                    anchors.baseline: model.baseline
                                    // The model wins: no fragment of a role.
                                    visible: text !== "" && (implicitWidth <= room || room >= 40 * root.s)
                                    width: Math.min(implicitWidth, room)
                                    text: job.modelData.role
                                }
                                Label {
                                    id: where
                                    objectName: "where" + job.index
                                    anchors.right: parent.right
                                    anchors.rightMargin: list.interactive ? 8 * root.s : 0
                                    anchors.baseline: model.baseline
                                    text: (job.waits ? "Waiting · " : "")
                                        + (job.modelData.device || (job.modelData.origin === "remote" ? "Remote" : "Local"))
                                        + (job.marked ? (job.waits ? "  ›" : "  ↗") : "")
                                    color: job.waits ? Theme.accentText : Theme.mutedText
                                    font.pixelSize: Theme.px(9, root.s, 8.5)
                                }
                            }
                        }
                    }

                    ScrollCue {
                        parent: list
                        flick: list
                        s: root.s
                        inset: 1
                    }
                }

                Label {
                    objectName: "noDetails"
                    width: parent.width
                    height: root.jobHeight
                    verticalAlignment: Text.AlignVCenter
                    visible: root.jobs.length === 0
                    text: PaseoStatus.ledgerPartial ? "List may be incomplete" : "Job details unavailable"
                }

                Item {
                    width: parent.width
                    height: root.expandable ? Math.round(24 * root.s) : Math.round(16 * root.s)
                    visible: root.expandable || root.ledgerNote !== ""

                    ActionButton {
                        id: more
                        objectName: "more"
                        x: -8 * root.s
                        anchors.verticalCenter: parent.verticalCenter
                        visible: root.expandable
                        s: root.s
                        compact: true
                        variant: "ghost"
                        text: root.expanded ? "Show less" : "Show " + (root.jobs.length - 3) + " more"
                        onClicked: {
                            list.contentY = 0;
                            root.expanded = !root.expanded;
                        }
                    }
                    Label {
                        objectName: "note"
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        width: Math.min(implicitWidth, parent.width - (more.visible ? more.width : 0))
                        text: root.ledgerNote
                    }
                }

                Hairline {}
            }

            Column {
                id: reviewColumn
                objectName: "review"
                y: Math.round(2 * root.s)
                width: parent.width
                spacing: Math.round(4 * root.s)
                visible: root.reviewing

                Hairline {}

                Item {
                    width: parent.width
                    height: back.height

                    ActionButton {
                        id: back
                        objectName: "back"
                        x: -8 * root.s
                        s: root.s
                        compact: true
                        variant: "ghost"
                        text: "← Back"
                        onClicked: PaseoStatus.endReview()
                    }
                    Label {
                        objectName: "position"
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        readonly property var job: root.reviewIndex < 0 ? null : root.waitingJobs[root.reviewIndex]
                        text: !job ? "" : (root.waitingJobs.length > 1
                                ? (root.reviewIndex + 1) + " of " + root.waitingJobs.length + " · " : "")
                            + (job.origin === "remote" ? "Remote" : "Local")
                            + (root.reviewData.moreRequests > 0 ? " · +" + root.reviewData.moreRequests + " here" : "")
                    }
                }

                // Wraps instead of eliding: the tool name is part of what is approved.
                Label {
                    objectName: "tool"
                    width: parent.width
                    wrapMode: Text.WrapAtWordBoundaryOrAnywhere
                    elide: Text.ElideNone
                    color: Theme.primaryText
                    font.pixelSize: Theme.px(10, root.s, 9.5)
                    font.weight: Font.DemiBold
                    text: !root.review ? "" : (root.review.model === "unknown" ? "Unknown model" : root.review.model)
                        + (root.reviewData.tool ? " · " + root.reviewData.tool : "")
                }

                Rectangle {
                    width: parent.width
                    height: detailView.height + Math.round(10 * root.s)
                    visible: !!root.reviewData.detail
                    radius: Motion.rSmall * root.s
                    color: "transparent"
                    border.width: detailView.activeFocus ? 1.5 : 1
                    border.color: detailView.activeFocus ? Theme.focusRing : Theme.hair

                    Flickable {
                        id: detailView
                        objectName: "detail"
                        x: Math.round(6 * root.s)
                        y: Math.round(5 * root.s)
                        width: parent.width - 2 * x
                        height: Math.min(contentHeight, Math.round(96 * root.s))
                        contentHeight: detailText.height
                        boundsBehavior: Flickable.StopAtBounds
                        clip: true
                        interactive: contentHeight > height
                        activeFocusOnTab: interactive
                        onContentYChanged: root.noteRead()

                        function scrollBy(step) {
                            contentY = Math.max(0, Math.min(contentHeight - height, contentY + step));
                        }
                        Keys.onUpPressed: scrollBy(-height / 2)
                        Keys.onDownPressed: scrollBy(height / 2)

                        Label {
                            id: detailText
                            objectName: "detailText"
                            width: detailView.width - (detailView.interactive ? 8 * root.s : 0)
                            wrapMode: Text.WrapAtWordBoundaryOrAnywhere
                            elide: Text.ElideNone
                            color: Theme.primaryText
                            text: root.reviewData.detail || ""
                        }

                        ScrollCue {
                            parent: detailView
                            flick: detailView
                            s: root.s
                            inset: 0
                        }
                    }
                }

                Label {
                    objectName: "status"
                    width: parent.width
                    wrapMode: Text.WordWrap
                    elide: Text.ElideNone
                    visible: text !== ""
                    text: {
                        if (!root.review)
                            return "";
                        switch (root.review.phase) {
                        case "loading": return "Loading request…";
                        case "error": return root.reviewReason || "Couldn't load this request";
                        case "changed": return "Request changed or expired";
                        case "unconfirmed": return "Outcome unconfirmed · check Paseo";
                        case "sending": return "Sending…";
                        }
                        if (PaseoStatus.openError !== "")
                            return PaseoStatus.openError;
                        if (root.deceptive)
                            return "Hidden characters in this action · review it in Paseo";
                        if (!root.mayAccept && !root.mayDeny)
                            return root.reviewReason || "Review this request in Paseo";
                        if (!root.readToEnd && detailView.interactive)
                            return "Scroll to the end to decide";
                        return root.reviewReason;
                    }
                }

                Row {
                    id: decisions
                    width: parent.width
                    spacing: Math.round(6 * root.s)
                    readonly property bool enabledNow: root.armed && root.review !== null
                        && root.review.phase === "ready" && !PaseoStatus.responding
                        && (!detailView.interactive || root.readToEnd)
                    readonly property int shown: (root.mayAccept ? 1 : 0) + (root.mayDeny ? 1 : 0)
                        + (openChat.visible ? 1 : 0) + (next.visible ? 1 : 0)
                    readonly property real cell: Math.floor((width - (shown - 1) * spacing) / Math.max(1, shown))

                    ActionButton {
                        objectName: "accept"
                        visible: root.mayAccept
                        width: decisions.cell
                        s: root.s
                        compact: true
                        variant: "primary"
                        enabled: decisions.enabledNow
                        text: "Accept once"
                        onClicked: PaseoStatus.respond("accept")
                    }
                    ActionButton {
                        objectName: "deny"
                        visible: root.mayDeny
                        width: decisions.cell
                        s: root.s
                        compact: true
                        variant: "danger"
                        enabled: decisions.enabledNow
                        text: "Deny"
                        onClicked: PaseoStatus.respond("deny")
                    }
                    ActionButton {
                        id: openChat
                        objectName: "openChat"
                        visible: root.review !== null && root.review.phase !== "loading"
                            && root.review.phase !== "sending" && !root.mayAccept && !root.mayDeny
                            || root.review !== null && (root.review.phase === "changed" || root.review.phase === "unconfirmed")
                        width: decisions.cell
                        s: root.s
                        compact: true
                        enabled: !PaseoStatus.opening
                        text: "Open in Paseo ↗"
                        onClicked: PaseoStatus.openAgent(root.review.serverId, root.review.agentId)
                    }
                    ActionButton {
                        id: next
                        objectName: "next"
                        visible: root.hasNext
                        width: decisions.cell
                        s: root.s
                        compact: true
                        enabled: !PaseoStatus.responding
                        text: "Next →"
                        onClicked: root.nextReview()
                    }
                }

                Hairline {}
            }
        }

        Row {
            x: root.nameWidth
            spacing: root.gap

            Repeater {
                model: ["5H LEFT", "WEEK LEFT"]

                Label {
                    required property string modelData
                    width: root.cellWidth
                    horizontalAlignment: Text.AlignRight
                    text: modelData
                    font.pixelSize: Theme.px(8, root.s, 8)
                    font.weight: Font.Bold
                }
            }
        }

        Repeater {
            model: root.providers

            Item {
                id: line
                required property var modelData
                required property int index
                z: root.providers.length - index
                readonly property var report: root.reportFor(modelData)
                readonly property string age: root.staleness(report)
                readonly property var shortWindow: root.quotaWindow(modelData, report, /session|5-hour|5h/i)
                readonly property var weekWindow: root.quotaWindow(modelData, report, /week/i)
                readonly property int shortLeft: shortWindow ? 100 - shortWindow.usedPct : -1
                readonly property int weekLeft: weekWindow ? 100 - weekWindow.usedPct : -1
                readonly property bool silent: shortLeft < 0 && weekLeft < 0

                width: content.width
                height: Math.round(24 * root.s)

                Item {
                    id: link
                    objectName: "appLink:" + line.modelData.name
                    readonly property bool installed: root.appEntry(line.modelData.ids) !== null
                    readonly property bool usable: installed && PaseoStatus.enabled && !PaseoStatus.locked
                    width: root.nameWidth
                    height: parent.height
                    enabled: usable
                    activeFocusOnTab: usable
                    Accessible.role: usable ? Accessible.Button : Accessible.StaticText
                    Accessible.name: usable ? "Open " + line.modelData.app : line.modelData.name
                    Accessible.focusable: usable
                    Accessible.onPressAction: activate()

                    function activate() {
                        root.openProvider(line.modelData);
                    }

                    Keys.onPressed: event => {
                        if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Space) {
                            if (!event.isAutoRepeat)
                                activate();
                            event.accepted = true;
                        }
                    }

                    Rectangle {
                        anchors.fill: parent
                        anchors.leftMargin: -5 * root.s
                        radius: Motion.rSmall * root.s
                        color: linkArea.containsMouse && link.usable ? Theme.frameBg : "transparent"
                        border.width: link.activeFocus ? 1.5 : 0
                        border.color: Theme.focusRing
                    }

                    Column {
                        anchors.verticalCenter: parent.verticalCenter
                        width: parent.width

                        Label {
                            width: parent.width
                            text: line.modelData.name + (link.installed ? " ↗" : "")
                            color: line.silent ? Theme.mutedText : Theme.primaryText
                            font.pixelSize: Theme.px(10.5, root.s, 9.5)
                            font.weight: Font.DemiBold
                        }
                        Label {
                            visible: line.age !== ""
                            text: line.age
                            font.pixelSize: Theme.px(8, root.s, 8)
                        }
                    }

                    MouseArea {
                        id: linkArea
                        anchors.fill: parent
                        enabled: link.usable
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: link.activate()
                    }
                }

                Row {
                    x: root.nameWidth
                    height: parent.height
                    spacing: root.gap

                    Meter {
                        objectName: "quota:" + line.modelData.name + ":short"
                        title: line.modelData.name + " five-hour quota"
                        value: line.shortLeft
                        remaining: QuotaPace.remainingValue(line.shortWindow, line.report, root.now)
                        pace: QuotaPace.tone(line.shortWindow, line.report, root.now)
                        overPace: QuotaPace.overPace(line.shortWindow, line.report, root.now)
                        stale: line.age !== ""
                    }
                    Meter {
                        objectName: "quota:" + line.modelData.name + ":week"
                        title: line.modelData.name + " weekly quota"
                        value: line.weekLeft
                        remaining: QuotaPace.remainingValue(line.weekWindow, line.report, root.now)
                        pace: QuotaPace.tone(line.weekWindow, line.report, root.now)
                        overPace: QuotaPace.overPace(line.weekWindow, line.report, root.now)
                        stale: line.age !== ""
                    }
                }
            }
        }
    }
}
