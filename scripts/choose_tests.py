"""Turn "[only testOne testTwo]" in a commit message into xcodebuild arguments. Without it, every interface test runs.
With a part number and a count after the message, every test is dealt out between that many parts.
"[times 5]" as well runs each of the chosen tests five times, to tell a fault from bad luck."""
import re
import sys
from pathlib import Path

TARGET = "TrainingLogUITests"


def choose(message, folder, part=1, parts=1):
    wanted = re.search(r"\[only ([^\]]+)\]", message)
    if not wanted and parts == 1:
        return [f"-only-testing:{TARGET}"]
    known = {}
    for file in sorted(folder.glob("*.swift")):
        text = file.read_text()
        group = re.search(r"class (\w+): XCTestCase", text)
        for name in re.findall(r"func (test\w+)\(", text) if group else []:
            known[name] = group[1]
    names = wanted[1].split() if wanted else list(known)
    missing = [name for name in names if name not in known]
    if missing:
        raise SystemExit(f"No interface test called {', '.join(missing)}.")
    chosen = [f"-only-testing:{TARGET}/{known[name]}/{name}" for name in names[part - 1::parts]]
    times = re.search(r"\[times (\d+)\]", message)
    if chosen and wanted and times:
        chosen += ["-test-iterations", times[1]]
    return chosen


if __name__ == "__main__":
    print(*choose(sys.argv[1], Path(__file__).parent.parent / "Tests/UI", *map(int, sys.argv[2:4])))
