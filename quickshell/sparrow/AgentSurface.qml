pragma ComponentBehavior: Bound

import QtQuick
import "Singletons"

/**
 * Glanceable local Paseo pill: running count, an attention dot and the quota
 * left for GPT, Claude and Gemini. Everything else lives in Paseo.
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
        { name: "GPT", source: /codex|openai/i, window: null },
        { name: "Claude", source: /^claude/i, window: null },
        { name: "Gemini", source: /gemini|antigravity/i, window: /gemini/i }
    ]
    readonly property real nameWidth: Math.round(58 * root.s)
    readonly property real gap: Math.round(10 * root.s)
    readonly property real cellWidth: Math.floor((content.width - nameWidth - gap) / 2)

    property bool holding: false
    function hold(on) {
        if (on === holding)
            return;
        holding = on;
        PaseoStatus.viewers += on ? 1 : -1;
    }
    onOpenChanged: {
        hold(open);
    }
    Component.onCompleted: hold(open)
    Component.onDestruction: hold(false)

    function reportFor(provider) {
        if (!ready)
            return null;
        return PaseoStatus.usage.find(r => provider.source.test(r.source)) || null;
    }

    /** Percent left in the tightest matching window, or -1 when unknown. */
    function remaining(provider, report, kind) {
        let used = -1;
        for (const w of (report ? report.windows : [])) {
            if ((!provider.window || provider.window.test(w.label)) && kind.test(w.label))
                used = Math.max(used, w.usedPct);
        }
        return used < 0 ? -1 : 100 - used;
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
        width: root.cellWidth
        height: parent ? parent.height : 0

        Rectangle {
            anchors.left: parent.left
            anchors.right: percent.left
            anchors.rightMargin: 5 * root.s
            anchors.verticalCenter: parent.verticalCenter
            height: Math.max(3, Math.round(4 * root.s))
            radius: height / 2
            color: Theme.hair

            Rectangle {
                width: meter.value < 0 ? 0 : parent.width * meter.value / 100
                height: parent.height
                radius: height / 2
                color: meter.value <= 10 ? Theme.danger : Theme.accentFill
                opacity: meter.stale ? 0.4 : 1
            }
        }

        Label {
            id: percent
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            width: Math.round(30 * root.s)
            horizontalAlignment: Text.AlignRight
            text: meter.value < 0 ? "—" : meter.value + "%"
            color: meter.value < 0 || meter.stale ? Theme.mutedText
                : (meter.value <= 10 ? Theme.danger : Theme.primaryText)
            font.weight: Font.DemiBold
            font.features: { "tnum": 1 }
        }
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
            width: parent.width
            height: Math.round(26 * root.s)

            Row {
                anchors.left: parent.left
                anchors.verticalCenter: parent.verticalCenter
                height: parent.height
                spacing: 6 * root.s

                GlyphIcon {
                    anchors.verticalCenter: parent.verticalCenter
                    width: 14 * root.s
                    height: width
                    name: "activity"
                    color: PaseoStatus.ok && PaseoStatus.running > 0 ? Theme.accentFill : Theme.iconDim
                    stroke: 1.8
                }

                Label {
                    anchors.verticalCenter: parent.verticalCenter
                    color: PaseoStatus.ok ? Theme.primaryText : Theme.mutedText
                    font.pixelSize: Theme.px(11.5, root.s, 10.5)
                    font.weight: Font.DemiBold
                    text: PaseoStatus.ok ? PaseoStatus.running + " running"
                        : (PaseoStatus.polled ? "No signal" : "Checking…")
                }

                Dot {
                    visible: waitingLabel.visible
                    color: Theme.accentFill
                }
                Label {
                    id: waitingLabel
                    anchors.verticalCenter: parent.verticalCenter
                    visible: PaseoStatus.ok && PaseoStatus.waiting > 0
                    text: PaseoStatus.waiting + " waiting"
                }

                Dot {
                    visible: PaseoStatus.ok && (PaseoStatus.failed > 0 || PaseoStatus.permitsError !== "")
                    color: Theme.danger
                }
            }

            ActionButton {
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
                readonly property var report: root.reportFor(modelData)
                readonly property string age: root.staleness(report)
                readonly property int shortLeft: root.remaining(modelData, report, /session|5-hour|5h/i)
                readonly property int weekLeft: root.remaining(modelData, report, /week/i)
                readonly property bool silent: shortLeft < 0 && weekLeft < 0

                width: content.width
                height: Math.round(24 * root.s)

                Column {
                    anchors.verticalCenter: parent.verticalCenter
                    width: root.nameWidth

                    Label {
                        text: line.modelData.name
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

                Row {
                    x: root.nameWidth
                    height: parent.height
                    spacing: root.gap

                    Meter {
                        value: line.shortLeft
                        stale: line.age !== ""
                    }
                    Meter {
                        value: line.weekLeft
                        stale: line.age !== ""
                    }
                }
            }
        }
    }
}
