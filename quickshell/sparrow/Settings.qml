pragma ComponentBehavior: Bound

import QtQuick
import "Singletons"

/**
 * SETTINGS index: a short list of categories. Each row carries its icon and
 * name, and morphs the pill into that category's sub-surface.
 * Arrow keys move the focused row with the glowing seam and Return opens it.
 */
SettingsSurface {
    id: root

    implicitHeight: content.implicitHeight

    rows: [
        { item: appearanceRow, kind: "nav", surface: "appearance" },
        { item: pillRow, kind: "nav", surface: "pillsettings" },
        { item: lookRow, kind: "nav", surface: "look" },
        { item: displayRow, kind: "nav", surface: "display" },
        { item: inputRow, kind: "nav", surface: "input" },
        { item: keybindsRow, kind: "nav", surface: "keybinds" },
        { item: idleRow, kind: "nav", surface: "idlelock" },
        { item: apiKeysRow, kind: "nav", surface: "api-keys" },
        { item: gettingStartedRow, kind: "nav", surface: "getting-started" },
        { item: aiSetupRow, kind: "nav", surface: "ai-setup" },
        { item: diagnosticsRow, kind: "nav", surface: "diagnostics" }
    ]

    Column {
        id: content
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        spacing: 0

        SettingsHeader {
            s: root.s
            title: "SETTINGS"
        }

        SettingsRow {
            id: appearanceRow
            surface: root
            icon: "sparkles"
            name: "Appearance"

            GlyphIcon {
                width: 16 * root.s
                height: 16 * root.s
                name: "chevron-right"
                color: root.focusRowItem === appearanceRow ? Theme.cream : Theme.iconDim
                stroke: 2.2
            }
        }

        SettingsRow {
            id: pillRow
            surface: root
            icon: "pill"
            name: "Pill"

            GlyphIcon {
                width: 16 * root.s
                height: 16 * root.s
                name: "chevron-right"
                color: root.focusRowItem === pillRow ? Theme.cream : Theme.iconDim
                stroke: 2.2
            }
        }

        SettingsRow {
            id: lookRow
            surface: root
            icon: "app-window"
            name: "Look"

            GlyphIcon {
                width: 16 * root.s
                height: 16 * root.s
                name: "chevron-right"
                color: root.focusRowItem === lookRow ? Theme.cream : Theme.iconDim
                stroke: 2.2
            }
        }

        SettingsRow {
            id: displayRow
            surface: root
            icon: "monitor"
            name: "Display"

            GlyphIcon {
                width: 16 * root.s
                height: 16 * root.s
                name: "chevron-right"
                color: root.focusRowItem === displayRow ? Theme.cream : Theme.iconDim
                stroke: 2.2
            }
        }

        SettingsRow {
            id: inputRow
            surface: root
            icon: "mouse"
            name: "Input"

            GlyphIcon {
                width: 16 * root.s
                height: 16 * root.s
                name: "chevron-right"
                color: root.focusRowItem === inputRow ? Theme.cream : Theme.iconDim
                stroke: 2.2
            }
        }

        SettingsRow {
            id: keybindsRow
            surface: root
            icon: "keyboard"
            name: "Keybinds"

            GlyphIcon {
                width: 16 * root.s
                height: 16 * root.s
                name: "chevron-right"
                color: root.focusRowItem === keybindsRow ? Theme.cream : Theme.iconDim
                stroke: 2.2
            }
        }

        SettingsRow {
            id: idleRow
            surface: root
            icon: "lock"
            name: "Idle / Lock"
            GlyphIcon {
                width: 16 * root.s
                height: 16 * root.s
                name: "chevron-right"
                color: root.focusRowItem === idleRow ? Theme.cream : Theme.iconDim
                stroke: 2.2
            }
        }

        SettingsRow {
            id: apiKeysRow
            surface: root
            icon: "lock"
            name: "API Keys"

            GlyphIcon {
                width: 16 * root.s
                height: 16 * root.s
                name: "chevron-right"
                color: root.focusRowItem === apiKeysRow ? Theme.cream : Theme.iconDim
                stroke: 2.2
            }
        }

        SettingsRow {
            id: gettingStartedRow
            surface: root
            icon: "sparkles"
            name: "Getting Started"

            GlyphIcon {
                width: 16 * root.s
                height: 16 * root.s
                name: "chevron-right"
                color: root.focusRowItem === gettingStartedRow ? Theme.cream : Theme.iconDim
                stroke: 2.2
            }
        }

        SettingsRow {
            id: aiSetupRow
            surface: root
            icon: "sparkles"
            name: "AI Setup"

            GlyphIcon {
                width: 16 * root.s
                height: 16 * root.s
                name: "chevron-right"
                color: root.focusRowItem === aiSetupRow ? Theme.cream : Theme.iconDim
                stroke: 2.2
            }
        }

        SettingsRow {
            id: diagnosticsRow
            surface: root
            icon: "activity"
            name: "Diagnostics"
            last: true

            GlyphIcon {
                width: 16 * root.s
                height: 16 * root.s
                name: "chevron-right"
                color: root.focusRowItem === diagnosticsRow ? Theme.cream : Theme.iconDim
                stroke: 2.2
            }
        }

    }
}
