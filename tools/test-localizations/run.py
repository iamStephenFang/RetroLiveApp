#!/usr/bin/env python3
"""Check localization coverage, formatting, and target resource membership on macOS."""
import json
from pathlib import Path
import re
import subprocess

ROOT = Path(__file__).resolve().parents[2]
LANGUAGES = {"en", "zh-Hans", "zh-Hant", "zh-Hant-TW", "zh-Hant-HK", "ja", "fr", "es", "ar"}
FORMAT = re.compile(r"%(?:%|(?:[1-9]\d*\$)?[-+ #0]*\d*(?:\.\d+)?(?:hh|ll|h|l|L|z|t|j)?[@diuoxXfFeEgGaAcsp])")


def plist(path):
    return json.loads(subprocess.check_output(["plutil", "-convert", "json", "-o", "-", str(path)]))


def check_target(project, source, target_name, tables):
    objects = project["objects"]
    target = next(obj for obj in objects.values()
                  if obj["isa"] == "PBXNativeTarget" and obj["name"] == target_name)
    resources = {
        objects[file]["fileRef"]
        for phase in target["buildPhases"]
        if objects[phase]["isa"] == "PBXResourcesBuildPhase"
        for file in objects[phase]["files"]
    }
    for directory, table in tables:
        expected_paths = {
            (Path(directory) / f"{locale}.lproj" / table).as_posix()
            for locale in LANGUAGES
        }
        matching = [
            group for ref in resources
            if (group := objects[ref])["isa"] == "PBXVariantGroup"
            and group["name"] == table
            and {objects[child]["path"] for child in group["children"]} == expected_paths
        ]
        assert len(matching) == 1, f"{target_name}: incorrect resource registration for {directory}/{table}"
        reference = plist(source / directory / "en.lproj" / table)
        for locale in sorted(LANGUAGES):
            path = source / directory / f"{locale}.lproj" / table
            translation = plist(path)
            assert translation.keys() == reference.keys(), (
                f"{path}: missing {reference.keys() - translation.keys()}, "
                f"extra {translation.keys() - reference.keys()}"
            )
            for key, original in reference.items():
                localized = translation[key]
                assert localized.strip(), f"{path}: empty translation for {key}"
                assert FORMAT.findall(localized) == FORMAT.findall(original), (
                    f"{path}: incompatible format placeholders for {key}"
                )
                assert localized.count("\n") == original.count("\n"), f"{path}: newline mismatch for {key}"
        print(f"{target_name}: {directory}/{table} — {len(reference)} keys × {len(LANGUAGES)} localizations OK")


def main():
    legacy = ROOT / "legacy-camera"
    modern = ROOT / "modern-importer"
    legacy_project = plist(legacy / "RetroLiveCamera.xcodeproj/project.pbxproj")
    modern_project = plist(modern / "RetroLiveImporter.xcodeproj/project.pbxproj")
    for project in [legacy_project, modern_project]:
        regions = set(project["objects"][project["rootObject"]]["knownRegions"])
        assert LANGUAGES <= regions, f"Missing project regions: {LANGUAGES - regions}"
    check_target(legacy_project, legacy / "RetroLiveCamera", "RetroLiveCamera",
                 [(".", "Localizable.strings"), ("Resources/LegacyInfoPlist", "InfoPlist.strings")])
    check_target(legacy_project, legacy / "RetroLiveCamera", "RetroLiveClassic",
                 [(".", "Localizable.strings"), ("Resources/ClassicInfoPlist", "InfoPlist.strings")])
    check_target(modern_project, modern / "RetroLiveImporter", "RetroLiveImporter",
                 [(".", "Localizable.strings"), (".", "InfoPlist.strings")])


if __name__ == "__main__":
    main()
