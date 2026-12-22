#!/usr/bin/env python3
"""One read-only validator/resolver shared by QML discovery and palette generation.

Only bundled JSON is discovered. No user paths, imports, commands or QML URLs.
The embedded Default is an intentional recovery copy, checked against the bundle.
"""
from __future__ import annotations

import copy
import json
import math
import re
import sys
from pathlib import Path

BUNDLED = Path(__file__).resolve().parents[1] / "themes"
MAX_BYTES = 65536
DEFAULT_THEME = {'schemaVersion': 1,
 'themeApi': 1,
 'id': 'sparrow-default',
 'name': 'Sparrow Default',
 'revision': 1,
 'tokens': {'typography': {'body': {'family': 'Inter Black',
                                    'size': 12.5,
                                    'weight': 600,
                                    'tracking': 0},
                           'heading': {'family': 'Inter Black',
                                       'size': 10,
                                       'weight': 600,
                                       'tracking': 1.6},
                           'numeric': {'family': 'Inter Black',
                                       'size': 12.5,
                                       'weight': 600,
                                       'tracking': 0}},
            'geometry': {'radiusSmall': 7,
                         'radiusTile': 13,
                         'settingsRowRadius': 9,
                         'settingsHeaderHeight': 22},
            'spacing': {'settingsRowPadding': 12, 'settingsIconGap': 13},
            'motion': {'fast': 140,
                       'standard': 300,
                       'morph': 420,
                       'shapeshift': 820,
                       'glide': 260}},
 'variants': {'pill': 'default',
              'launcher': 'default',
              'settings': 'default',
              'notification': 'default',
              'controls': 'default'},
 'palette': {'mode': 'dark',
             'roles': {'background': '#1a1110',
                       'error': '#ffb4ab',
                       'error_container': '#93000a',
                       'inverse_on_surface': '#392e2c',
                       'inverse_primary': '#904b3d',
                       'inverse_surface': '#f1dfdb',
                       'on_background': '#f1dfdb',
                       'on_error': '#690005',
                       'on_error_container': '#ffdad6',
                       'on_primary': '#561f13',
                       'on_primary_container': '#ffdad3',
                       'on_primary_fixed': '#3a0a03',
                       'on_primary_fixed_variant': '#733427',
                       'on_secondary': '#442a24',
                       'on_secondary_container': '#ffdad3',
                       'on_secondary_fixed': '#2c1510',
                       'on_secondary_fixed_variant': '#5d3f39',
                       'on_surface': '#f1dfdb',
                       'on_surface_variant': '#d8c2bd',
                       'on_tertiary': '#3d2f04',
                       'on_tertiary_container': '#f9e0a6',
                       'on_tertiary_fixed': '#241a00',
                       'on_tertiary_fixed_variant': '#554519',
                       'outline': '#a08c88',
                       'outline_variant': '#534340',
                       'primary': '#ffb4a5',
                       'primary_container': '#733427',
                       'primary_fixed': '#ffdad3',
                       'primary_fixed_dim': '#ffb4a5',
                       'scrim': '#000000',
                       'secondary': '#e7bdb4',
                       'secondary_container': '#5d3f39',
                       'secondary_fixed': '#ffdad3',
                       'secondary_fixed_dim': '#e7bdb4',
                       'shadow': '#000000',
                       'source_color': '#e0563b',
                       'surface': '#1a1110',
                       'surface_bright': '#423734',
                       'surface_container': '#271d1b',
                       'surface_container_high': '#322826',
                       'surface_container_highest': '#3d3230',
                       'surface_container_low': '#231917',
                       'surface_container_lowest': '#140c0a',
                       'surface_dim': '#1a1110',
                       'surface_tint': '#ffb4a5',
                       'surface_variant': '#534340',
                       'tertiary': '#dcc48c',
                       'tertiary_container': '#554519',
                       'tertiary_fixed': '#f9e0a6',
                       'tertiary_fixed_dim': '#dcc48c'}},
 'wallpaper': None}
ROLE_NAMES = frozenset(DEFAULT_THEME["palette"]["roles"])
VARIANTS = {key: frozenset({"default"}) for key in DEFAULT_THEME["variants"]}


def exact(value, keys, label):
    if not isinstance(value, dict) or set(value) != set(keys):
        raise ValueError(f"{label}: unexpected or missing fields")


def number(value, minimum, maximum, label):
    if isinstance(value, bool) or not isinstance(value, (int, float)) or not math.isfinite(value) or not minimum <= value <= maximum:
        raise ValueError(f"{label}: expected number in {minimum}..{maximum}")


def luminance(color):
    channels = [int(color[index:index + 2], 16) / 255 for index in (1, 3, 5)]
    linear = [value / 12.92 if value <= 0.04045 else ((value + 0.055) / 1.055) ** 2.4 for value in channels]
    return sum(value * weight for value, weight in zip(linear, (0.2126, 0.7152, 0.0722)))


def validate(definition):
    exact(definition, DEFAULT_THEME, "manifest")
    for key in ("schemaVersion", "themeApi"):
        if type(definition[key]) is not int or definition[key] != 1:
            raise ValueError(f"unsupported {key}")
    if not isinstance(definition["id"], str) or not re.fullmatch(r"[a-z][a-z0-9-]{0,63}", definition["id"]):
        raise ValueError("invalid theme id")
    if not isinstance(definition["name"], str) or not 1 <= len(definition["name"].strip()) <= 64 or any(ord(c) < 32 for c in definition["name"]):
        raise ValueError("invalid theme name")
    if type(definition["revision"]) is not int or not 1 <= definition["revision"] <= 1000000:
        raise ValueError("invalid revision")
    tokens = definition["tokens"]
    exact(tokens, DEFAULT_THEME["tokens"], "tokens")
    exact(tokens["typography"], ("body", "heading", "numeric"), "typography")
    for name, role in tokens["typography"].items():
        exact(role, ("family", "size", "weight", "tracking"), name)
        if not isinstance(role["family"], str) or not 1 <= len(role["family"]) <= 80 or not re.fullmatch(r"[\w .-]+", role["family"]):
            raise ValueError("invalid font family")
        number(role["size"], 8, 48, "font size")
        number(role["weight"], 100, 900, "font weight")
        if role["weight"] % 100:
            raise ValueError("font weight must be a multiple of 100")
        number(role["tracking"], -1, 4, "font tracking")
    for group, low, high in (("geometry", 0, 64), ("spacing", 0, 48), ("motion", 0, 2000)):
        exact(tokens[group], DEFAULT_THEME["tokens"][group], group)
        for name, value in tokens[group].items():
            number(value, low, high, name)
    number(tokens["geometry"]["settingsHeaderHeight"], 16, 64, "header height")
    exact(definition["variants"], VARIANTS, "variants")
    for slot, variant in definition["variants"].items():
        if not isinstance(variant, str) or variant not in VARIANTS[slot]:
            raise ValueError(f"unsupported variant: {slot}")
    exact(definition["palette"], ("mode", "roles"), "palette")
    if definition["palette"]["mode"] not in ("dark", "light"):
        raise ValueError("invalid palette mode")
    exact(definition["palette"]["roles"], ROLE_NAMES, "palette roles")
    for value in definition["palette"]["roles"].values():
        if not isinstance(value, str) or not re.fullmatch(r"#[0-9a-fA-F]{6}", value):
            raise ValueError("palette roles require opaque RGB hex")
    roles = definition["palette"]["roles"]
    for foreground, background in (("on_surface", "surface"), ("on_background", "background"),
                                  ("on_primary", "primary"), ("on_primary_container", "primary_container"),
                                  ("on_error", "error"), ("on_error_container", "error_container")):
        light, dark = sorted((luminance(roles[foreground]), luminance(roles[background])), reverse=True)
        if (light + 0.05) / (dark + 0.05) < 4.5:
            raise ValueError(f"insufficient text contrast: {foreground}/{background}")
    # V1 foundation reserves this field; asset/package support is not implemented.
    if definition["wallpaper"] is not None:
        raise ValueError("wallpaper assets are not supported by theme API 1")
    return copy.deepcopy(definition)


def read_json(path, *, allow_symlink=False):
    if (path.is_symlink() and not allow_symlink) or not path.is_file() or path.stat().st_size > MAX_BYTES:
        raise ValueError("expected bounded regular JSON file")
    return json.loads(path.read_text(encoding="utf-8"))


def catalog(directory=BUNDLED):
    themes = {"sparrow-default": copy.deepcopy(DEFAULT_THEME)}
    errors = []
    if not directory.is_dir() or directory.is_symlink():
        return {"themes": list(themes.values()), "errors": ["bundled theme directory unavailable; using recovery Default"]}
    for path in sorted(directory.glob("*.json")):
        try:
            definition = validate(read_json(path))
            if path.stem != definition["id"]:
                raise ValueError("filename must match theme id")
            themes[definition["id"]] = definition
        except (ValueError, OSError, UnicodeError) as error:
            errors.append(f"{path.name}: {error}")
    if not (directory / "sparrow-default.json").is_file():
        errors.append("bundled Default missing; using recovery Default")
    return {"themes": list(themes.values()), "errors": errors}


def resolve(preferences, available=None):
    if not isinstance(preferences, dict):
        raise ValueError("preferences must be an object")
    available = catalog() if available is None else available
    requested = preferences.get("visualThemeId", "sparrow-default")
    theme = next((item for item in available["themes"] if item["id"] == requested), DEFAULT_THEME)
    # Missing preference preserves stable's existing Static/Dynamic behavior.
    use_theme = preferences.get("useThemeColors", False) is True
    return {"theme": copy.deepcopy(theme), "requestedId": requested,
            "fallback": theme["id"] != requested, "useThemeColors": use_theme,
            "colorSource": "theme" if use_theme else preferences.get("paletteMode", "dynamic"),
            "paletteVariant": preferences.get("paletteVariant", "auto"),
            "appearanceMode": preferences.get("appearanceMode", "auto")}


def select(preferences, theme_id, available=None):
    available = catalog() if available is None else available
    if not any(item["id"] == theme_id for item in available["themes"]):
        raise ValueError("theme is unavailable")
    result = copy.deepcopy(preferences)
    result["visualThemeId"] = theme_id
    return result


def main():
    if sys.argv[1:] != ["catalog"]:
        raise ValueError("usage: theme_model.py catalog")
    print(json.dumps(catalog(), allow_nan=False))


if __name__ == "__main__":
    try:
        main()
    except (ValueError, OSError) as error:
        print(str(error), file=sys.stderr)
        raise SystemExit(1)
