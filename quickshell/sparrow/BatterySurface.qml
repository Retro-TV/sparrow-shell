pragma ComponentBehavior: Bound

import QtQuick
import Quickshell.Services.UPower
import "Singletons"

/**
 * BATTERY surface: truthful power readout with a structured hero meter card
 * when a system battery is present, a clean EmptyState on AC-only desktops,
 * and peripheral battery tiles whenever wireless devices report charge.
 */
PillSurface {
    id: root

    mTop: 16
    mLeft: 19
    mRight: 19
    mBottom: 16

    implicitHeight: content.implicitHeight

    readonly property bool onBattery: UPower.onBattery
    readonly property bool batteryKnown: !!Battery.dev && Battery.dev.ready
    readonly property bool percentKnown: Battery.present && Number.isFinite(Battery.dev.percentage)
        && Battery.dev.percentage >= 0 && Battery.dev.percentage <= 1
    readonly property string powerStatus: {
        if (!Battery.present)
            return batteryKnown && !onBattery ? "On AC" : "";
        if (Battery.charging)
            return "Charging";
        if (Battery.discharging)
            return onBattery ? "On battery" : "On AC · Discharging";
        if (Battery.state === UPowerDeviceState.FullyCharged)
            return onBattery ? "Fully charged" : "On AC · Full";
        if (Battery.state === UPowerDeviceState.Unknown)
            return onBattery ? "On battery" : "On AC";
        return onBattery ? "On battery" : "On AC · Not charging";
    }
    readonly property bool rateKnown: Battery.present && Number.isFinite(Battery.rateW)
        && Math.abs(Battery.rateW) >= 0.05 && Battery.dev.changeRate > 0
    readonly property bool healthKnown: Battery.present && Battery.healthSupported
        && Number.isFinite(Battery.dev.healthPercentage) && Battery.dev.healthPercentage > 0
    readonly property bool capacityKnown: Battery.present && Number.isFinite(Battery.capacityWh)
        && Battery.capacityWh > 0

    readonly property point chargeHead: {
        void root.width;
        void root.height;
        void Battery.frac;
        void meter.width;
        return meter.mapToItem(root, meter.width * Battery.frac, meter.height / 2);
    }

    ameForm: percentKnown ? "seam" : "off"
    amePoint: chargeHead

    Column {
        id: content
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        spacing: 14 * root.s

        Item {
            width: parent.width
            height: 22 * root.s

            Text {
                id: batteryTitle
                anchors.left: parent.left
                anchors.verticalCenter: parent.verticalCenter
                text: "BATTERY"
                textFormat: Text.PlainText
                color: Theme.isLight ? Theme.secondaryText : Theme.subtle
                font.family: Theme.font
                font.pixelSize: 10 * root.s
                font.weight: Font.DemiBold
                font.capitalization: Font.AllUppercase
                font.letterSpacing: 1.6 * root.s
            }

            Text {
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                visible: root.powerStatus.length > 0
                text: root.powerStatus
                color: Battery.low ? Theme.danger : Battery.charging ? Theme.flameGlow : Theme.isLight ? Theme.secondaryText : Theme.dim
                font.family: Theme.font
                font.pixelSize: 9.5 * root.s
                font.weight: Font.Bold
                font.capitalization: Font.AllUppercase
                font.letterSpacing: 1.1 * root.s
            }
        }

        EmptyState {
            visible: !root.percentKnown
            s: root.s
            compact: true
            glyph: "bolt"
            title: Battery.present || !root.batteryKnown ? "Battery status unavailable" : "No system battery"
            subtitle: !Battery.present && root.batteryKnown && !root.onBattery
                ? "Running directly on AC power."
                : "No battery telemetry reported by UPower."
        }

        Rectangle {
            visible: root.percentKnown
            width: parent.width
            implicitHeight: heroCol.implicitHeight + 8 * root.s
            radius: Theme.styleGroupRadius * root.s
            color: Theme.styleGroupBg
            border.width: 0

            Column {
                id: heroCol
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                spacing: 9 * root.s

                Text {
                    id: pctText
                    width: parent.width
                    text: Battery.pct + "%"
                    textFormat: Text.PlainText
                    color: Battery.low ? Theme.danger : (Battery.charging ? Theme.accentText : Theme.primaryText)
                    font.family: Theme.font
                    font.pixelSize: 46 * root.s
                    font.weight: Font.Bold
                    font.letterSpacing: -1 * root.s
                    font.features: { "tnum": 1 }
                }

                Text {
                    readonly property real seconds: !Battery.present ? 0
                        : Battery.charging ? Battery.dev.timeToFull
                        : Battery.discharging && root.onBattery ? Battery.dev.timeToEmpty : 0
                    readonly property string body: Number.isFinite(seconds) && seconds >= 60
                        ? "About " + Battery.timeStr + (Battery.charging ? " to full" : " remaining") : ""
                    visible: body.length > 0
                    width: parent.width
                    elide: Text.ElideRight
                    text: body
                    textFormat: Text.PlainText
                    color: Theme.secondaryText
                    font.family: Theme.font
                    font.pixelSize: Theme.px(11, root.s, 10)
                    font.weight: Font.Medium
                }

                Rectangle {
                    id: meter
                    width: parent.width
                    height: 3 * root.s
                    radius: height / 2
                    color: Theme.isLight ? Theme.trackBg : Theme.threadBg

                    Rectangle {
                        anchors.left: parent.left
                        anchors.top: parent.top
                        anchors.bottom: parent.bottom
                        width: parent.width * Battery.frac
                        radius: parent.radius
                        gradient: Gradient {
                            orientation: Gradient.Horizontal
                            GradientStop { position: 0.0; color: Battery.low ? Theme.danger : (Battery.charging ? Theme.vermLit : Theme.vermDeep) }
                            GradientStop { position: 1.0; color: Battery.low ? Theme.danger : (Battery.charging ? Theme.flameGlow : Theme.vermLit) }
                        }
                    }
                }
            }
        }

        Column {
            width: parent.width
            visible: root.rateKnown || root.healthKnown || root.capacityKnown
            spacing: 6 * root.s

            component StatTile: Rectangle {
                id: stat
                property string label: ""
                property string value: ""
                property bool warm: false

                width: parent ? parent.width : 0
                height: 20 * root.s
                radius: Theme.styleGroupRadius * root.s
                color: Theme.styleGroupBg
                border.width: 0

                Text {
                    anchors.left: parent.left
                    anchors.leftMargin: 0
                    anchors.right: vText.left
                    anchors.rightMargin: 8 * root.s
                    anchors.verticalCenter: parent.verticalCenter
                    text: stat.label
                    textFormat: Text.PlainText
                    elide: Text.ElideRight
                    color: Theme.mutedText
                    font.family: Theme.font
                    font.pixelSize: Theme.px(9.5, root.s, 9)
                    font.weight: Font.Bold
                    font.capitalization: Font.AllUppercase
                    font.letterSpacing: 0.8 * root.s
                }

                Text {
                    id: vText
                    anchors.right: parent.right
                    anchors.rightMargin: 0
                    anchors.verticalCenter: parent.verticalCenter
                    text: stat.value
                    textFormat: Text.PlainText
                    color: stat.warm ? Theme.accentText : Theme.primaryText
                    font.family: Theme.font
                    font.pixelSize: 12.5 * root.s
                    font.weight: Font.DemiBold
                    font.features: { "tnum": 1 }
                }
            }

            StatTile {
                visible: root.rateKnown
                label: "Rate"
                value: (Battery.rateW > 0 ? "+" : "−") + Math.abs(Battery.rateW).toFixed(1) + " W"
                warm: Battery.charging
            }

            StatTile {
                visible: root.healthKnown
                label: "Health"
                value: Battery.health + "%"
                warm: true
            }

            StatTile {
                visible: root.capacityKnown
                label: "Capacity"
                value: Battery.capacityWh.toFixed(1) + " Wh"
            }
        }

        Column {
            width: parent.width
            visible: Peripherals.reporting.length > 0
            spacing: 6 * root.s

            Text {
                text: "PERIPHERALS"
                textFormat: Text.PlainText
                color: Theme.sectionText
                font.family: Theme.font
                font.pixelSize: Theme.px(9.5, root.s, 9)
                font.weight: Font.Bold
                font.letterSpacing: 1.2 * root.s
            }

            Repeater {
                model: Peripherals.reporting

                Rectangle {
                    id: perRow
                    required property var modelData
                    readonly property int pPct: Peripherals.pct(modelData)
                    readonly property bool pLow: pPct >= 0 && pPct <= Peripherals.lowAt

                    width: parent.width
                    height: 40 * root.s
                    radius: Theme.styleGroupRadius * root.s
                    color: Theme.styleGroupBg
                    border.width: Theme.studio ? 0 : 1
                    border.color: perRow.pLow ? Qt.alpha(Theme.danger, 0.45) : Theme.hairSoft

                    GlyphIcon {
                        id: perGlyph
                        anchors.left: parent.left
                        anchors.leftMargin: 10 * root.s
                        anchors.verticalCenter: parent.verticalCenter
                        width: 15 * root.s
                        height: 15 * root.s
                        name: Peripherals.glyphFor(perRow.modelData)
                        color: perRow.pLow ? Theme.danger : Theme.iconDim
                        stroke: 1.8
                    }

                    Column {
                        anchors.left: perGlyph.right
                        anchors.leftMargin: 9 * root.s
                        anchors.right: parent.right
                        anchors.rightMargin: 10 * root.s
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 4 * root.s

                        Item {
                            width: parent.width
                            height: perName.implicitHeight

                            Text {
                                id: perName
                                anchors.left: parent.left
                                anchors.right: perVal.left
                                anchors.rightMargin: 8 * root.s
                                text: perRow.modelData.model || "Peripheral"
                                textFormat: Text.PlainText
                                elide: Text.ElideRight
                                color: Theme.primaryText
                                font.family: Theme.font
                                font.pixelSize: Theme.px(11, root.s, 10)
                                font.weight: Font.DemiBold
                            }

                            Text {
                                id: perVal
                                anchors.right: parent.right
                                text: perRow.pPct + "%"
                                textFormat: Text.PlainText
                                color: perRow.pLow ? Theme.danger : Theme.secondaryText
                                font.family: Theme.font
                                font.pixelSize: Theme.px(10.5, root.s, 9.5)
                                font.weight: Font.DemiBold
                                font.features: { "tnum": 1 }
                            }
                        }

                        Rectangle {
                            width: parent.width
                            height: Math.max(2.5, 3 * root.s)
                            radius: height / 2
                            color: Theme.trackBg

                            Rectangle {
                                anchors.left: parent.left
                                anchors.top: parent.top
                                anchors.bottom: parent.bottom
                                width: parent.width * Math.max(0, Math.min(1, perRow.pPct / 100))
                                radius: parent.radius
                                color: perRow.pLow ? Theme.danger : Theme.accentFill
                            }
                        }
                    }
                }
            }
        }
    }
}
