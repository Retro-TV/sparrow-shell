#!/usr/bin/env python3
"""Offscreen teardown test for Tray.qml with stubbed tray/menu services.

Never touches the desktop or D-Bus. Usage: run.py [path/to/Tray.qml]
"""
import os
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

REPO = Path(__file__).resolve().parents[2]

FILES = {
    "Quickshell/qmldir": "module Quickshell\nQsMenuOpener 1.0 QsMenuOpener.qml\nQsMenuButtonType 1.0 QsMenuButtonType.qml\n",
    "Quickshell/QsMenuOpener.qml": "import QtQuick\nQtObject {\n property var menu: null\n"
        " property var children: ({ values: menu ? menu.entries : [] })\n}\n",
    "Quickshell/QsMenuButtonType.qml": "import QtQuick\nQtObject { enum Kind { None, CheckBox, RadioButton } }\n",
    "Quickshell/Services/SystemTray/qmldir": "module Quickshell.Services.SystemTray\nsingleton SystemTray 1.0 SystemTray.qml\n",
    "Quickshell/Services/SystemTray/SystemTray.qml": "pragma Singleton\nimport QtQuick\nQtObject {\n"
        " property QtObject items: QtObject { property var values: [] }\n}\n",
    "Singletons/qmldir": "singleton Theme Theme.qml\nsingleton Motion Motion.qml\n",
    "Singletons/Motion.qml": "pragma Singleton\nimport QtQuick\nQtObject { property int fast: 1 }\n",
    "Singletons/Theme.qml": "pragma Singleton\nimport QtQuick\nQtObject {\n property string font: 'Sans'\n"
        " property bool studio: false\n function px(a, s, m) { return Math.max(m, a * s) }\n"
        + "".join(f" property color {name}: '#888888'\n" for name in (
            "styleGroupBg styleGroupBorder frameBg focusRing hair accentContainer vermLit border "
            "disabledText primaryText secondaryText iconDim cardBot sheen").split())
        + "}\n",
    "GlyphIcon.qml": "import QtQuick\nItem { property string name; property color color; property real stroke }\n",
    "Tooltip.qml": "import QtQuick\nItem { property real s; property string placement; property string title; property bool show }\n",
    "tst_tray.qml": """import QtQuick
import QtTest
import Quickshell.Services.SystemTray

TestCase {
    name: "TrayTeardown"
    when: windowShown
    width: 400; height: 400

    Component {
        id: entryType
        QtObject {
            property bool isSeparator: false
            property string icon: ""
            property string text: "Entry"
            property bool enabled: true
            property bool hasChildren: false
            property int buttonType: 0
            property int checkState: 0
            property var entries: []
            signal triggered()
        }
    }
    Component {
        id: trayType
        Item {
            property alias tray: t
            width: 400; height: 400
            Item { id: body; width: 400; height: 40 }
            Item { id: layer; anchors.fill: parent }
            Tray { id: t; pillBody: body; popupLayer: layer
                onRequestMenu: menuOpen = true
                onDismissMenu: menuOpen = false }
        }
    }

    function makeMenu() {
        const leaf = entryType.createObject(null);
        const parent = entryType.createObject(null, { hasChildren: true, entries: [leaf] });
        const plain = entryType.createObject(null);
        return { leaf: leaf, parent: parent, plain: plain,
                 root: entryType.createObject(null, { entries: [parent, plain] }) };
    }
    function open() {
        const menu = makeMenu();
        SystemTray.items.values = [{ icon: "", tooltipTitle: "", title: "App", id: "app",
                                     hasMenu: true, menu: menu.root }];
        const host = trayType.createObject(this);
        wait(20);
        const slot = findChild(host.tray, "trayIcon:app");
        verify(slot);
        host.tray.showMenu(SystemTray.items.values[0], slot.parent);
        const card = findChild(host, "trayMenuCard");
        card.expandedIdx = 0;
        wait(20);
        return { host: host, menu: menu };
    }

    function test_entry_destroyed_while_open() {
        const s = open();
        s.menu.leaf.destroy(); wait(20);
        s.menu.parent.destroy(); wait(20);
        s.menu.plain.destroy(); wait(20);
        s.host.destroy(); wait(20);
    }
    function test_menu_destroyed_while_open() {
        const s = open();
        s.menu.root.destroy(); wait(20);
        s.host.destroy(); wait(20);
    }
    function test_model_cleared_while_open() {
        const s = open();
        SystemTray.items.values = []; wait(20);
        compare(s.host.tray.menuOpen, false);
        s.host.destroy(); wait(20);
    }
    function test_tray_destroyed_while_open() {
        const s = open();
        s.host.destroy(); wait(20);
    }
}
""",
}


def main() -> int:
    source = Path(sys.argv[1]) if len(sys.argv) > 1 else REPO / "quickshell/sparrow/Tray.qml"
    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp)
        for name, text in FILES.items():
            (root / name).parent.mkdir(parents=True, exist_ok=True)
            (root / name).write_text(text)
        qml = source.read_text()
        # A plain array stands in for the native ObjectModel.
        qml = qml.replace("model: SystemTray.items\n", "model: SystemTray.items.values\n")
        (root / "Tray.qml").write_text(qml)
        runner = shutil.which("qmltestrunner", path="/usr/lib/qt6/bin") or "qmltestrunner"
        env = dict(os.environ, QT_QPA_PLATFORM="offscreen", HOME=tmp, XDG_CACHE_HOME=tmp,
                   QML_DISABLE_DISK_CACHE="1", QT_FORCE_STDERR_LOGGING="1")
        run = subprocess.run([runner, "-import", tmp, "-input", str(root / "tst_tray.qml")],
                             env=env, capture_output=True, text=True, timeout=60)
    output = run.stdout + run.stderr
    print(output)
    errors = [line for line in output.splitlines() if "TypeError" in line or "ReferenceError" in line]
    print(f"{len(errors)} QML type/reference errors")
    return 1 if run.returncode or errors else 0


if __name__ == "__main__":
    raise SystemExit(main())
