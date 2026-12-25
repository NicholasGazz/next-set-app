"""Copy the pictures out of an exported Xcode result, named after the test and the screen."""
import json
import re
import shutil
import sys
from pathlib import Path


def tidy(text):
    return re.sub(r"[^A-Za-z0-9 ,-]+", "", text).strip()


def collect(source, target):
    target.mkdir(parents=True, exist_ok=True)
    copied = 0
    for test in json.loads((source / "manifest.json").read_text()):
        name = tidy(test.get("testIdentifier", "test").split("/")[-1])
        for order, item in enumerate(test.get("attachments", []), 1):
            file = source / item["exportedFileName"]
            if file.suffix.lower() not in (".png", ".jpg", ".jpeg", ".heic", ".txt"):
                continue
            # Xcode adds "_0_<identifier>" to the name the test gave.
            title = tidy(re.sub(r"_\d+_[0-9A-Fa-f-]{36}$", "", Path(item.get("suggestedHumanReadableName", "screen")).stem))
            shutil.copy(file, target / f"{name} {order:02} {title}{file.suffix.lower()}")
            copied += 1
    return copied


if __name__ == "__main__":
    print(f"{collect(Path(sys.argv[1]), Path(sys.argv[2]))} screenshots")
