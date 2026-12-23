pragma ComponentBehavior: Bound

import QtQuick
import "Singletons"
import "lib/pill-modules.js" as Modules

/** Sparrow Pill visibility and appearance preferences. */
SettingsSurface {
    id: root
    objectName: "pillSettingsPage"

    backSurface: "settings"
    property string openPicker: ""
    property bool outputsExpanded: false
    property bool controlsOpen: false
    property string controlsFace: "expanded"
    readonly property string controlsOutput: selectedOutput ? selectedOutputIdentity : ""
    readonly property var storedModules: Flags.pillOutputValue(controlsOutput, "modules", null)
    readonly property var sharedModules: Modules.resolve(Flags.pillModules, null, controlsFace)
    readonly property var effectiveModules: Modules.resolve(Flags.pillModules, storedModules, controlsFace)
    readonly property bool customFace: Modules.read(controlsOutput ? storedModules : Flags.pillModules,
        controlsFace) !== null
    readonly property var controlOptions: [
        { key: "weather", label: "Weather" },
        { key: "tray", label: "System tray" },
        { key: "paseo", label: "Paseo badge" },
        { key: "dnd", label: "Pin Do Not Disturb" },
        { key: "awake", label: "Pin Keep Awake" },
        { key: "wifi", label: "Wi-Fi" },
        { key: "bluetooth", label: "Bluetooth" },
        { key: "battery", label: "Battery" },
        { key: "inbox", label: "Inbox" },
        { key: "mixer", label: "Mixer" },
        { key: "system", label: "System" },
        { key: "recorder", label: "Recorder" },
        { key: "power", label: "Power" }
    ].filter(option => Object.prototype.hasOwnProperty.call(Modules.resolve(null, null, controlsFace), option.key))

    property int moduleRowsRevision: 0
    function refreshModuleRows() { ++moduleRowsRevision; }

    function writeModules(value) {
        if (controlsOutput)
            Flags.setPillOutputValue(controlsOutput, "modules", value);
        else
            Flags.pillModules = value || {};
    }

    function setModule(key, value) {
        writeModules(Modules.set(Flags.pillModules, storedModules, !!controlsOutput,
            controlsFace, key, value));
    }

    function resetControls() {
        writeModules(Modules.reset(controlsOutput ? storedModules : Flags.pillModules, controlsFace));
    }

    function showControls(open) {
        controlsOpen = open;
        openPicker = "";
        settingsFlick.contentY = 0;
        focusRowItem = null;
        kbIndex = -1;
    }

    function setControlsFace(face) {
        controlsFace = face;
        settingsFlick.contentY = 0;
    }

    onFocusRowItemChanged: {
        if (!controlsOpen || !focusRowItem)
            return;
        const y = focusRowItem.mapToItem(body, 0, 0).y;
        if (y < settingsFlick.contentY)
            settingsFlick.contentY = y;
        else if (y + focusRowItem.height > settingsFlick.contentY + settingsFlick.height)
            settingsFlick.contentY = y + focusRowItem.height - settingsFlick.height;
    }
    /** Empty selects the global defaults; otherwise this is a Niri output identity. */
    property string selectedOutputIdentity: ""

    readonly property var outputs: (Niri.numberedOutputs || []).filter(function (output) {
        return output && output.enabled;
    })
    readonly property var selectedOutput: root.outputByIdentity(selectedOutputIdentity)
    readonly property var outputOptions: {
        var options = [{ label: "All displays · Default", value: "" }];
        for (var i = 0; i < outputs.length; i++)
            options.push({ label: root.outputLabel(outputs[i]),
                value: String(outputs[i].identity || outputs[i].name) });
        return options;
    }
    readonly property var scalePresets: [
        { label: "90%", value: 0.9 }, { label: "100%", value: 1.0 },
        { label: "110%", value: 1.1 }, { label: "125%", value: 1.25 }
    ]
    readonly property var gapPresets: {
        var result = [];
        for (var i = 0; i <= 20; i++) {
            var value = i / 10;
            result.push({ label: value.toFixed(1) + "×", value: value });
        }
        return result;
    }
    readonly property var gapOffsetPresets: {
        var result = [{ label: "0 px", value: 0 }];
        for (var i = 4; i <= 40; i += 4)
            result.push({ label: (i > 0 ? "+" : "") + i + " px", value: i });
        return result;
    }

    implicitHeight: Math.min(content.implicitHeight + 18 * root.s, 510 * root.s)

    function outputLabel(output) {
        var number = Niri.monitorNumberForOutput(output.name);
        var label = output.label || output.name;
        return (number > 0 ? "Display " + number + " · " : "") + label;
    }

    function outputByIdentity(identity) {
        var key = String(identity || "");
        for (var i = 0; i < outputs.length; i++)
            if (String(outputs[i].identity || outputs[i].name) === key)
                return outputs[i];
        return null;
    }

    function chooseInitialOutput() {
        var requested = Flags.pillSettingsOutputIdentity;
        if (root.outputByIdentity(requested))
            root.selectedOutputIdentity = requested;
        else if (!root.outputByIdentity(root.selectedOutputIdentity))
            root.selectedOutputIdentity = "";
        Flags.pillSettingsOutputIdentity = "";
    }

    function formatSetting(key, value) {
        var n = Number(value);
        if (key === "uiScale") return Math.round(n * 100) + "%";
        if (key === "topGap") return n.toFixed(1) + "×";
        if (key === "pillGap") return (n > 0 ? "+" : "") + n.toFixed(0) + " px";
        return String(value);
    }

    function defaultValue(key) {
        return Number(Flags[key]);
    }

    function storedOutputValue(key) {
        if (!root.selectedOutput)
            return null;
        var value = Flags.pillOutputValue(root.selectedOutputIdentity, key, null);
        return value === null || value === undefined ? null : Number(value);
    }

    function settingValue(key) {
        var value = root.storedOutputValue(key);
        var resolved = value === null ? root.defaultValue(key) : value;
        if (key === "pillGap")
            return Math.max(-Flags.niriLayoutGaps, Math.min(40, resolved));
        return resolved;
    }

    function settingChoice(key) {
        return root.selectedOutput && root.storedOutputValue(key) === null
            ? "inherit" : root.settingValue(key);
    }

    function setSettingValue(key, value) {
        if (root.selectedOutput) {
            Flags.setPillOutputValue(root.selectedOutputIdentity, key,
                value === "inherit" ? null : Number(value));
            return;
        }
        if (value !== "inherit")
            Flags[key] = Number(value);
    }

    function settingOptions(key) {
        var source = key === "uiScale" ? scalePresets
            : (key === "topGap" ? gapPresets : gapOffsetPresets);
        var options = source.slice();
        if (root.selectedOutput) {
            options.unshift({ label: "Default · " + root.formatSetting(key, root.defaultValue(key)),
                value: "inherit" });
        }
        var selected = root.settingChoice(key);
        if (selected !== "inherit" && !options.some(function (option) { return option.value === selected; }))
            options.push({ label: root.formatSetting(key, selected), value: selected });
        return options;
    }

    function numericBounds(key) {
        if (key === "uiScale") return { from: 0.5, to: 2.0, decimals: 0, factor: 100, unit: "%" };
        if (key === "topGap") return { from: 0, to: 2, decimals: 1, factor: 1, unit: "×" };
        return { from: -Math.max(0, Flags.niriLayoutGaps), to: 40, decimals: 0, factor: 1, unit: " px" };
    }

    function buildRows() {
        const scope = { item: outputRow, kind: "seg", vals: outputOptions.map(o => o.value),
            get: () => root.selectedOutputIdentity, set: v => root.selectedOutputIdentity = v };
        if (controlsOpen) {
            const rows = outputs.length > 0 ? [scope] : [];
            rows.push({ item: faceRow, kind: "seg", vals: ["expanded", "rest"],
                get: () => root.controlsFace, set: v => root.setControlsFace(v) });
            if (customFace)
                rows.push({ item: resetRow, kind: "seg", vals: [true],
                    get: () => false, set: () => root.resetControls() });
            void moduleRowsRevision;
            for (let i = 0; i < moduleRows.count; ++i) {
                const row = moduleRows.itemAt(i);
                if (row)
                    rows.push({ item: row, kind: "toggle", get: () => row.checked, set: v => row.setChecked(v) });
            }
            return rows;
        }
        var result = [
            { item: controlsRow, kind: "toggle", get: () => false, set: v => root.showControls(v) },
            { item: modeRow, kind: "seg", vals: ["all", "selected"],
                get: function () { return Flags.pillDisplayMode; },
                set: function (value) { Flags.pillDisplayMode = value; } },
            { item: revealRow, kind: "seg", vals: ["always", "hover"],
                get: function () { return Flags.pillRevealMode; },
                set: function (value) { Flags.pillRevealMode = value; } }
        ];
        if (Flags.pillDisplayMode === "selected") {
            result.push({ item: outputSummaryRow, kind: "toggle",
                get: function () { return root.outputsExpanded; },
                set: function (value) { root.outputsExpanded = value; } });
            if (root.outputsExpanded) for (var i = 0; i < outputRepeater.count; i++) {
                let entry = outputRepeater.itemAt(i);
                if (entry && entry.rowItem)
                    result.push({ item: entry.rowItem, kind: "toggle",
                        get: function () { return entry.outputEnabled; },
                        set: function (value) { entry.setOutputEnabled(value); } });
            }
        }
        if (root.outputs.length > 0)
            result.push(scope);
        result.push(
            { item: scaleRow, kind: "seg", vals: root.settingOptions("uiScale").map(function (o) { return o.value; }),
                get: function () { return root.settingChoice("uiScale"); },
                set: function (v) { root.setSettingValue("uiScale", v); } },
            { item: gapRow, kind: "seg", vals: root.settingOptions("topGap").map(function (o) { return o.value; }),
                get: function () { return root.settingChoice("topGap"); },
                set: function (v) { root.setSettingValue("topGap", v); } },
            { item: pillGapRow, kind: "seg", vals: root.settingOptions("pillGap").map(function (o) { return o.value; }),
                get: function () { return root.settingChoice("pillGap"); },
                set: function (v) { root.setSettingValue("pillGap", v); } }
        );
        return result;
    }

    readonly property bool noOutputsSelected: Flags.pillDisplayMode === "selected"
        && root.outputs.length > 0
        && !root.outputs.some(function (output) {
            return Flags.pillOutputValue(String(output.identity || output.name), "enabled", false) === true;
        })

    onActiveChanged: if (active) {
        chooseInitialOutput();
        showControls(false);
    }
    onOutputsChanged: if (active) chooseInitialOutput()
    rows: buildRows()

    Column {
        id: content
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        spacing: 0

        SettingsHeader {
            s: root.s
            title: root.controlsOpen ? "PILL CONTROLS" : "PILL"
            showBack: true
            showDivider: true
        }

        Item { width: 1; height: 6 * root.s }

        Item {
            width: parent.width
            height: Math.min(body.implicitHeight, 430 * root.s)

        Flickable {
            id: settingsFlick
            anchors.fill: parent
            contentWidth: width
            contentHeight: body.implicitHeight
            clip: true
            boundsBehavior: Flickable.StopAtBounds

            Column {
                id: body
                width: parent.width
                spacing: 0

                SettingsRow {
                    id: controlsRow
                    objectName: "pillControlsEntry"
                    visible: !root.controlsOpen
                    surface: root
                    icon: "pill"
                    name: "Controls"

                    GlyphIcon {
                        width: 15 * root.s
                        height: width
                        name: "chevron-right"
                        color: Theme.iconDim
                    }
                }

                SettingsRow {
                    id: modeRow
                    visible: !root.controlsOpen
                    surface: root
                    icon: "monitor"
                    name: "Show on"
                    SettingsSeg {
                        s: root.s
                        options: [{ label: "All", value: "all" }, { label: "Selected", value: "selected" }]
                        value: Flags.pillDisplayMode
                        onPicked: value => Flags.pillDisplayMode = value
                    }
                }

                SettingsRow {
                    id: revealRow
                    visible: !root.controlsOpen
                    surface: root
                    icon: "pill"
                    name: "Reveal"
                    sub: root.noOutputsSelected ? "Hover fallback while all displays are hidden" : "Always visible or reveal on hover"
                    SettingsSeg {
                        s: root.s
                        options: [{ label: "Always", value: "always" }, { label: "Hover", value: "hover" }]
                        value: Flags.pillRevealMode
                        onPicked: value => Flags.pillRevealMode = value
                    }
                }

                SettingsRow {
                    id: outputSummaryRow
                    surface: root
                    visible: !root.controlsOpen && Flags.pillDisplayMode === "selected"
                    icon: "monitor"
                    name: "Displays"
                    sub: root.outputs.filter(function (output) {
                        return Flags.pillOutputValue(String(output.identity || output.name), "enabled", false) === true;
                    }).length + " of " + root.outputs.length + " selected"
                    GlyphIcon {
                        width: 14 * root.s
                        height: 14 * root.s
                        name: root.outputsExpanded ? "chevron-up" : "chevron-down"
                        color: Theme.iconDim
                        stroke: 2
                    }
                }

                Repeater {
                    id: outputRepeater
                    model: root.outputs

                    delegate: Item {
                        id: displayEntry
                        required property var modelData
                        property var rowItem: null
                        readonly property string outputIdentity: String(modelData.identity || modelData.name)
                        readonly property bool outputEnabled: Flags.pillOutputValue(outputIdentity, "enabled", false) === true

                        function setOutputEnabled(value) {
                            Flags.setPillOutputEnabled(outputIdentity, value);
                        }

                        width: parent.width
                        height: screenRow.visible ? screenRow.height : 0

                        SettingsRow {
                            id: screenRow
                            surface: root
                            visible: !root.controlsOpen && Flags.pillDisplayMode === "selected" && root.outputsExpanded
                            icon: "monitor"
                            name: root.outputLabel(displayEntry.modelData)
                            sub: displayEntry.modelData.name

                            LinkToggle {
                                s: root.s
                                on: displayEntry.outputEnabled
                                onToggled: displayEntry.setOutputEnabled(!displayEntry.outputEnabled)
                            }
                        }

                        Component.onCompleted: rowItem = screenRow
                    }
                }

                SettingsRow {
                    id: outputRow
                    surface: root
                    visible: root.outputs.length > 0
                    name: "Settings for"
                    icon: "monitor"
                    DisplayPicker {
                        width: 225 * root.s
                        height: implicitHeight
                        s: root.s
                        label: ""
                        labelWidth: 0
                        options: root.outputOptions
                        value: root.selectedOutputIdentity
                        open: root.openPicker === "output"
                        onRequestToggle: root.openPicker = root.openPicker === "output" ? "" : "output"
                        onPicked: value => {
                            root.selectedOutputIdentity = value;
                            root.openPicker = "";
                        }
                    }
                }

                SettingsRow {
                    id: faceRow
                    visible: root.controlsOpen
                    surface: root
                    name: "Face"
                    sub: root.controlsFace === "rest" && (Flags.pillRevealMode === "hover" || root.noOutputsSelected)
                        ? "Hover mode skips Rest" : ""

                    SettingsSeg {
                        s: root.s
                        options: [{ label: "Expanded", value: "expanded" }, { label: "Rest", value: "rest" }]
                        value: root.controlsFace
                        onPicked: value => root.setControlsFace(value)
                    }
                }

                SettingsRow {
                    id: resetRow
                    objectName: "pillControlsReset"
                    visible: root.controlsOpen
                    enabled: root.customFace
                    surface: root
                    name: root.controlsOutput ? (root.customFace ? "Display override" : "Uses default")
                        : "Shared default"

                    SettingsSeg {
                        s: root.s
                        options: [{ label: root.controlsOutput ? "Use default" : "Reset", value: true }]
                        onPicked: root.resetControls()
                    }
                }

                Repeater {
                    id: moduleRows
                    model: root.controlsOpen ? root.controlOptions : []
                    onItemAdded: Qt.callLater(root.refreshModuleRows)
                    onItemRemoved: Qt.callLater(root.refreshModuleRows)

                    SettingsRow {
                        id: moduleRow
                        required property var modelData
                        readonly property bool checked: root.effectiveModules[modelData.key] === true
                        function setChecked(value) { root.setModule(modelData.key, value); }

                        objectName: "pillControl:" + modelData.key
                        surface: root
                        compact: true
                        name: modelData.label
                        sub: root.controlsOutput && checked !== root.sharedModules[modelData.key]
                            ? (root.sharedModules[modelData.key] ? "Default on" : "Default off") : ""

                        LinkToggle {
                            s: root.s
                            on: moduleRow.checked
                            Accessible.name: moduleRow.name
                            onToggled: moduleRow.setChecked(!moduleRow.checked)
                        }
                    }
                }

                SettingsRow {
                    id: scaleRow
                    visible: !root.controlsOpen
                    surface: root
                    name: "Pill size"
                    icon: "scaling"
                    PillValueControl {
                        id: scaleControl
                        s: root.s
                        value: root.settingValue("uiScale")
                        inherited: !!root.selectedOutput && root.storedOutputValue("uiScale") === null
                        options: root.settingOptions("uiScale")
                        open: root.openPicker === "uiScale"
                        from: root.numericBounds("uiScale").from
                        to: root.numericBounds("uiScale").to
                        decimals: root.numericBounds("uiScale").decimals
                        displayFactor: root.numericBounds("uiScale").factor
                        unit: root.numericBounds("uiScale").unit
                        onRequestToggle: root.openPicker = root.openPicker === "uiScale" ? "" : "uiScale"
                        onPicked: value => root.setSettingValue("uiScale", value)
                        onEdited: value => root.setSettingValue("uiScale", value)
                    }
                }

                SettingsRow {
                    id: gapRow
                    visible: !root.controlsOpen
                    surface: root
                    name: "Top spacing"
                    icon: "arrow-up"
                    PillValueControl {
                        id: gapControl
                        s: root.s
                        value: root.settingValue("topGap")
                        inherited: !!root.selectedOutput && root.storedOutputValue("topGap") === null
                        options: root.settingOptions("topGap")
                        open: root.openPicker === "topGap"
                        from: root.numericBounds("topGap").from
                        to: root.numericBounds("topGap").to
                        decimals: root.numericBounds("topGap").decimals
                        displayFactor: root.numericBounds("topGap").factor
                        unit: root.numericBounds("topGap").unit
                        onRequestToggle: root.openPicker = root.openPicker === "topGap" ? "" : "topGap"
                        onPicked: value => root.setSettingValue("topGap", value)
                        onEdited: value => root.setSettingValue("topGap", value)
                    }
                }

                SettingsRow {
                    id: pillGapRow
                    visible: !root.controlsOpen
                    surface: root
                    icon: "arrow-down-up"
                    name: "Pill gap"
                    last: true
                    PillValueControl {
                        id: pillGapControl
                        s: root.s
                        value: root.settingValue("pillGap")
                        inherited: !!root.selectedOutput && root.storedOutputValue("pillGap") === null
                        options: root.settingOptions("pillGap")
                        open: root.openPicker === "pillGap"
                        from: root.numericBounds("pillGap").from
                        to: root.numericBounds("pillGap").to
                        decimals: root.numericBounds("pillGap").decimals
                        displayFactor: root.numericBounds("pillGap").factor
                        unit: root.numericBounds("pillGap").unit
                        onRequestToggle: root.openPicker = root.openPicker === "pillGap" ? "" : "pillGap"
                        onPicked: value => root.setSettingValue("pillGap", value)
                        onEdited: value => root.setSettingValue("pillGap", value)
                    }
                }

                Text {
                    visible: !root.controlsOpen && root.outputs.length === 0
                    width: parent.width - 24 * root.s
                    anchors.horizontalCenter: parent.horizontalCenter
                    text: "Connect a display to set per-display Pill options."
                    color: Theme.mutedText
                    font.family: Theme.font
                    font.pixelSize: 10.5 * root.s
                    wrapMode: Text.WordWrap
                    topPadding: 8 * root.s
                }

                Item { width: 1; height: 12 * root.s }
            }
        }
        ScrollCue { flick: settingsFlick; s: root.s }
        WheelScroller { anchors.fill: parent; s: root.s; flick: settingsFlick }
        }
    }
}
