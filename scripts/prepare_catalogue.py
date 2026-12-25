"""Build the app's offline exercise list from the pinned RepDB checkout: names and muscle tags only."""
import hashlib
import json
from pathlib import Path
import shutil
import sys

SOURCE_COMMIT = "240f80216db18050f19d9cd8402ca126476d2b96"
JSON_BLOB = "0191a6969c28336dff0dfac34d3110de0c1f2091"


def prepare(source, output):
    data = (source / "exercises.json").read_bytes()
    if hashlib.sha1(b"blob " + str(len(data)).encode() + b"\0" + data).hexdigest() != JSON_BLOB:
        raise ValueError("Unexpected catalogue revision")
    entries = []
    for row in json.loads(data)["exercises"]:
        if not row.get("name_en"):
            raise ValueError(f"Exercise without a name: {row['id']}")
        entries.append(dict(id=row["id"], name=row["name_en"],
                            primary=row.get("primary_muscles", []), secondary=row.get("secondary_muscles", []),
                            bodyweight=row["is_bodyweight"], timed=row.get("force_type") == "static"))
    if len(entries) != 708 or len({row["id"] for row in entries}) != len(entries):
        raise ValueError("Unexpected catalogue size or duplicate identifiers")
    if output.exists():
        shutil.rmtree(output)
    output.mkdir(parents=True)
    shutil.copyfile(source / "LICENSE-DATA.md", output / "LICENSE-DATA.md")
    (output / "index.json").write_text(json.dumps(entries, ensure_ascii=False, separators=(",", ":")), encoding="utf-8")
    print(f"Prepared {len(entries)} exercise names (no pictures or technique text)")


if __name__ == "__main__":
    prepare(Path(sys.argv[1]), Path(sys.argv[2]))
