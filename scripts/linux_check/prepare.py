"""Copies the app's source with Apple's imports and database macros taken out, ready for run.sh."""
import re
import sys
from pathlib import Path

APPLE = "SwiftUI|SwiftData|Charts|UIKit|PhotosUI|AVFoundation|LocalAuthentication|UserNotifications|UniformTypeIdentifiers|ImageIO|CryptoKit|CommonCrypto|Security|HealthKit"
# Files that are nearly all Apple calls. PlatformStandIn.swift declares what the rest of the app uses from them.
SKIP = {"FilePicker.swift", "ColourPicker.swift", "ProtectedBackup.swift", "BackupArchive.swift", "HealthLink.swift", "AppSigning.swift", "DashboardTestData.swift",
        "ProgressPhotoCamera.swift"}


def convert(text):
    text = re.sub(rf"^import ({APPLE})$", "import Foundation; import Observation", text, flags=re.M)
    text = re.sub(r"^\s*#Index<.*$", "", text, flags=re.M)
    text = re.sub(r"@Attribute\([^)]*\) ", "", text)
    text = re.sub(r"@Model\s+(@?\w* ?)?final class (\w+) \{", r"final class \2: PersistentModel {", text)
    return text


# Tests that touch these need an iPhone or the simulator, so they only run in Xcode.
NEEDS_IPHONE = re.compile(r"BackupArchive|BackupFolder|ProtectedBackup|AppSigning|UIGraphics|UIColor|ProgressPhotoImage|TrainingStore\.open|url: |"
                          r"rollback|CGImage|UIImage\(named|HealthLink|documentsDirectory"
                          # The exercise list is downloaded by the Xcode build.
                          r"|ExerciseCatalogue|muscle: \"[a-z]|testWorkoutPrefill")


def portable(text):
    """Leaves out each function that needs an iPhone, and then those that call one left out."""
    pattern = re.compile(r"\n    (?:@\w+\s+)?(?:private )?(?:static )?func (\w+).*?\n    \}(?=\n)", re.S)
    gone = set()
    while True:
        found = {m.group(1) for m in pattern.finditer(text)
                 if NEEDS_IPHONE.search(m.group(0)) or any(re.search(rf"\b{g}\(", m.group(0)[10:]) for g in gone)}
        if found <= gone:
            return pattern.sub(lambda m: "" if m.group(1) in gone else m.group(0), text), gone
        gone |= found


def tests(out):
    """Copies the unit tests and writes the list of them that XCTest needs on Linux."""
    cases = []
    for path in sorted(Path("Tests").glob("*.swift")):
        text = re.sub(r"^@testable import .*$", "", convert(path.read_text()), flags=re.M)
        text, gone = portable(text)
        if skipped := sorted(g for g in gone if g.startswith("test")):
            print(f"{path.stem}, not run here: {', '.join(skipped)}")
        (out / path.name).write_text(text)
        name = re.search(r"class (\w+): XCTestCase", text).group(1)
        names = re.findall(r"^    (?:@MainActor )?func (test\w+)\(\)( async)?", text, flags=re.M)
        rows = [f'("{n}", {f"asyncTest({name}.{n})" if a else f"{name}.{n}"})' for n, a in names]
        cases.append(f"testCase([{', '.join(rows)}])")
    (out / "Runner.swift").write_text("import XCTest\n@main enum Runner { @MainActor static func main() { XCTMain([\n"
                                      + ",\n".join(cases) + "\n]) } }\n")


def main(out, mode=""):
    out, here = Path(out) / "app", Path(__file__).parent
    out.mkdir()
    for path in sorted(Path("TrainingLog").rglob("*.swift")):
        if path.name not in SKIP:
            text = path.read_text()
            if path.name == "BackupFilePicker.swift":
                text = "import Foundation\n" + text[text.index("enum BackupAge"):]
            if mode == "test":
                text = text.replace("@main\n", "")
                text = text.replace('Bundle.main.object(forInfoDictionaryKey: "NextSetEdition")', '("trial" as Any?)')
            (out / path.name).write_text(convert(text))
    for path in here.glob("*StandIn.swift"):
        (out / path.name).write_text(path.read_text())
    if mode == "test":
        tests(out)
        # Foundation on Linux can't evaluate #Predicate on a class's stored property, so the tests use closures.
        # The type-check keeps the real macro, which is what says whether the database would accept it.
        for path in out.glob("*.swift"):
            path.write_text(re.sub(r"#Predicate\b", "Predicate", path.read_text()))
        (out / "Predicate.swift").write_text(
            "struct Predicate<T> {\n    let test: (T) throws -> Bool\n    init(_ test: @escaping (T) throws -> Bool) { self.test = test }\n"
            "    func evaluate(_ row: T) throws -> Bool { try test(row) }\n}\n")


main(*sys.argv[1:3])
