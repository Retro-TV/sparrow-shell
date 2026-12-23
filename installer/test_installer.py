from __future__ import annotations

import json
import hashlib
import os
from pathlib import Path
import re
import shutil
import subprocess
import tempfile
import unittest
from unittest import mock

from sparrow_installer import (
    APPROVED_USER_APPEARANCE_DEFAULT,
    LEGACY_USER_APPEARANCE_DEFAULTS,
    SparrowInstaller,
    XdgPaths,
)
from sparrow_installer import tree_digest


REPO = Path(__file__).resolve().parents[1]


def effective_niri_spacing(config_home: Path) -> dict[str, float]:
    """Read the spacing keys in include order: portable fragment, then user override."""
    values: dict[str, float] = {}
    fragments = (
        config_home / "niri/sparrow/appearance.kdl",
        config_home / "niri/sparrow/user-appearance.kdl",
    )
    for fragment in fragments:
        if not fragment.is_file():
            continue
        text = fragment.read_text()
        gap = re.search(r"(?m)^\s*gaps (-?[0-9]+(?:\.[0-9]+)?)$", text)
        if gap:
            values["gaps"] = float(gap.group(1))
        struts = re.search(r"(?ms)^\s*struts\s*\{(.*?)^\s*\}", text)
        if struts:
            for name, value in re.findall(r"(?m)^\s*(left|right|top|bottom) (-?[0-9]+(?:\.[0-9]+)?)$", struts.group(1)):
                values[name] = float(value)
    return values


class InstallerTests(unittest.TestCase):
    def setUp(self) -> None:
        # A stubbed command runner does not intercept Gio calls.
        for name in ("_gsettings_user_value", "_set_gsettings_user_value"):
            original = getattr(SparrowInstaller, name)

            def simulated_only(installer, *args, original=original, **kwargs):
                if not installer.testing:
                    self.fail("Production-path installer test must stub GSettings")
                return original(installer, *args, **kwargs)

            self.enterContext(mock.patch.object(SparrowInstaller, name, autospec=True,
                                                side_effect=simulated_only))
        self.temp = tempfile.TemporaryDirectory(prefix="sparrow-installer-test-")
        self.root = Path(self.temp.name)
        self.paths = XdgPaths(
            self.root,
            self.root / ".config",
            self.root / ".local/share",
            self.root / ".local/state",
            self.root / ".cache",
        )
        self.messages: list[str] = []
        self.machine = {
            "os": "id=cachyos",
            "packages": set(),
            "repo_packages": {"mpvpaper"},
            "commands": {"sudo", "pacman", "bash", "systemd-analyze", "systemctl", "env", "gio", "udevadm", "ps", "xdg-user-dir"},
            "modules": set(),
            "missing_after_install": set(),
            "existing_polkit_agent": False,
            "pacman_failure": False,
            "pacman_failure_exit_code": 1,
            "pacman_query_failure": False,
            "pacman_transaction_count": 0,
            "interrupt_at_transaction": None,
            "interrupt_at_prompt": False,
            "invocations": [],
            "events": [],
            "gsettings": {},
            "pictures_dir": str(self.root / "Pictures"),
            "fontconfig": {
                "Inter Black": "Inter Black",
                "JetBrains Mono Nerd Font": "JetBrains Mono Nerd Font",
                "Adwaita Sans": "Adwaita Sans",
                # A family+size GTK description is not a family; this host
                # would silently fall back if the installer queried it.
                "Adwaita Sans 11": "Noto Sans",
            },
        }

    def tearDown(self) -> None:
        self.temp.cleanup()

    def installer(self, *, confirm=None) -> SparrowInstaller:
        return SparrowInstaller(
            self.paths,
            REPO,
            testing=True,
            confirm=confirm or self.confirm_full_profile,
            test_machine=self.machine,
            output=self.messages.append,
        )

    def test_runtime_rerun_ignores_python_bytecode(self) -> None:
        source = self.root / "source"
        source.mkdir()
        (source / "source.py").write_text("value = 1\n")
        (source / "__pycache__").mkdir()
        (source / "__pycache__/source.pyc").write_bytes(b"generated")
        (source / "stray.pyc").write_bytes(b"generated")
        runtime = self.paths.config / "quickshell/sparrow"
        installer = self.installer()
        self.assertTrue(installer.write_tree(runtime, source, role="runtime"))
        self.assertEqual(list(runtime.iterdir()), [runtime / "source.py"])
        (runtime / "__pycache__").mkdir()
        (runtime / "__pycache__/source.pyc").write_bytes(b"regenerated")
        (runtime / "stray.pyc").write_bytes(b"regenerated")
        self.assertEqual(tree_digest(runtime), tree_digest(source))
        installer._save_manifest()
        rerun = self.installer(confirm=lambda *args: self.fail(f"unexpected prompt: {args}"))
        self.assertTrue(rerun.write_tree(runtime, source, role="runtime"))
        self.assertNotIn(str(runtime), rerun.changed)
        (source / "source.py").write_text("value = 2\n")
        self.assertTrue(rerun.write_tree(runtime, source, role="runtime"))
        self.assertEqual((runtime / "source.py").read_text(), "value = 2\n")
        self.assertEqual(list(runtime.iterdir()), [runtime / "source.py"])

    @unittest.skipUnless(shutil.which("niri"), "Niri is required")
    def test_optional_local_niri_include(self) -> None:
        fixture = self.root / "niri-fixture"
        shutil.copytree(REPO / "niri", fixture)
        root = fixture / "config.kdl"
        self.assertTrue(root.read_text().rstrip().endswith('include optional=true "local.kdl"'))
        for with_local in (False, True):
            with self.subTest(with_local=with_local):
                if with_local:
                    (fixture / "local.kdl").write_text('include "local-extra.kdl"\n')
                    (fixture / "local-extra.kdl").write_text(
                        'binds {\n    Super+Shift+Escape { spawn "true"; }\n}\n'
                    )
                result = subprocess.run(["niri", "validate", "-c", str(root)],
                                        capture_output=True, text=True, timeout=10)
                self.assertEqual(result.returncode, 0, result.stderr)

    def test_role_launcher_is_manifest_deployed_to_user_path_executable(self) -> None:
        installer = self.installer()
        matching = [(entry, source, destination) for entry, source, destination in installer._source_entries()
                    if entry["source"] == "bin/sparrow-launch-app"]
        self.assertEqual(len(matching), 1)
        entry, source, destination = matching[0]
        self.assertEqual(entry["destination"], "$HOME/.local/bin/sparrow-launch-app")
        self.assertEqual(destination, self.paths.home / ".local/bin/sparrow-launch-app")
        self.assertTrue(source.stat().st_mode & 0o111)
        self.assertIn('role)\n', source.read_text())
        self.assertIn('exec gtk-launch "$desktop_id"', source.read_text())

    def test_qml_validation_uses_qt6_when_path_qmllint_is_qt5(self) -> None:
        qt5_path = "/simulated/bin/qmllint"
        qt6_path = "/usr/lib/qt6/bin/qmllint"
        self.machine["commands"].add("qmllint")
        self.machine["qt6_qmllint"] = qt6_path
        self.machine["qmllint_versions"] = {
            qt5_path: "qmllint 1.0",
            qt6_path: "qmllint 6.11.2",
        }

        installer = self.installer()
        installer._validate_sources()

        qmls = tuple(str(path) for path in (REPO / "quickshell/sparrow").rglob("*.qml"))
        calls = [args for args, _kwargs in self.machine["invocations"]]
        self.assertEqual(installer._which("qmllint"), qt5_path)
        self.assertIn((qt6_path, "--version"), calls)
        self.assertIn((qt6_path, *qmls), calls)
        self.assertNotIn((qt5_path, *qmls), calls)
        self.assertEqual(self.machine["qml_lint_path"], qt6_path)
        self.assertIn("qt6-declarative", installer.package_sets()["required"])

    def test_pacman_provided_matugen_satisfies_requirement_without_conflict_install(self) -> None:
        self.machine["packages"].add("matugen-bin")
        self.machine["package_providers"] = {"matugen": ["matugen-bin"]}
        self.machine["commands"].add("matugen")
        installer = self.installer()

        self.assertEqual(installer.missing_package_requirements(["matugen"]), [])
        self.assertTrue(installer._install_package_list(["matugen"], label="Matugen", required=True))
        self.assertEqual(self.machine["pacman_transaction_count"], 0)
        self.assertFalse(any(event[:3] == ("sudo", "pacman", "-S") for event in self.machine["events"]))

    def test_pacman_provider_satisfaction_is_general_for_package_lists(self) -> None:
        self.machine["packages"].add("alternate-provider")
        self.machine["package_providers"] = {"virtual-desktop-service": ["alternate-provider"]}
        installer = self.installer()
        self.assertEqual(installer.missing_package_requirements(["virtual-desktop-service"]), [])

    def test_installer_rerun_preserves_managed_user_keybind_choices(self) -> None:
        target = self.paths.config / "niri/sparrow/user-binds.kdl"
        target.parent.mkdir(parents=True)
        original = (
            "// Generated by Sparrow Keybinds; do not edit.\n"
            "// app: browser = librewolf\n"
            '// custom: {"id":"custom-blender","chord":"Super+Shift+B","kind":"application","label":"Blender","desktopId":"blender"}\n'
            "binds {\n    Super+Shift+B { spawn \"sparrow-launch-app\" \"desktop\" \"blender\"; }\n}\n"
        )
        target.write_text(original)
        installer = self.installer()
        self.assertEqual(installer.install(), 0)
        self.assertEqual(target.read_text(), original)
        deployed_launcher = self.paths.home / ".local/bin/sparrow-launch-app"
        self.assertEqual(deployed_launcher.read_bytes(), (REPO / "bin/sparrow-launch-app").read_bytes())
        self.assertTrue(deployed_launcher.stat().st_mode & 0o111)

    @staticmethod
    def confirm_full_profile(prompt: str, _default: bool) -> bool:
        lowered = prompt.lower()
        return (
            "optional feature" not in lowered
            and "include optional group" not in lowered
            and "use sparrow's tested greetd/tuigreet" not in lowered
        )

    def test_clean_cachyos_installs_packages_before_niri_and_systemd_validation(self) -> None:
        # The five missing binaries from the bare-metal report start absent.
        for executable in ("niri", "qs", "awww", "awww-daemon", "matugen", "lxqt-policykit-agent"):
            self.assertNotIn(executable, self.machine["commands"])
        installer = self.installer()
        self.assertEqual(installer.install(), 0)
        events = self.machine["events"]
        package_event = next(i for i, event in enumerate(events) if event[:3] == ("sudo", "pacman", "-S"))
        niri_validate = next(i for i, event in enumerate(events) if event[:2] == ("niri", "validate"))
        units_validate = next(i for i, event in enumerate(events) if event[:3] == ("systemd-analyze", "--user", "verify"))
        self.assertLess(package_event, niri_validate)
        self.assertLess(package_event, units_validate)
        self.assertTrue({"qs", "awww", "awww-daemon", "matugen", "lxqt-policykit-agent"}.issubset(self.machine["commands"]))
        self.assertIn("mpvpaper", self.machine["packages"])
        self.assertIn("mpvpaper", self.machine["commands"])
        self.assertTrue((self.paths.config / "systemd/user/sparrow-polkit-agent.service").is_file())

    def test_fresh_defaults_copy_live_niri_appearance_and_gtk_icons(self) -> None:
        installer = self.installer()
        self.assertEqual(installer.install(), 0)
        appearance = (self.paths.config / "niri/sparrow/appearance.kdl").read_text()
        root_config = (self.paths.config / "niri/config.kdl").read_text()
        self.assertIn('include "sparrow/appearance.kdl"', root_config)
        self.assertIn('include optional=true "user-appearance.kdl"', appearance)
        self.assertEqual(effective_niri_spacing(self.paths.config), {
            "gaps": 8, "left": 0, "right": 0, "top": 0, "bottom": 0,
        })
        self.assertRegex(appearance, r"(?m)^\s*gaps 8$")
        self.assertIn("geometry-corner-radius 12", appearance)
        self.assertIn("clip-to-geometry true", appearance)
        self.assertIn("slowdown 1.5", appearance)
        self.assertFalse((self.paths.config / "niri/sparrow/user-appearance.kdl").exists())
        polkit_rules = (self.paths.config / "niri/sparrow/window-rules.kdl").read_text()
        self.assertIn('match app-id=r#"^lxqt-policykit-agent$"#', polkit_rules)
        self.assertIn("open-floating true", polkit_rules)
        flags_source = (REPO / "quickshell/sparrow/Singletons/Flags.qml").read_text()
        self.assertRegex(flags_source, r"(?m)^\s*property real topGap: 1\.1$")
        theme = (REPO / "quickshell/sparrow/Singletons/Theme.qml").read_text()
        self.assertIn(': "Inter Black"', theme)
        self.assertEqual(self.machine["gsettings"].get("icon-theme"), "Sparrow")
        self.assertEqual(self.machine["gsettings"].get("color-scheme"), "prefer-dark")
        self.assertEqual(self.machine["gsettings"].get("font-name"), "Adwaita Sans 11")
        self.assertTrue((self.paths.config / "gtk-3.0/settings.ini").is_file())
        gtk_settings = (self.paths.config / "gtk-3.0/settings.ini").read_text()
        self.assertIn("gtk-theme-name=Sparrow", gtk_settings)
        self.assertIn("gtk-application-prefer-dark-theme=true", gtk_settings)
        self.assertEqual((self.paths.config / "environment.d/90-qt-portal-theme.conf").read_text(),
                         "# Native Qt 6 apps follow the desktop's standard XDG color-scheme preference.\n"
                         "QT_QPA_PLATFORMTHEME=xdgdesktopportal\n")

    def test_explicit_light_preference_is_preserved(self) -> None:
        self.machine["gsettings"]["color-scheme"] = "prefer-light"
        installer = self.installer()
        self.assertEqual(installer.install(), 0)
        self.assertEqual(self.machine["gsettings"]["color-scheme"], "prefer-light")
        self.assertNotIn("org.gnome.desktop.interface/color-scheme", installer.managed_settings)

    def test_uninstall_restores_only_sparrow_owned_dark_preference(self) -> None:
        installer = self.installer()
        self.assertEqual(installer.install(), 0)
        self.assertEqual(self.machine["gsettings"]["color-scheme"], "prefer-dark")
        # Uninstall is a distinct invocation and reloads the ownership manifest.
        self.assertEqual(self.installer().uninstall(), 0)
        self.assertNotIn("color-scheme", self.machine["gsettings"])

    def test_update_migrates_exact_legacy_appearance_and_pill_defaults_idempotently(self) -> None:
        niri_dir = self.paths.config / "niri/sparrow"
        niri_dir.mkdir(parents=True)
        old_user_appearance = niri_dir / "user-appearance.kdl"
        old_user_appearance.write_bytes(LEGACY_USER_APPEARANCE_DEFAULTS[0])
        flags_path = self.paths.state / "sparrow-shell/flags.json"
        flags_path.parent.mkdir(parents=True)
        flags_path.write_text(json.dumps({
            "topGap": 1.0,
            "appGap": 1.0,
            "paletteMode": "dynamic",
            "wallpaperDir": "/user/wallpapers",
        }))

        installer = self.installer()
        self.assertEqual(installer.install(), 0)
        self.assertEqual(old_user_appearance.read_bytes(), APPROVED_USER_APPEARANCE_DEFAULT)
        self.assertEqual(effective_niri_spacing(self.paths.config), {
            "gaps": 8, "left": 0, "right": 0, "top": 0, "bottom": 0,
        })
        migrated_flags = json.loads(flags_path.read_text())
        self.assertEqual(migrated_flags["topGap"], 1.1)
        self.assertEqual(migrated_flags["appGap"], 1.0)
        self.assertEqual(migrated_flags["paletteMode"], "dynamic")
        self.assertEqual(migrated_flags["wallpaperDir"], "/user/wallpapers")

        first_appearance = old_user_appearance.read_bytes()
        first_flags = flags_path.read_bytes()
        self.assertEqual(self.installer().install(), 0)
        self.assertEqual(old_user_appearance.read_bytes(), first_appearance)
        self.assertEqual(flags_path.read_bytes(), first_flags)

        niri = shutil.which("niri")
        if niri:
            result = subprocess.run(
                [niri, "validate", "-c", str(self.paths.config / "niri/config.kdl")],
                text=True, capture_output=True, timeout=30,
            )
            self.assertEqual(result.returncode, 0, result.stderr or result.stdout)

        self.assertEqual(self.installer().uninstall(), 0)
        self.assertEqual(old_user_appearance.read_bytes(), LEGACY_USER_APPEARANCE_DEFAULTS[0])
        restored_flags = json.loads(flags_path.read_text())
        self.assertEqual(restored_flags["topGap"], 1.0)
        self.assertEqual(restored_flags["wallpaperDir"], "/user/wallpapers")

    def test_update_migrates_other_known_untouched_appearance_default(self) -> None:
        niri_dir = self.paths.config / "niri/sparrow"
        niri_dir.mkdir(parents=True)
        target = niri_dir / "user-appearance.kdl"
        target.write_bytes(LEGACY_USER_APPEARANCE_DEFAULTS[1])
        self.assertEqual(self.installer().install(), 0)
        self.assertEqual(target.read_bytes(), APPROVED_USER_APPEARANCE_DEFAULT)
        self.assertEqual(effective_niri_spacing(self.paths.config), {
            "gaps": 8, "left": 0, "right": 0, "top": 0, "bottom": 0,
        })

    def test_customized_appearance_and_pill_gap_are_preserved(self) -> None:
        niri_dir = self.paths.config / "niri/sparrow"
        niri_dir.mkdir(parents=True)
        customized = LEGACY_USER_APPEARANCE_DEFAULTS[0].replace(b"gaps 6", b"gaps 9")
        target = niri_dir / "user-appearance.kdl"
        target.write_bytes(customized)
        flags_path = self.paths.state / "sparrow-shell/flags.json"
        flags_path.parent.mkdir(parents=True)
        flags_path.write_text('{"topGap":1.25,"wallpaperDir":"/keep/me"}\n')

        self.assertEqual(self.installer().install(), 0)
        self.assertEqual(target.read_bytes(), customized)
        self.assertEqual(effective_niri_spacing(self.paths.config)["gaps"], 9)
        preserved_flags = json.loads(flags_path.read_text())
        self.assertEqual(preserved_flags["topGap"], 1.25)
        self.assertEqual(preserved_flags["wallpaperDir"], "/keep/me")

    def test_look_generated_custom_appearance_migrates_only_the_old_pill_top_strut(self) -> None:
        niri_dir = self.paths.config / "niri/sparrow"
        niri_dir.mkdir(parents=True)
        custom = (APPROVED_USER_APPEARANCE_DEFAULT.decode()
                  .replace("gaps 8", "gaps 11")
                  .replace("top 0", "top -11")
                  .replace("width 2", "width 4")
                  .replace("geometry-corner-radius 12", "geometry-corner-radius 18"))
        target = niri_dir / "user-appearance.kdl"
        target.write_text(custom)

        self.assertEqual(self.installer().install(), 0)
        migrated = target.read_text()
        self.assertIn("gaps 11", migrated)
        self.assertIn("top 0", migrated)
        self.assertIn("width 4", migrated)
        self.assertIn("geometry-corner-radius 18", migrated)

    def test_cachyos_hello_autostart_is_hidden_reversibly_and_only_for_that_app(self) -> None:
        autostart = self.paths.config / "autostart"
        autostart.mkdir(parents=True)
        hello = autostart / "cachyos-hello.desktop"
        original = (
            "[Desktop Entry]\nType=Application\nName=CachyOS Hello\n"
            "Exec=/usr/bin/cachyos-hello\nIcon=org.cachyos.hello\n"
        )
        hello.write_text(original)
        unrelated = autostart / "other-app.desktop"
        unrelated.write_text("[Desktop Entry]\nName=Other App\nExec=other-app\n")

        self.assertEqual(self.installer().install(), 0)
        installed = hello.read_text()
        self.assertIn("Hidden=true", installed)
        self.assertIn("Exec=/usr/bin/cachyos-hello", installed)
        self.assertEqual(unrelated.read_text(), "[Desktop Entry]\nName=Other App\nExec=other-app\n")
        self.assertEqual(self.installer().install(), 0)
        self.assertEqual(hello.read_text(), installed)

        self.assertEqual(self.installer().uninstall(), 0)
        self.assertEqual(hello.read_text(), original)
        self.assertTrue(unrelated.exists())

    def test_cachyos_hello_mask_created_for_clean_home_is_removed_on_uninstall(self) -> None:
        target = self.paths.config / "autostart/cachyos-hello.desktop"
        self.assertEqual(self.installer().install(), 0)
        self.assertTrue(target.is_file())
        self.assertIn("Hidden=true", target.read_text())
        self.assertEqual(self.installer().uninstall(), 0)
        self.assertFalse(target.exists())

    def test_missing_cachyos_hello_does_not_create_an_autostart_mask(self) -> None:
        self.machine["cachyos_hello_autostart"] = False
        self.assertEqual(self.installer().install(), 0)
        self.assertFalse((self.paths.config / "autostart/cachyos-hello.desktop").exists())

    def test_font_validation_uses_family_while_gtk_setting_keeps_size_description(self) -> None:
        fonts = self.installer().source_manifest()["fonts"]
        self.assertEqual(fonts["gtk"]["family"], "Adwaita Sans")
        self.assertEqual(fonts["gtk"]["description"], "Adwaita Sans 11")

        # Model the fresh machine after the failed run: required packages are
        # already installed, while Sparrow files and user settings are absent.
        installer = self.installer()
        package_sets = installer.package_sets()
        self.machine["packages"].update(package_sets["required"] + package_sets["defaults"])
        self.machine["packages"].add(package_sets["polkit_agent"]["package"])
        self.machine["commands"].update(package_sets["required_executables"])
        self.machine["commands"].add(package_sets["polkit_agent"]["executable"])
        self.machine["modules"].update(package_sets["required_python_modules"])
        self.machine.setdefault("themes", set()).add("Bibata-Modern-Ice")

        self.assertEqual(installer.install(), 0)
        self.assertTrue(any("Complete Sparrow desktop: already installed" in message for message in self.messages))
        font_queries = [
            event[-1]
            for event in self.machine["events"]
            if event and event[0] == "fc-match"
        ]
        self.assertEqual(font_queries, ["Inter Black", "JetBrains Mono Nerd Font", "Adwaita Sans"])
        self.assertEqual(self.machine["fontconfig"]["Adwaita Sans 11"], "Noto Sans")
        self.assertEqual(self.machine["gsettings"].get("font-name"), "Adwaita Sans 11")
        required = set(package_sets["required"])
        required_reinstalls = [
            event for event in self.machine["events"]
            if event[:3] == ("sudo", "pacman", "-S") and required.intersection(event[4:])
        ]
        self.assertEqual(required_reinstalls, [])

    def test_blank_home_bootstrap_has_wallpaper_before_shell_without_seeding_generated_state(self) -> None:
        installer = self.installer()
        self.assertEqual(installer.install(), 0)
        runtime = self.paths.config / "quickshell/sparrow"
        self.assertTrue((runtime / "wallpapers/default.png").is_file())
        wallpaper_unit = (self.paths.config / "systemd/user/sparrow-wallpaper.service").read_text()
        shell_unit = (self.paths.config / "systemd/user/sparrow-shell.service").read_text()
        self.assertIn("Before=graphical-session.target", wallpaper_unit)
        self.assertIn("ExecStartPost=/usr/bin/env SPARROW_AWWW_DAEMON_MANAGED=1", wallpaper_unit)
        self.assertIn("wallpaper.sh init", wallpaper_unit)
        self.assertIn("After=graphical-session.target", shell_unit)
        niri_config = (self.paths.config / "niri/config.kdl").read_text()
        self.assertIn('include "sparrow/appearance.kdl"', niri_config)
        self.assertIn('include optional=true "sparrow/generated-colors.kdl"', niri_config)
        wallpaper_script = (runtime / "scripts/wallpaper.sh").read_text()
        self.assertIn('default_wallpaper="$helper/../wallpapers/default.png"', wallpaper_script)
        seed = self.paths.config / "niri/sparrow/user-input.kdl"
        self.assertTrue(seed.is_file())
        self.assertIn("focus-follows-mouse", seed.read_text())
        self.assertRegex(seed.read_text(), r"(?s)touchpad\s*\{\s*tap\s*\}")
        self.assertFalse((self.paths.config / "niri/sparrow/generated-colors.kdl").exists())
        self.assertFalse((self.paths.cache / "sparrow-shell/palette.json").exists())

    def test_installer_creates_xdg_wallpaper_library_idempotently_and_preserves_user_contents(self) -> None:
        pictures = self.root / "Localized Pictures"
        self.machine["pictures_dir"] = str(pictures)
        self.assertEqual(self.installer().install(), 0)
        library = pictures / "wallpapers"
        self.assertTrue(library.is_dir())
        wallpaper = library / "personal.png"
        wallpaper.write_bytes(b"user wallpaper")

        self.assertEqual(self.installer().install(), 0)
        self.assertEqual(wallpaper.read_bytes(), b"user wallpaper")
        self.assertEqual(self.installer().uninstall(), 0)
        self.assertEqual(wallpaper.read_bytes(), b"user wallpaper")

    def test_wallpaper_library_fallback_honors_xdg_user_dirs_config(self) -> None:
        self.machine["commands"].discard("xdg-user-dir")
        pictures = self.root / "Images Localized"
        self.paths.config.mkdir(parents=True)
        (self.paths.config / "user-dirs.dirs").write_text('XDG_PICTURES_DIR="$HOME/Images Localized"\n')
        self.installer()._ensure_wallpaper_library()
        self.assertTrue((pictures / "wallpapers").is_dir())

    def test_full_temporary_home_install_then_real_wallpaper_bootstrap(self) -> None:
        required_sources = (
            shutil.which("matugen"), shutil.which("niri"),
            Path("/usr/share/themes/adw-gtk3/gtk-3.0/gtk.css").is_file(),
            Path("/usr/share/themes/adw-gtk3/gtk-4.0/libadwaita.css").is_file(),
        )
        if not all(required_sources):
            self.skipTest("Matugen, Niri and the required adw-gtk-theme sources are needed for the real convergence test")

        installer = self.installer()
        self.assertEqual(installer.install(), 0)
        thunar_launcher = self.paths.data / "applications/sparrow-files.desktop"
        gtk_settings = self.paths.config / "gtk-3.0/settings.ini"
        icon_theme = self.paths.data / "icons/Sparrow/index.theme"
        self.assertEqual(thunar_launcher.read_bytes(), (REPO / "applications/sparrow-files.desktop").read_bytes())
        self.assertIn("Exec=env GTK_THEME=Sparrow thunar %U", thunar_launcher.read_text())
        self.assertEqual(gtk_settings.read_bytes(), (REPO / "gtk/settings.ini").read_bytes())
        self.assertIn("gtk-icon-theme-name=Sparrow", gtk_settings.read_text())
        self.assertEqual(icon_theme.read_bytes(), (REPO / "icons/Sparrow/index.theme").read_bytes())
        self.assertIn("Inherits=Adwaita,hicolor", icon_theme.read_text())
        self.assertEqual(
            (self.paths.data / "themes/Sparrow/index.theme").read_bytes(),
            (REPO / "gtk/Sparrow/index.theme").read_bytes(),
        )
        runtime = self.paths.config / "quickshell/sparrow"
        self.assertEqual(tree_digest(REPO / "quickshell/sparrow"), tree_digest(runtime))
        self.assertFalse((self.paths.config / "niri/sparrow/display-outputs.kdl").exists())
        self.assertFalse((self.paths.config / "niri/sparrow/display-binds.kdl").exists())

        fakebin = self.root / "fakebin"
        fakebin.mkdir()
        niri = fakebin / "niri"
        niri.write_text(
            "#!/bin/sh\n"
            "case \"$*\" in\n"
            "  *'--json outputs'*) printf '%s\\n' '{\"eDP-1\":{}}' ;;\n"
            "  *'--json focused-output'*) printf '%s\\n' '{\"name\":\"eDP-1\"}' ;;\n"
            "  *) exit 0 ;;\n"
            "esac\n"
        )
        niri.chmod(0o700)
        awww = fakebin / "awww"
        awww.write_text(
            "#!/bin/sh\n"
            "if [ \"$1\" = query ] && [ \"$2\" = --json ]; then\n"
            "  printf '%s\\n' '{\"\": [{\"name\":\"eDP-1\",\"displaying\":{\"image\":\"\"}}]}'\n"
            "fi\nexit 0\n"
        )
        awww.chmod(0o700)
        pkill = fakebin / "pkill"
        pkill.write_text("#!/bin/sh\nexit 0\n")
        pkill.chmod(0o700)

        real_niri = shutil.which("niri")
        env = os.environ.copy()
        for name in ("NIRI_SOCKET", "WAYLAND_DISPLAY", "DISPLAY", "DBUS_SESSION_BUS_ADDRESS"):
            env.pop(name, None)
        env.update({
            "HOME": str(self.root), "XDG_CONFIG_HOME": str(self.paths.config),
            "XDG_DATA_HOME": str(self.paths.data), "XDG_STATE_HOME": str(self.paths.state),
            "XDG_CACHE_HOME": str(self.paths.cache), "NIRI_CONFIG": str(self.paths.config / "niri/config.kdl"),
            "PATH": f"{fakebin}:{os.environ['PATH']}", "SPARROW_AWWW_DAEMON_MANAGED": "1",
        })
        before_palette = self.paths.cache / "sparrow-shell/palette.json"
        self.assertFalse(before_palette.exists())
        result = subprocess.run(
            ["bash", str(runtime / "scripts/wallpaper.sh"), "init", "eDP-1", "eDP-1"],
            env=env, text=True, capture_output=True, timeout=120,
        )
        self.assertEqual(result.returncode, 0, result.stderr)
        palette = json.loads(before_palette.read_text())
        self.assertEqual((palette["theme_source"], palette["palette_style"], palette["appearance_mode"]),
                         ("dynamic", "auto", "auto"))
        generated = {
            "niri": self.paths.config / "niri/sparrow/generated-colors.kdl",
            "kitty": self.paths.config / "kitty/sparrow-colors.conf",
            "gtk3": self.paths.data / "themes/Sparrow/gtk-3.0/gtk.css",
            "gtk4": self.paths.data / "themes/Sparrow/gtk-4.0/libadwaita.css",
            "icon": self.paths.data / "icons/Sparrow/scalable/places/folder.svg",
        }
        self.assertTrue(all(path.is_file() for path in generated.values()))
        self.assertGreater(generated["gtk3"].stat().st_size, 100000)
        self.assertGreater(generated["gtk4"].stat().st_size, 10000)
        self.assertIn(palette["primary"], generated["gtk3"].read_text())
        self.assertIn(palette["primary"], generated["gtk4"].read_text())
        self.assertIn(palette["primary"], generated["icon"].read_text())
        generated_places = self.paths.data / "icons/Sparrow/scalable/places"
        for name in (
            "folder", "folder-open", "folder-documents", "folder-download", "folder-music",
            "folder-pictures", "folder-publicshare", "folder-templates", "folder-videos",
            "folder-remote", "folder-bookmarks", "folder-desktop", "user-desktop",
            "system-file-manager",
        ):
            icon = generated_places / f"{name}.svg"
            self.assertTrue(icon.is_file(), f"missing generated Sparrow Thunar icon alias: {name}")
            self.assertIn(palette["primary"], icon.read_text(), name)
        self.assertTrue((self.paths.data / "icons/Sparrow/symbolic/places/folder-symbolic.svg").is_file())
        self.assertTrue((self.paths.data / "icons/Sparrow/scalable/mimetypes/text-x-generic.svg").is_file())
        if shutil.which("gtk-update-icon-cache"):
            self.assertTrue((self.paths.data / "icons/Sparrow/icon-theme.cache").is_file())
        validated = subprocess.run([real_niri, "validate", "-c", str(self.paths.config / "niri/config.kdl")],
                                   env=env, text=True, capture_output=True, timeout=30)
        self.assertEqual(validated.returncode, 0, validated.stderr or validated.stdout)
        first_generated = {name: path.read_bytes() for name, path in generated.items()}
        first_generated["palette"] = before_palette.read_bytes()
        repeat = subprocess.run(
            ["bash", str(runtime / "scripts/wallpaper.sh"), "recolor"],
            env=env, text=True, capture_output=True, timeout=120,
        )
        self.assertEqual(repeat.returncode, 0, repeat.stderr)
        for name, path in generated.items():
            self.assertEqual(path.read_bytes(), first_generated[name], f"non-deterministic generated output: {name}")
        self.assertEqual(before_palette.read_bytes(), first_generated["palette"])

    def test_installed_portable_files_converge_with_the_live_ssd_source_map(self) -> None:
        source_map = json.loads((REPO / "installer/live-source-map.json").read_text())
        live_home = Path(os.environ.get("SPARROW_LIVE_HOME", str(Path.home())))
        live_config = live_home / ".config/niri/config.kdl"
        if not live_config.is_file():
            self.skipTest("known-good live Niri source is not available; set SPARROW_LIVE_HOME to audit it")

        represented_repo_files = {
            Path(path)
            for path in subprocess.check_output(
                ["git", "ls-files", "--cached", "--others", "--exclude-standard", "-z"], cwd=REPO
            ).decode().split("\0")
            if path
        }

        root_text = live_config.read_text()
        cursor_start = root_text.index("\ncursor {") + 1
        cursor_end = root_text.index("\n}", cursor_start) + 2
        live_cursor = root_text[cursor_start:cursor_end] + "\n"
        root_text = root_text[:cursor_start] + 'include optional=true "sparrow/cursor.kdl"' + root_text[cursor_end:]
        root_text = root_text.replace(
            'include "sparrow/generated-colors.kdl"',
            'include optional=true "sparrow/generated-colors.kdl"',
        )
        machine_comment = (
            "// Keep the existing output setup commented until it is intentionally selected.\n"
            "// -output \"eDP-1\" {\n"
            "//     mode \"1920x1080@120.030\"\n"
            "//     scale 2\n"
            "//     transform \"normal\"\n"
            "//     position x=1280 y=0\n"
            "// }\n"
        )
        root_text = root_text.replace(machine_comment, "")
        root_text = root_text.replace("\n\n\nhotkey-overlay", "\n\nhotkey-overlay")
        self.assertEqual((REPO / "niri/config.kdl").read_text(), root_text)
        self.assertEqual((REPO / "niri/sparrow/cursor.kdl").read_text(), live_cursor)

        mapped_live_files = set()
        for item in source_map["home_relative_sources"]:
            live_rel = item["live"].split("#", 1)[0]
            repo_source = REPO / item["repo"]
            self.assertTrue(repo_source.exists(), f"unrepresented repository source: {item['repo']}")
            repo_rel = Path(item["repo"])
            if repo_source.is_dir():
                for candidate in repo_source.rglob("*"):
                    if candidate.is_file():
                        self.assertIn(
                            candidate.relative_to(REPO), represented_repo_files,
                            f"portable source is not represented in the Git worktree: {candidate}",
                        )
            else:
                self.assertIn(repo_rel, represented_repo_files, f"portable source is not represented in the Git worktree: {repo_source}")
            if item["policy"] == "copy-tree-exact-to-canonical-runtime":
                live_tree = (live_home / live_rel).resolve()
                self.assertEqual(tree_digest(repo_source), tree_digest(live_tree), item["live"])
            elif item["policy"].startswith("copy-scaffold"):
                live_tree = live_home / live_rel
                self.assertTrue(live_tree.is_dir(), f"missing live theme tree: {item['live']}")
                for source_file in repo_source.rglob("*"):
                    if source_file.is_file():
                        live_file = live_tree / source_file.relative_to(repo_source)
                        self.assertTrue(live_file.is_file(), f"unrepresented theme source: {live_file}")
                        if source_file.name == "index.theme":
                            self.assertEqual(source_file.read_bytes(), live_file.read_bytes(), str(live_file))
            elif "#cursor-block" in item["live"]:
                self.assertEqual(repo_source.read_text(), live_cursor)
            elif item["live"] == ".config/niri/config.kdl":
                self.assertEqual(repo_source.read_text(), root_text)
            elif item["policy"] == "copy-with-generated-look-defaults-promoted":
                live_source = live_home / live_rel
                self.assertTrue(live_source.is_file(), f"missing live source: {item['live']}")
                mapped_live_files.add(live_rel)
                repo_text = repo_source.read_text()
                canonical_defaults = (
                    "    // One Niri gap supplies inner and outer window spacing on every display.\n"
                    "    // Sparrow's Pill reserves its own body space without replacing this gap.\n"
                    "    gaps 8\n"
                    "    struts {\n        left 0\n        right 0\n        top 0\n        bottom 0\n    }"
                )
                live_struts = (
                    "    // Default global spacing; Sparrow Look stores user overrides separately.\n"
                    "    gaps 6\n"
                    "    // The top edge is balanced against Sparrow's pill reservation in the\n"
                    "    // managed user fragment; keep the other outer struts fixed here.\n"
                    "    struts {\n        left 12\n        right 12\n        bottom 12\n    }"
                )
                self.assertIn(canonical_defaults, repo_text)
                normalized = repo_text.replace(canonical_defaults, live_struts)
                normalized = normalized.replace(
                    "\nwindow-rule {\n    geometry-corner-radius 12\n    clip-to-geometry true\n}\n\n"
                    "// Product motion default; Look-generated preferences override this when saved.\n"
                    "animations {\n    slowdown 1.5\n}\n",
                    "",
                )
                user_appearance = (live_home / ".config/niri/sparrow/user-appearance.kdl").read_text()
                self.assertIn("gaps 8", user_appearance)
                self.assertIn("left 0", user_appearance)
                self.assertIn("right 0", user_appearance)
                self.assertIn("top 0", user_appearance)
                self.assertIn("bottom 0", user_appearance)
                self.assertIn("geometry-corner-radius 12", (live_home / ".config/niri/sparrow/user-appearance.kdl").read_text())
                self.assertIn("slowdown 1.5", (live_home / ".config/niri/sparrow/user-appearance.kdl").read_text())
                self.assertEqual(normalized, live_source.read_text(), item["live"])
            elif item["policy"] == "copy-with-role-based-app-launch-actions-and-rishot-path-sanitized":
                live_source = live_home / live_rel
                self.assertTrue(live_source.is_file(), f"missing live source: {item['live']}")
                mapped_live_files.add(live_rel)
                normalized = live_source.read_text().replace(
                    'spawn-sh "\\"$HOME/.local/bin/rishot\\""',
                    'spawn "rishot"',
                )
                self.assertNotEqual(normalized, live_source.read_text(), "expected captured absolute Rishot invocation")
                app_migrations = {
                    'Super+T hotkey-overlay-title="Open Kitty" { spawn "kitty"; }':
                        'Super+T hotkey-overlay-title="Open Terminal" { spawn "sparrow-launch-app" "role" "terminal"; }',
                    'Super+E hotkey-overlay-title="Open Sparrow Files" { spawn "env" "GTK_THEME=Sparrow" "thunar"; }':
                        'Super+E hotkey-overlay-title="Open File manager" { spawn "sparrow-launch-app" "role" "file-manager"; }',
                    'Super+F hotkey-overlay-title="Open Firefox" { spawn "firefox"; }':
                        'Super+F hotkey-overlay-title="Open Browser" { spawn "sparrow-launch-app" "role" "browser"; }',
                }
                for old, new in app_migrations.items():
                    self.assertEqual(normalized.count(old), 1, f"expected original app binding: {old}")
                    normalized = normalized.replace(old, new)
                self.assertEqual(repo_source.read_text(), normalized, item["live"])
            elif item["policy"] == "copy-with-unavailable-secret-route-removed-after-conflict-consent":
                live_source = live_home / live_rel
                self.assertTrue(live_source.is_file(), f"missing live source: {item['live']}")
                mapped_live_files.add(live_rel)
                normalized = live_source.read_text().replace(
                    "org.freedesktop.impl.portal.Secret=gnome-keyring;\n", ""
                )
                self.assertIn("FileChooser=gtk;", normalized)
                self.assertIn("ScreenCast=gnome;", normalized)
                self.assertNotIn("org.freedesktop.impl.portal.Secret=", repo_source.read_text())
                self.assertEqual(repo_source.read_text(), normalized, item["live"])
            else:
                live_source = live_home / live_rel
                self.assertTrue(live_source.is_file(), f"missing live source: {item['live']}")
                mapped_live_files.add(live_rel)
                if item["policy"].startswith("copy-exact"):
                    self.assertEqual(repo_source.read_bytes(), live_source.read_bytes(), item["live"])

        live_sparrow_fragments = {
            f".config/niri/sparrow/{path.name}"
            for path in (live_home / ".config/niri/sparrow").glob("*.kdl")
            if ".backup" not in path.name and ".bak" not in path.name
        }
        excluded_fragments = {
            ".config/niri/sparrow/generated-colors.kdl",
            ".config/niri/sparrow/display-outputs.kdl",
            ".config/niri/sparrow/display-binds.kdl",
            ".config/niri/sparrow/user-binds.kdl",
            ".config/niri/sparrow/user-input.kdl",
            ".config/niri/sparrow/user-appearance.kdl",
        }
        mapped_fragments = {path for path in mapped_live_files if path.startswith(".config/niri/sparrow/")}
        self.assertEqual(live_sparrow_fragments - excluded_fragments, mapped_fragments)

        # These active Sparrow-owned file families are source inputs, not
        # generated state. Fail closed if the live SSD gains one that the
        # source map (and therefore repository deployment) does not cover.
        mapped_sources = {
            item["live"].split("#", 1)[0]
            for item in source_map["home_relative_sources"]
        }
        required_live_families = (
            (".config/systemd/user", "sparrow-*.service"),
            (".config/systemd/user/xdg-desktop-portal-gtk.service.d", "*.conf"),
            (".local/share/applications", "sparrow*.desktop"),
        )
        for directory, pattern in required_live_families:
            for live_file in (live_home / directory).glob(pattern):
                self.assertIn(
                    (Path(directory) / live_file.name).as_posix(),
                    mapped_sources,
                    f"live Sparrow-owned file is missing from the source map: {live_file}",
                )

        self.machine["themes"] = {"Bibata-Modern-Ice"}
        installer = self.installer()
        self.assertEqual(installer.install(), 0)
        for item in source_map["home_relative_sources"]:
            repo_source = REPO / item["repo"]
            destination = self.root / item["install"]
            if item["policy"] == "copy-tree-exact-to-canonical-runtime":
                runtime_target = destination
                for source_file in repo_source.rglob("*"):
                    if not source_file.is_file():
                        continue
                    relative = source_file.relative_to(repo_source)
                    deployed = runtime_target / relative
                    self.assertTrue(deployed.is_file(), f"not deployed: {relative}")
                    self.assertEqual(deployed.read_bytes(), source_file.read_bytes(), str(relative))
            elif item["policy"].startswith("copy-exact") or item["policy"].startswith("copy-with-") or item["policy"].startswith("extract-exact") or item["policy"] == "sanitize-generated-and-machine-comment":
                if item["policy"] == "copy-exact-when-no-agent-exists":
                    self.assertTrue(destination.is_file())
                    self.assertEqual(destination.read_bytes(), repo_source.read_bytes(), item["install"])
                elif item["policy"] == "copy-exact-when-bibata-exists":
                    self.assertTrue(destination.is_file())
                    self.assertEqual(destination.read_bytes(), repo_source.read_bytes(), item["install"])
                else:
                    self.assertEqual(destination.read_bytes(), repo_source.read_bytes(), item["install"])

        for tree_source, installed in (
            (REPO / "gtk/Sparrow", self.paths.data / "themes/Sparrow"),
            (REPO / "icons/Sparrow", self.paths.data / "icons/Sparrow"),
        ):
            for source_file in tree_source.rglob("*"):
                if source_file.is_file():
                    relative = source_file.relative_to(tree_source)
                    self.assertEqual((installed / relative).read_bytes(), source_file.read_bytes(), str(relative))

    def test_icon_preference_converges_only_while_sparrow_still_owns_it(self) -> None:
        self.assertEqual(self.installer().install(), 0)
        self.machine["gsettings"]["icon-theme"] = "Papirus"
        self.assertEqual(self.installer().install(), 0)
        self.assertEqual(self.machine["gsettings"]["icon-theme"], "Papirus")
        manifest = json.loads((self.paths.state / "sparrow-shell/installer/manifest.json").read_text())
        self.assertNotIn("org.gnome.desktop.interface/icon-theme", manifest.get("managed_settings", {}))

    def test_explicit_cursor_and_font_choices_are_preserved(self) -> None:
        self.machine["gsettings"].update({
            "cursor-theme": "Adwaita", "cursor-size": 32,
            "font-name": "Custom Sans 13", "icon-theme": "Papirus",
        })
        self.assertEqual(self.installer().install(), 0)
        self.assertEqual(self.machine["gsettings"]["cursor-theme"], "Adwaita")
        self.assertEqual(self.machine["gsettings"]["cursor-size"], 32)
        self.assertEqual(self.machine["gsettings"]["font-name"], "Custom Sans 13")
        self.assertEqual(self.machine["gsettings"]["icon-theme"], "Papirus")
        self.assertFalse((self.paths.config / "niri/sparrow/cursor.kdl").exists())
        self.assertFalse((self.paths.config / "environment.d/90-cursor.conf").exists())

    def test_user_input_seed_is_created_once_and_keeps_user_edits_on_update_and_uninstall(self) -> None:
        self.assertEqual(self.installer().install(), 0)
        target = self.paths.config / "niri/sparrow/user-input.kdl"
        self.assertIn("tap", target.read_text())
        target.write_text("// user-owned\n")
        self.assertEqual(self.installer().install(), 0)
        self.assertEqual(target.read_text(), "// user-owned\n")
        self.assertEqual(self.installer().uninstall(), 0)
        self.assertEqual(target.read_text(), "// user-owned\n")

    def test_exact_legacy_input_seed_is_migrated_but_other_user_state_is_not(self) -> None:
        target = self.paths.config / "niri/sparrow/user-input.kdl"
        target.parent.mkdir(parents=True)
        legacy = (
            "// Generated by Sparrow Input; do not edit.\n"
            "input {\n    keyboard {\n        repeat-rate 25\n        repeat-delay 600\n    }\n"
            "    focus-follows-mouse\n}\n"
        )
        target.write_text(legacy)
        installer = self.installer()
        self.assertEqual(installer.install(), 0)
        updated = target.read_text()
        self.assertIn("touchpad {\n        tap\n    }", updated)
        saved = installer.snapshots[str(target)]
        self.assertTrue(saved["exists"])
        self.assertEqual(Path(saved["backup"]).read_text(), legacy)
        self.assertEqual(self.installer().uninstall(), 0)
        self.assertEqual(target.read_text(), legacy)

    def test_modified_legacy_input_seed_is_preserved_on_update(self) -> None:
        target = self.paths.config / "niri/sparrow/user-input.kdl"
        target.parent.mkdir(parents=True)
        customized = (
            "// Generated by Sparrow Input; do not edit.\n"
            "input {\n    keyboard {\n        repeat-rate 25\n        repeat-delay 600\n    }\n"
            "    focus-follows-mouse\n}\n"
            "// retained user note\n"
        )
        target.write_text(customized)
        self.assertEqual(self.installer().install(), 0)
        self.assertEqual(target.read_text(), customized)

    def test_generated_look_override_is_not_seeded_or_overwritten(self) -> None:
        self.assertEqual(self.installer().install(), 0)
        target = self.paths.config / "niri/sparrow/user-appearance.kdl"
        self.assertFalse(target.exists())
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_text("// user's mutable Look choices\nlayout { gaps 9 }\n")
        self.assertEqual(self.installer().install(), 0)
        self.assertEqual(target.read_text(), "// user's mutable Look choices\nlayout { gaps 9 }\n")

    def test_systemd_validation_fails_if_a_required_binary_remains_missing_after_pacman(self) -> None:
        self.machine["missing_after_install"].add("qs")
        installer = self.installer()
        self.assertEqual(installer.install(), 2)
        self.assertTrue(any("still missing after package resolution" in message for message in self.messages))
        self.assertFalse((self.paths.config / "systemd/user/sparrow-shell.service").exists())
        self.assertFalse(any(event[:3] == ("systemd-analyze", "--user", "verify") for event in self.machine["events"]))

    def test_required_package_decline_leaves_xdg_fixture_empty(self) -> None:
        installer = self.installer(confirm=lambda _prompt, _default: False)
        self.assertEqual(installer.install(), 2)
        self.assertFalse(any(event[:3] == ("sudo", "pacman", "-S") for event in self.machine["events"]))
        self.assertFalse(self.paths.config.exists())

    def test_pacman_failure_stops_before_configuration_deployment(self) -> None:
        self.machine["pacman_failure"] = True
        self.machine["pacman_failure_exit_code"] = 42
        installer = self.installer()
        self.assertEqual(installer.install(), 42)
        self.assertFalse(self.paths.config.exists())
        self.assertFalse(any(event[0] == "niri" for event in self.machine["events"]))
        self.assertTrue(any("failed with exit status" in message for message in self.messages))

    def test_default_package_failure_stops_without_continuing_to_optional_prompt_or_deploying(self) -> None:
        self.machine["pacman_failure_at_transaction"] = 1
        installer = self.installer()
        self.assertEqual(installer.install(), 1)
        self.assertFalse(self.paths.config.exists())
        self.assertFalse(any("Choose optional feature packages" in message for message in self.messages))
        self.assertTrue(any("failed with exit status" in message for message in self.messages))

    def test_package_command_inherits_terminal_io_instead_of_capturing_progress(self) -> None:
        installer = self.installer()
        self.machine["commands"].update({"sudo", "pacman"})
        self.machine["packages"].update(installer.package_sets()["required"])
        self.machine["packages"].discard("kitty")
        installer._installed_package_cache = None
        self.assertTrue(installer._install_package_list(["kitty"], label="stdio test"))
        args, kwargs = next(
            (args, kwargs)
            for args, kwargs in reversed(self.machine["invocations"])
            if args[:3] == ("sudo", "pacman", "-S")
        )
        self.assertEqual(args[:4], ("sudo", "pacman", "-S", "--needed"))
        self.assertNotIn("stdout", kwargs)
        self.assertNotIn("stderr", kwargs)
        self.assertNotIn("text", kwargs)
        self.assertTrue(any("Starting pacman transaction" in message for message in self.messages))
        self.assertTrue(any("completed successfully" in message for message in self.messages))

    def test_production_command_runner_receives_inherited_stdio_options(self) -> None:
        calls = []

        def inert_runner(args, **kwargs):
            calls.append((tuple(args), dict(kwargs)))
            return subprocess.CompletedProcess(args, 0)

        installer = SparrowInstaller(self.paths, REPO, testing=False, run=inert_runner, output=self.messages.append)
        installer._command(["sudo", "pacman", "-S", "--needed", "kitty"], inherit_stdio=True)
        args, kwargs = calls[0]
        self.assertEqual(args[:3], ("sudo", "pacman", "-S"))
        self.assertNotIn("stdout", kwargs)
        self.assertNotIn("stderr", kwargs)
        self.assertNotIn("stdin", kwargs)
        self.assertNotIn("text", kwargs)

    def test_interrupted_default_transaction_is_resumable_without_deployment(self) -> None:
        self.machine["interrupt_at_transaction"] = 1
        first = self.installer()
        self.assertEqual(first.install(), 130)
        self.assertTrue(set(first.package_sets()["required"]) & self.machine["packages"])
        self.assertFalse(self.paths.config.exists())
        self.assertTrue(any("Pacman transaction for Complete Sparrow desktop was interrupted" in message for message in self.messages))
        self.assertFalse(any("Choose optional feature packages" in message for message in self.messages))

        self.machine["interrupt_at_transaction"] = None
        installed_before_resume = set(self.machine["packages"])
        resumed = self.installer()
        self.assertEqual(resumed.install(), 0)
        self.assertTrue((self.paths.config / "niri/config.kdl").is_file())
        transactions = [event for event in self.machine["events"] if event[:3] == ("sudo", "pacman", "-S")]
        self.assertEqual(len(transactions), 2)
        resume_transaction = next(event for event in reversed(transactions) if event[:3] == ("sudo", "pacman", "-S"))
        self.assertFalse(set(resume_transaction[4:]) & installed_before_resume)
        self.assertTrue((self.paths.config / "systemd/user/sparrow-shell.service").is_file())

    def test_prompt_interrupt_is_clean_and_does_not_traceback_or_deploy(self) -> None:
        def interrupt_prompt(_prompt, _default):
            raise KeyboardInterrupt
        installer = self.installer(confirm=interrupt_prompt)
        self.assertEqual(installer.install(), 130)
        self.assertTrue(any(message == "Installation cancelled by user. No further Sparrow changes were made." for message in self.messages))
        self.assertFalse(any("Traceback" in message for message in self.messages))
        self.assertFalse(self.paths.config.exists())

    def test_pacman_unavailable_is_reported_before_queries_or_deployment(self) -> None:
        self.machine["commands"].discard("pacman")
        installer = self.installer()
        self.assertEqual(installer.install(), 2)
        self.assertTrue(any("pacman is unavailable" in message for message in self.messages))
        self.assertFalse(self.paths.config.exists())

    def test_pacman_query_failure_does_not_assume_everything_is_missing(self) -> None:
        self.machine["pacman_query_failure"] = True
        installer = self.installer()
        self.assertEqual(installer.install(), 1)
        self.assertFalse(any(event[:3] == ("sudo", "pacman", "-S") for event in self.machine["events"]))
        self.assertFalse(self.paths.config.exists())

    def test_sudo_unavailable_stops_after_consent_without_deployment(self) -> None:
        self.machine["commands"].discard("sudo")
        installer = self.installer()
        self.assertEqual(installer.install(), 1)
        self.assertTrue(any("sudo is unavailable" in message for message in self.messages))
        self.assertFalse(self.paths.config.exists())

    def test_malformed_package_set_is_rejected_before_transactions(self) -> None:
        with tempfile.TemporaryDirectory(prefix="sparrow-invalid-manifest-") as temp:
            repository = Path(temp)
            package_dir = repository / "installer"
            package_dir.mkdir()
            (package_dir / "package-sets.json").write_text('{"required": "sudo pacman"}', encoding="utf-8")
            installer = SparrowInstaller(self.paths, repository, testing=True, test_machine=self.machine, output=self.messages.append)
            with self.assertRaisesRegex(ValueError, "required.*list"):
                installer.package_sets()
        self.assertEqual(self.machine["events"], [])

    def test_uninstall_after_interrupted_package_stage_is_safe_noop(self) -> None:
        self.machine["interrupt_at_transaction"] = 1
        self.assertEqual(self.installer().install(), 130)
        self.assertEqual(self.installer().uninstall(), 0)
        self.assertFalse(self.paths.config.exists())
        self.assertFalse(self.paths.state.exists())

    def test_existing_polkit_agent_is_preserved_and_sparrow_agent_is_not_staged(self) -> None:
        self.machine["existing_polkit_agent"] = True
        installer = self.installer()
        self.assertEqual(installer.install(), 0)
        self.assertFalse((self.paths.config / "systemd/user/sparrow-polkit-agent.service").exists())
        package_install = next(event for event in self.machine["events"] if event[:3] == ("sudo", "pacman", "-S"))
        self.assertNotIn("lxqt-policykit", package_install)

    def test_portal_config_is_copied_from_the_repository_after_conflict_consent(self) -> None:
        portal = self.paths.config / "xdg-desktop-portal/niri-portals.conf"
        portal.parent.mkdir(parents=True)
        portal.write_text("[preferred]\norg.freedesktop.impl.portal.ScreenCast=custom;\n")
        installer = self.installer()
        self.assertEqual(installer.install(), 0)
        package_events = [event for event in self.machine["events"] if event[:3] == ("sudo", "pacman", "-S")]
        self.assertTrue(any("xdg-desktop-portal-gnome" in event for event in package_events))
        self.assertEqual(portal.read_bytes(), (REPO / "xdg-desktop-portal/niri-portals.conf").read_bytes())

    def test_declining_complete_package_profile_deploys_no_sparrow_files(self) -> None:
        installer = self.installer(
            confirm=lambda prompt, default: False if "install these official repository packages" in prompt.lower() else default
        )
        self.assertEqual(installer.install(), 2)
        portal = self.paths.config / "xdg-desktop-portal/niri-portals.conf"
        self.assertFalse(portal.exists())
        self.assertNotIn("xdg-desktop-portal-gnome", self.machine["packages"])
        self.assertNotIn("firefox", self.machine["packages"])

    def test_canonical_desktop_feature_packages_and_rishot_are_installed_by_default(self) -> None:
        installer = self.installer()
        self.assertEqual(installer.install(), 0)
        self.assertIn("cava", self.machine["commands"])
        self.assertIn("wlsunset", self.machine["commands"])
        self.assertIn("gpu-screen-recorder", self.machine["commands"])
        self.assertIn("ddcutil", self.machine["commands"])
        self.assertIn("mpvpaper", self.machine["commands"])
        self.assertTrue((self.paths.home / ".local/bin/rishot").is_file())
        self.assertTrue(os.access(self.paths.home / ".local/bin/rishot", os.X_OK))
        self.assertTrue((self.paths.data / "rishot/src/shell.qml").is_file())
        self.assertTrue((self.paths.data / "applications/rishot.desktop").is_file())
        self.assertTrue((self.paths.data / "sparrow-shell/licenses/Rishot-LICENSE").is_file())
        self.assertTrue(any("Installed pinned Rishot" in message for message in self.messages))

    def test_default_profile_includes_xwayland_and_brightness_dependencies_and_repairs_missing_package(self) -> None:
        sets = self.installer().package_sets()
        defaults = set(sets["defaults"])
        executables = set(sets["required_executables"])
        self.assertIn("xwayland-satellite", defaults)
        self.assertIn("xwayland-satellite", executables)
        self.assertTrue({"brightnessctl", "ddcutil"}.issubset(defaults))
        self.assertTrue({"brightnessctl", "ddcutil"}.issubset(executables))
        self.assertIn("coreutils", sets["required"])

        self.assertEqual(self.installer().install(), 0)
        self.assertIn("xwayland-satellite", self.machine["packages"])
        self.assertTrue({"brightnessctl", "ddcutil", "xwayland-satellite"}.issubset(
            self.machine["commands"]
        ))

        self.machine["packages"].discard("xwayland-satellite")
        self.machine["packages"].discard("brightnessctl")
        self.machine["packages"].discard("ddcutil")
        self.machine["commands"].discard("xwayland-satellite")
        self.machine["commands"].discard("brightnessctl")
        self.machine["commands"].discard("ddcutil")
        self.messages.clear()
        self.assertEqual(self.installer().install(), 0)
        self.assertIn("xwayland-satellite", self.machine["packages"])
        self.assertIn("brightnessctl", self.machine["packages"])
        self.assertIn("ddcutil", self.machine["packages"])
        self.assertTrue(any(
            event[:3] == ("sudo", "pacman", "-S")
            and {"xwayland-satellite", "brightnessctl", "ddcutil"}.issubset(set(event))
            for event in self.machine["events"]
        ))
        transactions_after_repair = self.machine["pacman_transaction_count"]
        self.assertEqual(self.installer().install(), 0)
        self.assertEqual(self.machine["pacman_transaction_count"], transactions_after_repair)

    def test_mixer_keeps_single_brightness_fader_compact_and_labels_multiple_displays(self) -> None:
        mixer = (REPO / "quickshell/sparrow/Mixer.qml").read_text(encoding="utf-8")
        fader = (REPO / "quickshell/sparrow/VFader.qml").read_text(encoding="utf-8")
        self.assertIn(
            'readonly property int brightnessControlCount: Devices.ddcMonitors.length + (backlightBrightnessAvailable ? 1 : 0)',
            mixer,
        )
        self.assertIn('root.multipleBrightnessControls ? modelData.label : "Brightness"', mixer)
        self.assertIn('root.multipleBrightnessControls ? "Built-in Display" : "Brightness"', mixer)
        self.assertIn("subPersistent: root.multipleBrightnessControls", mixer)
        self.assertIn("elide: Text.ElideRight", fader)
        self.assertIn("Theme.secondaryText", fader)

    def test_yes_accepts_default_yes_but_never_bypasses_default_no_safety(self) -> None:
        installer = SparrowInstaller(
            self.paths, REPO, testing=True, assume_yes=True,
            test_machine=self.machine, output=self.messages.append,
        )
        self.assertTrue(installer._confirm("Install complete Sparrow profile?", True))
        self.assertFalse(installer._confirm("Replace another display manager?", False))

    def test_managed_rishot_rerun_is_idempotent_and_uninstall_preserves_user_config(self) -> None:
        self.assertEqual(self.installer().install(), 0)
        wrapper = self.paths.home / ".local/bin/rishot"
        user_config = self.paths.config / "rishot/config.json"
        user_config.parent.mkdir(parents=True)
        user_config.write_text('{"user":"keep"}\n')

        rerun = self.installer()
        self.assertEqual(rerun.install(), 0)
        self.assertTrue(any("already installed and unchanged" in message for message in self.messages))
        self.assertEqual(user_config.read_text(), '{"user":"keep"}\n')
        self.assertTrue(wrapper.is_file())

        self.assertEqual(self.installer().uninstall(), 0)
        self.assertFalse(wrapper.exists())
        self.assertFalse((self.paths.data / "applications/rishot.desktop").exists())
        self.assertFalse((self.paths.data / "rishot").exists())
        self.assertTrue(user_config.is_file())
        self.assertEqual(user_config.read_text(), '{"user":"keep"}\n')

    def test_preexisting_path_rishot_is_preserved_without_managed_replacement(self) -> None:
        self.machine["commands"].add("rishot")
        self.assertEqual(self.installer().install(), 0)
        self.assertFalse((self.paths.home / ".local/bin/rishot").exists())
        self.assertFalse((self.paths.data / "rishot").exists())
        self.assertTrue(any("preserving the existing installation" in message for message in self.messages))

    def test_greetd_packages_and_clean_install_login_setup_are_default(self) -> None:
        sets = self.installer().package_sets()
        self.assertTrue({"greetd", "greetd-tuigreet"}.issubset(set(sets["required"])))
        installer = self.installer()
        self.assertEqual(installer.install(), 0)
        self.assertTrue(self.machine.get("greetd_installed", False))

    def test_greetd_setup_prepares_recovery_tty_and_only_enables_next_boot(self) -> None:
        def consent(prompt: str, default: bool) -> bool:
            return True if "use sparrow's tested greetd/tuigreet" in prompt.lower() else self.confirm_full_profile(prompt, default)

        installer = self.installer(confirm=consent)
        self.assertEqual(installer.install(), 0)
        self.assertTrue(self.machine["greetd_installed"])
        self.assertEqual(self.machine["system_events"][0], ("systemctl", "enable", "--now", "getty@tty2.service"))
        self.assertEqual(self.machine["system_events"][-1], ("systemctl", "enable", "greetd.service"))
        self.assertFalse(any(event[:2] == ("systemctl", "start") or event[:2] == ("systemctl", "restart") for event in self.machine["system_events"]))
        root_manifest = json.loads(installer.manifest_path.read_text())
        self.assertTrue(root_manifest["greetd_managed"])

    def test_pinned_cursor_asset_is_deployed_per_user_and_restorable(self) -> None:
        installer = self.installer()
        self.assertEqual(installer.install(), 0)
        installed = self.paths.data / "icons/Bibata-Modern-Ice"
        self.assertEqual((installed / "index.theme").read_text(), "[Icon Theme]\nName=Bibata-Modern-Ice\n")
        self.assertEqual((installed / "cursors/arrow").read_bytes(), b"simulated cursor asset")
        self.assertEqual(self.machine["gsettings"].get("cursor-theme"), "Bibata-Modern-Ice")
        self.assertEqual(self.machine["gsettings"].get("cursor-size"), 24)
        self.assertTrue((self.paths.config / "niri/sparrow/cursor.kdl").is_file())
        self.assertEqual(self.installer().uninstall(), 0)
        self.assertFalse(installed.exists())

    def test_bibata_defaults_are_installed_only_when_asset_is_present(self) -> None:
        self.machine["themes"] = {"Bibata-Modern-Ice"}
        installer = self.installer()
        self.assertEqual(installer.install(), 0)
        cursor = self.paths.config / "niri/sparrow/cursor.kdl"
        self.assertIn(b'xcursor-theme "Bibata-Modern-Ice"', cursor.read_bytes())
        self.assertTrue((self.paths.config / "environment.d/90-cursor.conf").is_file())
        self.assertEqual(self.machine["gsettings"].get("cursor-theme"), "Bibata-Modern-Ice")
        self.assertEqual(self.machine["gsettings"].get("cursor-size"), 24)

    def test_testing_cannot_inject_a_live_command_runner(self) -> None:
        with self.assertRaisesRegex(ValueError, "forbids external command runners"):
            SparrowInstaller(self.paths, REPO, testing=True, run=subprocess.run)

    def test_niri_root_is_installed_as_the_tracked_file_not_synthesized(self) -> None:
        installer = self.installer()
        _, planned, _ = installer._planned_niri(validate=False)
        self.assertEqual(planned[self.paths.config / "niri/config.kdl"], (REPO / "niri/config.kdl").read_bytes())

    def test_fresh_niri_validation_can_wait_until_required_package_install(self) -> None:
        installer = self.installer()
        root, planned, _ = installer._planned_niri(validate=False)
        self.assertEqual(root, self.paths.config / "niri/config.kdl")
        self.assertTrue(planned[root])
        self.assertTrue(any("validation is deferred until after" in line for line in self.messages))

    def test_noninteractive_consent_never_accepts_package_prompt_default(self) -> None:
        installer = self.installer()
        self.assertFalse(installer._confirm("Install required packages?", True))
        self.assertTrue(any("without an interactive terminal" in line for line in self.messages))

    def test_full_noninteractive_install_stops_before_package_transaction(self) -> None:
        installer = SparrowInstaller(self.paths, REPO, testing=True, test_machine=self.machine, output=self.messages.append)
        with mock.patch("sys.stdin.isatty", return_value=False):
            self.assertEqual(installer.install(), 2)
        self.assertFalse(any(event[:3] == ("sudo", "pacman", "-S") for event in self.machine["events"]))
        self.assertFalse(self.paths.config.exists())

    def test_preinstalled_package_group_is_skipped_without_transaction(self) -> None:
        installer = self.installer()
        self.machine["packages"].add("kitty")
        self.machine["commands"].add("kitty")
        self.assertTrue(installer._install_package_list(["kitty"], label="already present"))
        self.assertEqual(self.machine["pacman_transaction_count"], 0)
        self.assertTrue(any("already installed" in message for message in self.messages))

    def test_installed_units_follow_custom_xdg_config_home(self) -> None:
        paths = XdgPaths(
            self.root,
            self.root / "config-alt",
            self.root / ".local/share",
            self.root / ".local/state",
            self.root / ".cache",
        )
        installer = SparrowInstaller(paths, REPO, testing=True, output=self.messages.append)
        unit = installer._unit_payload(REPO / "quickshell/sparrow/systemd/sparrow-shell.service")
        self.assertIn(b"%h/config-alt/quickshell/sparrow", unit)
        self.assertNotIn(b"%h/.config/quickshell/sparrow", unit)

    def test_conflict_is_preserved_when_user_declines(self) -> None:
        target = self.paths.config / "kitty/kitty.conf"
        target.parent.mkdir(parents=True)
        target.write_text("user kitty config\n")
        installer = self.installer(confirm=lambda _prompt, _default: False)
        installed = installer.write_file(target, b"Sparrow defaults\n", role="Kitty defaults")
        self.assertFalse(installed)
        self.assertEqual(target.read_text(), "user kitty config\n")

    def test_managed_quickshell_runtime_upgrade_replaces_old_bytes_without_touching_user_state(self) -> None:
        old_source = self.root / "runtime-v1"
        new_source = self.root / "runtime-v2"
        old_source.mkdir()
        new_source.mkdir()
        (old_source / "Mixer.qml").write_text("old managed runtime\n")
        (new_source / "Mixer.qml").write_text("updated Sparrow runtime\n")
        destination = self.paths.config / "quickshell/sparrow"

        original_installer = self.installer()
        self.assertTrue(original_installer.write_tree(destination, old_source, role="Quickshell runtime"))
        state = self.paths.state / "sparrow-shell/wallpaper"
        state.parent.mkdir(parents=True)
        state.write_text("user-selected-wallpaper\n")
        appearance = self.paths.config / "niri/sparrow/user-appearance.kdl"
        appearance.parent.mkdir(parents=True)
        appearance.write_text("// user Look choices\n")

        upgrade_installer = self.installer()
        upgrade_installer.managed = dict(original_installer.managed)
        self.assertTrue(upgrade_installer.write_tree(destination, new_source, role="Quickshell runtime"))
        self.assertEqual((destination / "Mixer.qml").read_text(), "updated Sparrow runtime\n")
        self.assertEqual(state.read_text(), "user-selected-wallpaper\n")
        self.assertEqual(appearance.read_text(), "// user Look choices\n")

    def test_unrelated_runtime_collision_stops_before_canonical_runtime(self) -> None:
        runtime = self.paths.config / "quickshell/sparrow"
        runtime.mkdir(parents=True)
        marker = runtime / "keep.txt"
        marker.write_text("not Sparrow\n")
        installer = self.installer(confirm=lambda prompt, _default: (
            prompt.startswith("Install these official repository packages") or "official Bibata" in prompt
        ))
        self.assertEqual(installer.install(), 1)
        self.assertEqual(marker.read_text(), "not Sparrow\n")
        self.assertTrue(marker.is_file())
        self.assertFalse((self.paths.config / "niri/config.kdl").exists())

    def test_fresh_install_is_idempotent_and_restorable(self) -> None:
        first = self.installer()
        self.assertEqual(first.install(), 0)
        runtime = self.paths.config / "quickshell/sparrow"
        entry = self.paths.config / "quickshell/sparrow"
        self.assertTrue((runtime / "shell.qml").is_file())
        self.assertTrue(entry.is_dir())
        self.assertFalse(entry.is_symlink())
        root_config = self.paths.config / "niri/config.kdl"
        self.assertTrue(root_config.is_file())
        self.assertTrue((self.paths.config / "systemd/user/sparrow-shell.service").is_file())
        self.assertTrue((self.paths.config / "systemd/user/sparrow-polkit-agent.service").is_file())
        self.assertTrue((self.paths.config / "xdg-desktop-portal/niri-portals.conf").is_file())
        self.assertIn("ScreenCast=gnome;", (self.paths.config / "xdg-desktop-portal/niri-portals.conf").read_text())
        self.assertIn("xdg-desktop-portal-gnome", self.machine["packages"])
        self.assertIn("wl-clipboard", self.machine["packages"])
        self.assertIn("curl", self.machine["packages"])
        manifest_before = json.loads(first.manifest_path.read_text())
        self.assertTrue(manifest_before["managed"])

        second = self.installer()
        self.assertEqual(second.install(), 0)
        self.assertTrue(entry.is_dir())
        self.assertEqual(root_config.read_text().count('include "sparrow/appearance.kdl"'), 1)
        self.assertEqual((self.paths.config / "xdg-desktop-portal/niri-portals.conf").read_text().count("FileChooser=gtk;"), 1)

        uninstaller = self.installer()
        self.assertEqual(uninstaller.uninstall(), 0)
        self.assertFalse(entry.exists())
        self.assertFalse(root_config.exists())
        self.assertFalse(runtime.exists())
        self.assertFalse((self.paths.config / "xdg-desktop-portal/niri-portals.conf").exists())
        self.assertTrue((self.paths.state / "sparrow-shell/installer/backups").is_dir())

    def test_dry_run_validates_and_leaves_xdg_fixture_unchanged(self) -> None:
        installer = SparrowInstaller(
            self.paths, REPO, dry_run=True, testing=True,
            confirm=lambda _prompt, default: default, output=self.messages.append,
        )
        self.assertEqual(installer.install(), 0)
        self.assertFalse(self.paths.config.exists())
        self.assertFalse(self.paths.data.exists())
        self.assertFalse(self.paths.state.exists())

    def test_replaced_niri_and_portal_files_restore_from_backup_on_uninstall(self) -> None:
        niri = self.paths.config / "niri/config.kdl"
        niri.parent.mkdir(parents=True)
        original_niri = 'output "DP-1" {\n    mode "1920x1080@60"\n}\n'
        niri.write_text(original_niri)
        portal = self.paths.config / "xdg-desktop-portal/niri-portals.conf"
        portal.parent.mkdir(parents=True)
        original_portal = "[preferred]\norg.freedesktop.impl.portal.ScreenCast=gnome;\n"
        portal.write_text(original_portal)

        installer = self.installer()
        self.assertEqual(installer.install(), 0)
        self.assertEqual(niri.read_bytes(), (REPO / "niri/config.kdl").read_bytes())
        self.assertEqual(portal.read_bytes(), (REPO / "xdg-desktop-portal/niri-portals.conf").read_bytes())

        self.assertEqual(self.installer().uninstall(), 0)
        self.assertEqual(niri.read_text(), original_niri)
        self.assertEqual(portal.read_text(), original_portal)

    def test_uninstall_keeps_user_edits_to_managed_file(self) -> None:
        target = self.paths.config / "starship.toml"
        installer = self.installer()
        self.assertTrue(installer.write_file(target, b"Sparrow\n", role="Starship"))
        installer._save_manifest()
        target.write_text("my later customization\n")
        self.assertEqual(self.installer().uninstall(), 0)
        self.assertEqual(target.read_text(), "my later customization\n")

    def test_uninstall_preserves_user_edits_to_replaced_niri_and_portal_files(self) -> None:
        niri = self.paths.config / "niri/config.kdl"
        niri.parent.mkdir(parents=True)
        original_niri = 'output "DP-1" {}\n'
        niri.write_text(original_niri)
        portal = self.paths.config / "xdg-desktop-portal/niri-portals.conf"
        portal.parent.mkdir(parents=True)
        portal.write_text("[preferred]\norg.freedesktop.impl.portal.FileChooser=gnome;\n")
        self.assertEqual(self.installer().install(), 0)

        niri.write_text(niri.read_text() + '\ninclude "user-extra.kdl"\n')
        portal.write_text(portal.read_text().replace("FileChooser=gtk;", "FileChooser=custom;"))
        self.assertEqual(self.installer().uninstall(), 0)
        self.assertIn('include "user-extra.kdl"', niri.read_text())
        self.assertIn("FileChooser=custom;", portal.read_text())

    def test_uninstall_defers_runtime_removal_while_shell_is_active(self) -> None:
        simulated = self.installer()
        self.assertEqual(simulated.install(), 0)
        self.assertEqual(self.machine["gsettings"]["color-scheme"], "prefer-dark")

        def bind_simulated_settings(installer):
            installer._gsettings_user_value = simulated._gsettings_user_value
            installer._set_gsettings_user_value = simulated._set_gsettings_user_value

        runtime = self.paths.config / "quickshell/sparrow"
        entry = self.paths.config / "quickshell/sparrow"

        def systemctl_stub(args, **_kwargs):
            active = args[:3] == ["systemctl", "--user", "is-active"]
            is_shell = active and args[-1] == "sparrow-shell.service"
            return subprocess.CompletedProcess(args, 0 if is_shell else 3, "active" if is_shell else "inactive", "")

        active_uninstaller = SparrowInstaller(
            self.paths, REPO, testing=False, run=systemctl_stub,
            confirm=lambda _prompt, default: default, output=self.messages.append,
        )
        bind_simulated_settings(active_uninstaller)
        active_uninstaller.old["greetd_managed"] = False
        self.assertEqual(active_uninstaller.uninstall(), 0)
        self.assertNotIn("color-scheme", self.machine["gsettings"])
        self.assertTrue(runtime.is_dir())
        self.assertTrue(entry.is_dir())
        self.assertTrue(active_uninstaller.manifest_path.is_file())

        def inactive_stub(args, **_kwargs):
            return subprocess.CompletedProcess(args, 3 if args[:3] == ["systemctl", "--user", "is-active"] else 0, "inactive", "")

        after_logout = SparrowInstaller(
            self.paths, REPO, testing=False, run=inactive_stub,
            confirm=lambda _prompt, default: default, output=self.messages.append,
        )
        bind_simulated_settings(after_logout)
        self.machine["gsettings"]["color-scheme"] = "prefer-light"
        self.assertEqual(after_logout.uninstall(), 0)
        self.assertEqual(self.machine["gsettings"]["color-scheme"], "prefer-light")
        self.assertFalse(runtime.exists())
        self.assertFalse(entry.exists())
        self.assertFalse(after_logout.manifest_path.exists())

    def test_rollback_restores_original_symlink(self) -> None:
        path = self.paths.config / "quickshell/sparrow"
        path.parent.mkdir(parents=True)
        path.symlink_to("../../old/sparrow")
        installer = self.installer()
        installer._snapshot_once(path)
        path.unlink()
        path.mkdir()
        installer._rollback()
        self.assertTrue(path.is_symlink())
        self.assertEqual(os.readlink(path), "../../old/sparrow")

    def test_failed_deployment_rolls_back_partial_files(self) -> None:
        installer = self.installer()
        apply_plan = installer._apply_plan

        def fail_after_plan(plan):
            apply_plan(plan)
            raise RuntimeError("simulated deployment failure")

        installer._apply_plan = fail_after_plan
        self.assertEqual(installer.install(), 1)
        self.assertFalse((self.paths.config / "niri/config.kdl").exists())
        self.assertFalse((self.paths.config / "quickshell/sparrow").exists())
        self.assertFalse((self.paths.config / "quickshell/sparrow").exists())
        self.assertFalse(installer.manifest_path.exists())

    def test_required_video_backend_blocks_deployment_when_repo_package_is_unavailable(self) -> None:
        self.machine["repo_packages"].discard("mpvpaper")
        self.assertEqual(self.installer().install(), 2)
        self.assertFalse((self.paths.config / "niri/config.kdl").exists())
        self.assertTrue(any("review the mpvpaper PKGBUILD" in message for message in self.messages))

    def test_preinstalled_aur_video_backend_allows_arch_install_without_reinstall(self) -> None:
        self.machine["os"] = "id=arch"
        self.machine["repo_packages"].discard("mpvpaper")
        self.machine["commands"].add("mpvpaper")
        self.assertEqual(self.installer().install(), 0)
        self.assertNotIn("pacman -Si mpvpaper", [" ".join(event) for event in self.machine["events"]])
        package_events = [event for event in self.machine["events"] if event[:3] == ("sudo", "pacman", "-S")]
        self.assertFalse(any("mpvpaper" in event for event in package_events))
        self.assertTrue((self.paths.config / "niri/config.kdl").is_file())

    def test_package_sets_keep_unselected_aur_out_of_automatic_lists(self) -> None:
        sets = self.installer().package_sets()
        automatic = set(sets["required"] + sets["defaults"])
        self.assertNotIn("bibata-cursor-theme", automatic)
        self.assertIn("mpvpaper", sets["required_feature_packages"])
        self.assertNotIn("Bibata-Modern-Ice", automatic)
        self.assertIn("hyprlock", sets["optional"]["hyprlock-fallback"])
        self.assertEqual(self.installer().source_manifest()["cursor"]["version"], "v2.0.6")
        self.assertEqual(sets["rishot"]["commit"], self.installer().source_manifest()["rishot"]["commit"])


if __name__ == "__main__":
    unittest.main()
