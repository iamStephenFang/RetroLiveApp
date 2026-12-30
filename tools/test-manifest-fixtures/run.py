#!/usr/bin/env python3
"""Check shared Manifest examples and boundary cases with both production parsers."""

import copy
import json
import subprocess
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
EXAMPLES = ROOT / "protocol" / "examples"
LEGACY = ROOT / "legacy-camera" / "RetroLiveCamera" / "Shared"
MODERN = ROOT / "modern-importer" / "RetroLiveImporter" / "API"
TOOLS = Path(__file__).resolve().parent


def cases():
    live = json.loads((EXAMPLES / "manifest-v1.json").read_text())
    photo = json.loads((EXAMPLES / "photo-only-v1.json").read_text())
    device_photo = json.loads((EXAMPLES / "device-photo-v1.json").read_text())
    yield "live", live, True
    yield "photo only", photo, True
    yield "device photo", device_photo, True
    yield "optional null", {**photo, "motion": None, "thumbnail": None}, True
    yield "unknown field", {**live, "futureField": {"ignored": True}}, True
    for path, value, valid in [
        ("schemaVersion", 99, False),
        ("schemaVersion", True, False),
        ("schemaVersion", 1.5, False),
        ("schemaVersion", 1.0, True),
        ("assetId", "../asset", False),
        ("createdAt", "not a date", False),
        ("createdAt", "2026-02-30T17:20:14.000Z", False),
        ("createdAt", "2026-08-05T17:20:14.125Z", True),
        ("createdAt", "2026-08-05T17:20:14Z", False),
        ("orientation", 9, False),
        ("orientation", 1.5, False),
        ("aspectRatio", "1:1", True),
        ("aspectRatio", "16:9", True),
        ("aspectRatio", "original", True),
        ("aspectRatio", "3:2", False),
        ("aspectRatio", 123, False),
        ("deviceModelIdentifier", "", False),
        ("photo.width", -1, False),
        ("photo.width", 2147483648, False),
        ("photo.byteLength", 0, False),
        ("photo.byteLength", 1.5, False),
        ("photo.byteLength", 9223372036854775808, False),
        ("photo.sha256", "invalid", False),
        ("photo.filename", "../outside", True),
        ("motion.durationSeconds", 0, False),
        ("motion.stillImageTimeSeconds", -0.1, False),
        ("motion.stillImageTimeSeconds", 3.0, False),
        ("motion", 123, False),
        ("thumbnail", [], False),
    ]:
        document = copy.deepcopy(live)
        keys = path.split(".")
        parent = document
        for key in keys[:-1]:
            parent = parent[key]
        parent[keys[-1]] = value
        yield f"{path}={value}", document, valid
    for key in ("assetId", "createdAt", "aspectRatio", "photo"):
        document = dict(live)
        del document[key]
        yield f"missing {key}", document, False
    document = copy.deepcopy(live)
    del document["motion"]["stillImageTimeSeconds"]
    yield "missing still image time", document, False


def main():
    with tempfile.TemporaryDirectory(prefix="retrolive-manifest-") as directory:
        work = Path(directory)
        camera = work / "camera"
        importer = work / "importer"
        subprocess.run([
            "clang", "-fobjc-arc", "-framework", "Foundation", "-framework", "AVFoundation",
            "-I", LEGACY / "Asset", "-I", LEGACY / "Capture", "-I", LEGACY / "Device",
            TOOLS / "main.m", LEGACY / "Asset/RLVManifest.m", "-o", camera,
        ], check=True)
        subprocess.run([
            "swiftc", MODERN / "ManifestV1.swift", MODERN / "ManifestParser.swift",
            TOOLS / "main.swift", "-module-cache-path", work / "module-cache", "-o", importer,
        ], check=True)
        path = work / "manifest.json"
        count = 0
        for name, document, valid in cases():
            path.write_text(json.dumps(document))
            for binary in (camera, importer):
                expected = 0 if valid else 1
                if binary == importer and document.get("schemaVersion") == 99:
                    expected = 2
                result = subprocess.run([binary, path]).returncode
                if result != expected:
                    raise SystemExit(f"FAIL {binary.name}: {name} (exit {result}, expected {expected})")
            count += 1
        print(f"PASS {count} Manifest cases with camera and Importer production parsers")


if __name__ == "__main__":
    main()
