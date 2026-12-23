"""Theme contracts and isolated QML integration; never deploy or contact the desktop."""
from __future__ import annotations

import copy
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest
from unittest import mock

REPO = Path(__file__).resolve().parents[2]
RUNTIME = REPO / "quickshell/sparrow"
sys.path.insert(0, str(RUNTIME / "scripts"))
import theme_model as model
import wallcolors


class ThemeContracts(unittest.TestCase):
    def test_default_bundle_matches_independent_recovery_copy(self):
        self.assertEqual(model.validate(model.read_json(model.BUNDLED / "sparrow-default.json")), model.DEFAULT_THEME)
        self.assertTrue(set(wallcolors.SEMANTIC_ROLES).issubset(model.ROLE_NAMES))

    def test_validation_rejects_unsafe_or_incomplete_definitions(self):
        changes = [
            ("schemaVersion", 2), ("themeApi", True), ("revision", 0),
            ("id", "../escape"), ("name", "\n"), ("script", "run"),
            ("wallpaper", "file:///private"),
        ]
        for key, value in changes:
            with self.subTest(key=key):
                theme = copy.deepcopy(model.DEFAULT_THEME)
                theme[key] = value
                with self.assertRaises(ValueError): model.validate(theme)
        for group, key, value in [
            ("geometry", "radiusSmall", float("nan")),
            ("geometry", "settingsHeaderHeight", -1),
            ("motion", "morph", 90000), ("spacing", "settingsIconGap", True),
        ]:
            theme = copy.deepcopy(model.DEFAULT_THEME)
            theme["tokens"][group][key] = value
            with self.assertRaises(ValueError): model.validate(theme)
        theme = copy.deepcopy(model.DEFAULT_THEME)
        theme["palette"]["roles"].pop("on_primary")
        with self.assertRaises(ValueError): model.validate(theme)
        theme = copy.deepcopy(model.DEFAULT_THEME)
        theme["variants"]["pill"] = "file:///evil.qml"
        with self.assertRaises(ValueError): model.validate(theme)
        theme = copy.deepcopy(model.DEFAULT_THEME)
        theme["palette"]["roles"]["on_surface"] = theme["palette"]["roles"]["surface"]
        with self.assertRaisesRegex(ValueError, "contrast"): model.validate(theme)

    def test_missing_invalid_and_symlinked_catalog_fall_back(self):
        with tempfile.TemporaryDirectory() as name:
            directory = Path(name)
            self.assertEqual(model.catalog(directory / "missing")["themes"], [model.DEFAULT_THEME])
            (directory / "broken.json").write_text("{")
            (directory / "link.json").symlink_to(model.BUNDLED / "sparrow-default.json")
            (directory / "large.json").write_text(" " * (model.MAX_BYTES + 1))
            result = model.catalog(directory)
            self.assertEqual(result["themes"], [model.DEFAULT_THEME])
            self.assertEqual(len(result["errors"]), 4)

    def test_user_owned_preference_symlink_is_readable_without_mutation(self):
        with tempfile.TemporaryDirectory() as name:
            directory = Path(name)
            data = {"paletteMode": "static", "paletteVariant": "tonal", "useThemeColors": False}
            original = directory / "preferences.json"
            original.write_text(json.dumps(data))
            link = directory / "flags.json"
            link.symlink_to(original)
            self.assertEqual(model.read_json(link, allow_symlink=True), data)
            with self.assertRaises(ValueError): model.read_json(link)
            self.assertEqual(json.loads(original.read_text()), data)

    def test_discovery_resolution_and_palette_preferences_are_independent(self):
        # A test-only visual identity; no unfinished theme ships in production.
        fixture = copy.deepcopy(model.DEFAULT_THEME)
        fixture.update(id="fixture", name="Fixture")
        fixture["tokens"]["geometry"]["radiusSmall"] = 0
        available = {"themes": [model.DEFAULT_THEME, model.validate(fixture)], "errors": []}
        original = {"paletteMode": "dynamic", "paletteVariant": "content", "appearanceMode": "light", "dnd": True}
        preferences = copy.deepcopy(original)
        for use in (False, True, False, True, False):
            preferences["useThemeColors"] = use
            for identity in ("fixture", "sparrow-default", "fixture"):
                preferences = model.select(preferences, identity, available)
                result = model.resolve(preferences, available)
                self.assertEqual(result["theme"]["id"], identity)
                self.assertEqual(result["colorSource"], "theme" if use else "dynamic")
                for key, value in original.items(): self.assertEqual(preferences[key], value)
        self.assertEqual(model.resolve(original)["useThemeColors"], False)
        self.assertEqual(model.resolve({"visualThemeId": "missing"})["theme"]["id"], "sparrow-default")
        self.assertTrue(model.resolve({"visualThemeId": "missing"})["fallback"])
        with self.assertRaises(ValueError): model.select(original, "missing", available)
        self.assertNotIn("visualThemeId", original)

    def test_catalog_does_not_execute_or_write(self):
        result = subprocess.run([sys.executable, str(RUNTIME / "scripts/theme_model.py"), "catalog"],
                                capture_output=True, text=True, check=True,
                                env={**os.environ, "PYTHONDONTWRITEBYTECODE": "1"})
        self.assertEqual([item["id"] for item in json.loads(result.stdout)["themes"]], ["sparrow-default"])

    def test_schema_and_validator_agree_on_bundle(self):
        # jsonschema is a developer-only optional check, not a runtime dependency.
        try: import jsonschema
        except ImportError: self.skipTest("optional jsonschema not installed")
        schema = json.loads((REPO / "docs/theme-v1.schema.json").read_text())
        jsonschema.Draft202012Validator.check_schema(schema)
        jsonschema.validate(model.DEFAULT_THEME, schema)


class PaletteIntegration(unittest.TestCase):
    def test_theme_palette_uses_existing_fanout_and_toggle_off_restores_dynamic(self):
        from PIL import Image
        with tempfile.TemporaryDirectory() as name:
            root = Path(name)
            flags = root / "flags.json"
            picture = root / "blue.png"
            Image.new("RGB", (20, 20), "#185ee0").save(picture)
            dynamic = copy.deepcopy(model.DEFAULT_THEME["palette"]["roles"])
            dynamic["primary"] = "#185ee0"
            writes, requests = {}, []
            def record_write(path, text):
                writes[str(path)] = text
                return False
            def guard_run(command, *args, **kwargs):
                self.assertEqual(Path(command[1]).name, "niri-config-transaction.py")
                requests.append(json.loads(kwargs["input"]))
                return subprocess.CompletedProcess(command, 0, '{"status":"success"}', '')
            saved = {"visualThemeId": "sparrow-default", "paletteMode": "dynamic", "paletteVariant": "content", "appearanceMode": "light"}
            with mock.patch.object(wallcolors, "run_matugen", return_value=(dynamic, "light", "content", "light", "dynamic")) as matugen, \
                 mock.patch.object(wallcolors, "find_adw_gtk3_stylesheet", return_value=Path("unused")), \
                 mock.patch.object(wallcolors, "find_adw_gtk4_theme", return_value=Path("unused")), \
                 mock.patch.object(wallcolors, "render_sparrow_gtk", return_value="gtk"), \
                 mock.patch.object(wallcolors, "render_sparrow_gtk4", return_value="gtk4"), \
                 mock.patch.object(wallcolors, "render_sparrow_gtk4_tweaks", return_value="tweaks"), \
                 mock.patch.object(wallcolors, "write_sparrow_gtk3_theme"), \
                 mock.patch.object(wallcolors, "write_sparrow_gtk4_theme"), \
                 mock.patch.object(wallcolors, "atomic_write", side_effect=record_write), \
                 mock.patch.object(wallcolors.subprocess, "run", side_effect=guard_run), \
                 mock.patch.object(wallcolors, "CACHE", root / "cache"), \
                 mock.patch.dict(os.environ, {"XDG_CONFIG_HOME": str(root / "config"), "XDG_DATA_HOME": str(root / "data")}), \
                 mock.patch.object(sys, "argv", ["wallcolors.py", str(picture), "--source-mode", "dynamic", "--style", "content", "--mode", "light", "--theme-preferences", str(flags)]):
                for use in (True, False, True, False):
                    flags.write_text(json.dumps({**saved, "useThemeColors": use}))
                    wallcolors.main()
                    palette = json.loads(writes[str(root / "cache/palette.json")])
                    self.assertEqual(palette["theme_source"], "theme" if use else "dynamic")
                    self.assertEqual(palette["primary"], model.DEFAULT_THEME["palette"]["roles"]["primary"] if use else "#185ee0")
                    self.assertIn(palette["primary"], requests[-1]["content"])
                    self.assertEqual(json.loads(flags.read_text()), {**saved, "useThemeColors": use})
                self.assertEqual(matugen.call_count, 2)
                matugen.assert_called_with(picture, "dynamic", "content", "light")


class Gtk3ThemeAssetsTests(unittest.TestCase):
    def test_find_adw_gtk3_stylesheet_requires_assets_and_preserves_fallback(self):
        with tempfile.TemporaryDirectory() as name:
            root = Path(name)
            system_root = root / "usr/share/themes/adw-gtk3"
            data_home = root / "data"
            # Missing both system and user themes fails honestly.
            with self.assertRaises(FileNotFoundError):
                wallcolors.find_adw_gtk3_stylesheet("dark", data_home, system_root)

            # System stylesheet without assets/ falls back to user data_home copy.
            (system_root / "gtk-3.0").mkdir(parents=True)
            (system_root / "gtk-3.0/gtk-dark.css").write_text("/* system */\n")
            user_gtk3 = data_home / "themes/adw-gtk3/gtk-3.0"
            (user_gtk3 / "assets").mkdir(parents=True)
            (user_gtk3 / "gtk-dark.css").write_text("/* user */\n")
            self.assertEqual(
                wallcolors.find_adw_gtk3_stylesheet("dark", data_home, system_root),
                user_gtk3 / "gtk-dark.css",
            )

            # When system has both stylesheet and assets/, system wins.
            (system_root / "gtk-3.0/assets").mkdir()
            self.assertEqual(
                wallcolors.find_adw_gtk3_stylesheet("dark", data_home, system_root),
                system_root / "gtk-3.0/gtk-dark.css",
            )

    def test_write_sparrow_gtk3_theme_copies_assets_for_both_variants_idempotently(self):
        with tempfile.TemporaryDirectory() as name:
            root = Path(name)
            system_root = root / "usr/share/themes/adw-gtk3"
            data_home = root / "data"
            src_gtk3 = system_root / "gtk-3.0"
            src_assets = src_gtk3 / "assets"
            src_assets.mkdir(parents=True)
            (src_gtk3 / "gtk-dark.css").write_text("/* dark */\n")
            fixture_assets = (
                "check-symbolic.svg",
                "bullet-symbolic.svg",
                "dash-symbolic.svg",
                "check-symbolic.symbolic.png",
            )
            for asset in fixture_assets:
                (src_assets / asset).write_text(f"fixture:{asset}\n")

            gtk_source = wallcolors.find_adw_gtk3_stylesheet("dark", data_home, system_root)
            rendered = "checkbox:checked { -gtk-icon-source: url(\"assets/check-symbolic.svg\"); }\n"
            wallcolors.write_sparrow_gtk3_theme(rendered, gtk_source, data_home)
            # Re-running is idempotent.
            wallcolors.write_sparrow_gtk3_theme(rendered, gtk_source, data_home)

            dest_gtk3 = data_home / "themes/Sparrow/gtk-3.0"
            for variant in ("gtk.css", "gtk-dark.css"):
                self.assertEqual((dest_gtk3 / variant).read_text(), rendered)
            for asset in fixture_assets:
                self.assertEqual((dest_gtk3 / "assets" / asset).read_text(), f"fixture:{asset}\n")


@unittest.skipUnless(shutil.which("qs"), "Quickshell is required")
class QmlIntegration(unittest.TestCase):
    def test_real_qml_selection_aliases_persistence_and_restart(self):
        with tempfile.TemporaryDirectory(prefix="sparrow-theme-qml-") as name:
            root = Path(name)
            shell = root / "shell"
            shell.mkdir()
            # Test harness only: no clone, no installed files, no live desktop services.
            (shell / "Singletons").mkdir()
            names = ("Theme", "ThemeManager", "Motion", "Flags", "Dyn")
            for component in names:
                shutil.copy(RUNTIME / "Singletons" / (component + ".qml"), shell / "Singletons" / (component + ".qml"))
            (shell / "Singletons/qmldir").write_text("".join("singleton " + item + " " + item + ".qml\n" for item in names))
            (shell / "lib").mkdir()
            shutil.copy(RUNTIME / "lib/contrast.js", shell / "lib/contrast.js")
            shutil.copytree(RUNTIME / "themes", shell / "themes")
            fixture = copy.deepcopy(model.DEFAULT_THEME)
            fixture.update(id="contract-fixture", name="Contract fixture")
            fixture["tokens"]["geometry"]["settingsRowRadius"] = 2
            fixture["tokens"]["motion"]["fast"] = 170
            (shell / "themes/contract-fixture.json").write_text(json.dumps(fixture))
            (shell / "scripts").mkdir()
            shutil.copy(RUNTIME / "scripts/theme_model.py", shell / "scripts/theme_model.py")
            (shell / "scripts/wallpaper.sh").write_text('printf "recolor\\n" >> "$XDG_STATE_HOME/recolor-calls"\nsleep 0.4\n')
            shutil.copy(Path(__file__).with_name("smoke.qml"), shell / "shell.qml")
            state = root / "state"
            (state / "sparrow-shell").mkdir(parents=True)
            flags = state / "sparrow-shell/flags.json"
            original = {"paletteMode":"dynamic", "paletteVariant":"content", "appearanceMode":"light", "dnd":True}
            flags.write_text(json.dumps(original))
            env = {"PATH": os.environ["PATH"], "GSETTINGS_BACKEND": "memory",
                   "DBUS_SYSTEM_BUS_ADDRESS": f"unix:path={root / 'no-system-bus'}"}
            env.update(HOME=str(root), XDG_CONFIG_HOME=str(root / "config"), XDG_STATE_HOME=str(state), XDG_CACHE_HOME=str(root / "cache"), XDG_DATA_HOME=str(root / "data"), XDG_RUNTIME_DIR=str(root / "run"), QT_QPA_PLATFORM="offscreen", QSG_RHI_BACKEND="software", PYTHONDONTWRITEBYTECODE="1")
            (root / "run").mkdir(mode=0o700)
            command = ["dbus-run-session", "--", "qs", "--no-color", "--path", str(shell)]
            result = subprocess.run(command, env=env, text=True, capture_output=True, timeout=15)
            log = result.stdout + result.stderr
            self.assertEqual(result.returncode, 0, log)
            self.assertIn("THEME_SMOKE_PASS", log)
            self.assertNotIn("THEME_SMOKE_FAIL", log)
            saved = json.loads(flags.read_text())
            self.assertFalse(saved["useThemeColors"])
            self.assertEqual(saved["visualThemeId"], "sparrow-default")
            for key, value in original.items(): self.assertEqual(saved[key], value)
            self.assertEqual((state / "recolor-calls").read_text().splitlines(), ["recolor", "recolor"])
            # New process reads persisted selection; no setters or color application.
            (shell / "shell.qml").write_text('import QtQuick\nimport Quickshell\nimport "Singletons"\nShellRoot { Timer { interval: 100; running: true; repeat: true; onTriggered: { if (ThemeManager.ready && Flags.flagsStateReady) { console.log(!Flags.useThemeColors && ThemeManager.activeId === "sparrow-default" ? "RELOAD_PASS" : "RELOAD_FAIL"); Qt.quit(); } } } }\n')
            result = subprocess.run(command, env=env, text=True, capture_output=True, timeout=15)
            self.assertIn("RELOAD_PASS", result.stdout + result.stderr)
            self.assertEqual((state / "recolor-calls").read_text().splitlines(), ["recolor", "recolor"])


if __name__ == "__main__": unittest.main()
