"""Customize compiled user-facing strings while retaining upstream localization keys."""

import json
from pathlib import Path
import re

APP_ROOT = Path(__file__).resolve().parents[1]
BRAND_WORD = re.compile(r"夏[铭銘][贰貳]|(?<![\w/.@-])(?:XiaMingEr|Poki)(?![\w./@-])")
UPSTREAM_NAMES = ("Poki Setup", "github.com/JosssphZhou/", "poki.dev", "poki://")
LOCALES = ("en", "zh-Hans", "zh-Hant")


def brand(value):
    if any(name in value for name in UPSTREAM_NAMES):
        return value
    return BRAND_WORD.sub("xiavis", value)


def brand_values(value):
    if isinstance(value, dict):
        if isinstance(value.get("value"), str):
            value["value"] = brand(value["value"])
        for item in value.values():
            brand_values(item)
    elif isinstance(value, list):
        for item in value:
            brand_values(item)


def apply(path):
    source = path.read_text(encoding="utf-8")
    catalog = json.loads(source)
    for key, entry in catalog.get("strings", {}).items():
        translations = entry.get("localizations", {})
        brand_values(translations)
        title = brand(key)
        if title == key or entry.get("shouldTranslate") is False:
            continue
        for language in LOCALES:
            translations.setdefault(language, {"stringUnit": {"state": "translated", "value": title}})
        entry["localizations"] = translations
    updated = json.dumps(catalog, ensure_ascii=False, indent=2) + "\n"
    if json.loads(source) != catalog:
        path.write_text(updated, encoding="utf-8")


if __name__ == "__main__":
    for catalog in sorted(APP_ROOT.rglob("*.xcstrings")):
        apply(catalog)
