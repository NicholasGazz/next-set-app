"""Print the ID of an available iPhone compatible with this Xcode SDK. "18" as an argument asks for that iOS version."""
import json
import re
import subprocess
import sys

def output(*args):
    return subprocess.check_output(args, text=True).strip()

def runtime_version(runtime):
    # Runtime names look like "...SimRuntime.iOS-26-0", sometimes with extra text after the numbers.
    match = re.search(r"\.iOS-(\d+(?:-\d+)*)", runtime)
    return tuple(int(part) for part in match.group(1).split("-")) if match else None

# The same iPhone each time, so pictures from two runs can be compared.
PREFERRED = "iPhone 16e"

def select(devices, sdk, major=None):
    candidates = []
    for runtime, models in devices.items():
        version = runtime_version(runtime)
        if version is None or not (17,) <= version <= sdk or (major and version[0] != major):
            continue
        for model in models:
            if model.get("isAvailable", True) and model["name"].startswith("iPhone"):
                candidates.append((version, model["name"] == PREFERRED, model["name"], model["udid"], runtime))
    if not candidates:
        raise SystemExit(f"No iPhone simulator with iOS {major or 'this Xcode supports'} is installed.")
    best = max(candidates)
    print(f"Using {best[2]} on {best[4]}", file=sys.stderr)
    return best[3]

if __name__ == "__main__":
    sdk = output("xcrun", "--sdk", "iphonesimulator", "--show-sdk-version")
    devices = json.loads(output("xcrun", "simctl", "list", "devices", "available", "--json"))
    print(select(devices["devices"], tuple(int(part) for part in re.findall(r"\d+", sdk)),
                 int(sys.argv[1]) if len(sys.argv) > 1 else None))
