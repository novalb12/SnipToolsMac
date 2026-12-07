#!/bin/bash
# Runs SnipToolsMac's tests with code coverage, then lists any function of the app that no test ran.
#   ./test.sh                     every test (the coverage check only runs for the whole suite)
#   ./test.sh EditorCropTests     only matching tests (anything `swift test --filter` accepts)
# The tests open real windows on screen for a few minutes: leave the mouse and keyboard alone.
# They need no permissions and change nothing on the Mac (see src/App/Outside.swift).
cd "$(dirname "$0")"
SCRATCH="$HOME/Library/Caches/SnipToolsMacBuild"

if [ $# -gt 0 ]; then
  exec swift test --scratch-path "$SCRATCH" --filter "$1"
fi

JSON="$(swift test --show-codecov-path --scratch-path "$SCRATCH")"
rm -f "$JSON"
swift test --enable-code-coverage --scratch-path "$SCRATCH"
status=$?
if [ ! -f "$JSON" ]; then   # SwiftPM only writes the report when every test passed
  DIR="$(dirname "$JSON")"
  TESTS="$(ls -td "$(dirname "$DIR")"/*.xctest | head -1)"   # its name depends on the Swift version
  xcrun llvm-profdata merge -sparse "$DIR"/XCTest*.profraw -o "$DIR/merged.profdata" &&
    xcrun llvm-cov export -instr-profile "$DIR/merged.profdata" \
      "$TESTS/Contents/MacOS/$(basename "$TESTS" .xctest)" > "$JSON" ||
    { echo "The coverage report failed, so this run can't list the functions no test ran."; exit 1; }
fi
python3 - "$JSON" "$PWD/src/" <<'PY'
import json, subprocess, sys

report, sources = sys.argv[1], sys.argv[2]
data = json.load(open(report))["data"][0]

# Line coverage of the app's own files.
lines = [f["summary"]["lines"] for f in data["files"] if f["filename"].startswith(sources)]
covered, total = sum(l["covered"] for l in lines), sum(l["count"] for l in lines)

# Functions, by mangled name (private ones are prefixed with their file).
touched = {}
for f in data["functions"]:
    files = [n for n in f["filenames"] if n.startswith(sources)]
    if not files or files[0].endswith("/main.swift"):   # main.swift starts the app; tests can't run it
        continue
    name = f["name"][f["name"].rfind(":$s") + 1:] if ":$s" in f["name"] else f["name"]
    key = (files[0][len(sources):], name)
    touched[key] = touched.get(key, False) or f["count"] > 0

keys = sorted(touched)
out = subprocess.run(["xcrun", "swift-demangle", "--simplified"], input="\n".join(k[1] for k in keys),
                     capture_output=True, text=True).stdout.splitlines()
generated = ("implicit closure", "default argument", "@objc ", "thunk", "outlined", "key path")
named, closures = [], []
for (file, mangled), readable in zip(keys, out):
    if any(g in readable for g in generated):
        continue
    (closures if "closure #" in readable else named).append((file, readable, touched[(file, mangled)]))

def summary(items):
    return sum(1 for i in items if i[2]), len(items)

n_hit, n_all = summary(named)
c_hit, c_all = summary(closures)
print(f"\nCoverage of src")
print(f"  functions: {n_hit}/{n_all} run by the tests")
print(f"  closures:  {c_hit}/{c_all} run")
print(f"  lines:     {covered}/{total} ({100 * covered / max(total, 1):.1f}%)")
missed = [i for i in named if not i[2]]
if missed:
    print("\nFunctions no test ran:")
    for file, readable, _ in missed:
        print(f"  {file}: {readable}")
if not missed:
    unrun = [i for i in closures if not i[2]]
    if unrun:
        print("\nClosures no test ran (mostly the real calls to macOS that the tests replace):")
        for file, readable, _ in unrun:
            print(f"  {file}: {readable}")
sys.exit(1 if missed else 0)
PY
coverage=$?
[ $status -ne 0 ] && exit $status
exit $coverage
