"""Verify the device package before publishing the CI artifact."""
import json
import plistlib
import re
import sys
from pathlib import Path
from zipfile import ZipFile

# Next Set 2 installs beside Next Set, so it must never carry that app's ID.
IDENTIFIER, NAME, EDITION = "au.nicholas.nextset2", "Next Set 2", "trial"


def verify(path):
    root = "Payload/TrainingLog.app/"
    with ZipFile(path) as archive:
        if archive.testzip() is not None:
            raise ValueError("Corrupt zip member")
        info = plistlib.loads(archive.read(root + "Info.plist"))
        if info["CFBundleIdentifier"] != IDENTIFIER:
            raise ValueError("Unexpected bundle identifier")
        if info.get("CFBundleDisplayName") != NAME:
            raise ValueError("Unexpected app name")
        if info.get("NextSetEdition") != EDITION:
            raise ValueError("Unexpected edition")
        if info.get("NSHumanReadableCopyright") != "© Nicholas":
            raise ValueError("Unexpected app credit")
        if not all(info.get(key) is True for key in ("UIFileSharingEnabled", "LSSupportsOpeningDocumentsInPlace")):
            raise ValueError("The app's folder is inaccessible from Files")
        if info["CFBundleSupportedPlatforms"] != ["iPhoneOS"]:
            raise ValueError("Expected a physical iPhone build")
        # iOS closes an app that asks for Apple Health without these.
        if not all(info.get(key) for key in ("NSHealthUpdateUsageDescription", "NSHealthShareUsageDescription")):
            raise ValueError("Missing Apple Health usage strings")
        folder = root + "ExerciseCatalogue/"
        catalogue = json.loads(archive.read(folder + "index.json"))
        if len(catalogue) != 708 or len({row["id"] for row in catalogue}) != 708:
            raise ValueError("Incomplete device exercise catalogue")
        if any("pictures" in row or "instructions" in row for row in catalogue):
            raise ValueError("Catalogue should hold names and muscle tags only")
        members = set(archive.namelist())
        if any(name.startswith(folder) and name.endswith(".webp") for name in members):
            raise ValueError("Exercise pictures should no longer be bundled")
        if folder + "LICENSE-DATA.md" not in members:
            raise ValueError("Missing exercise licence")
        icons = info.get("CFBundleIcons", {})
        if icons.get("CFBundlePrimaryIcon", {}).get("CFBundleIconName") != "AppIcon":
            raise ValueError("Missing Next Set app icon")
        project = (Path(__file__).parent.parent / "project.yml").read_text()
        wanted = re.search(r"ALTERNATE_APPICON_NAMES: (.+)", project)[1].split()
        if missing := set(wanted) - set(icons.get("CFBundleAlternateIcons", {})):
            raise ValueError(f"Missing alternate app icons: {', '.join(sorted(missing))}")
        executable = archive.getinfo(root + info["CFBundleExecutable"])
        if not executable.file_size or not ((executable.external_attr >> 16) & 0o111):
            raise ValueError("Missing executable data or permissions")

if __name__ == "__main__":
    verify(sys.argv[1])
