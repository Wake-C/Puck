#!/bin/sh
# Builds isolated fixture apps, never Puck.app and never user settings.
set -eu
cd "$(dirname "$0")/../.."
mode=${1:---build-only}
case "$mode" in --build-only|--run) ;; *) printf '%s\n' 'Usage: tests/macos/run.sh [--build-only|--run]' >&2; exit 2;; esac
if [ "$(uname -s)" != Darwin ]; then
    printf '%s\n' 'BLOCKED: macOS with Xcode command-line tools is required.' >&2
    exit 77
fi
root="$PWD/build/macos-e2e"
mkdir -p "$root"
python3 - "$root/source-manifest.json" <<'PY'
import hashlib, json, pathlib, subprocess, sys
paths = ['gesture.h', 'input_darwin.m', 'tests/macos/harness.m',
         'tests/macos/fixture.m', 'tests/macos/run.sh']
manifest = {
    'commit': subprocess.check_output(['git', 'rev-parse', 'HEAD'], text=True).strip(),
    'working_tree_dirty': bool(subprocess.check_output(['git', 'status', '--porcelain'], text=True)),
    'source_sha256': {p: hashlib.sha256(pathlib.Path(p).read_bytes()).hexdigest() for p in paths},
}
pathlib.Path(sys.argv[1]).write_text(json.dumps(manifest, indent=2) + '\n')
PY
cc=${CC:-clang}
"$cc" -Wall -Wextra -Werror -Wno-unused-parameter tests/macos/fixture.m -framework Cocoa -framework ApplicationServices -o "$root/fixture"
"$cc" -Wall -Wextra -Werror -Wno-unused-parameter tests/macos/harness.m -framework Cocoa -framework ApplicationServices -framework Carbon -o "$root/harness"
python3 - "$root/source-manifest.json" <<'PY'
import hashlib, json, pathlib, sys
manifest = json.loads(pathlib.Path(sys.argv[1]).read_text())
for path, expected in manifest['source_sha256'].items():
    if hashlib.sha256(pathlib.Path(path).read_bytes()).hexdigest() != expected:
        raise SystemExit('Build source changed while compiling: ' + path)
PY
for item in FixtureA FixtureB PuckInputHarness; do
    app="$root/$item.app"
    mkdir -p "$app/Contents/MacOS"
    binary=fixture
    agent=false
    [ "$item" != PuckInputHarness ] || { binary=harness; agent=true; }
    cp "$root/$binary" "$app/Contents/MacOS/$item"
    cat > "$app/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>local.puck.e2e.$item</string>
<key>CFBundleName</key><string>$item</string>
<key>CFBundleExecutable</key><string>$item</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleVersion</key><string>1</string>
<key>LSUIElement</key><$agent/>
</dict></plist>
EOF
    /usr/bin/codesign --force --sign - "$app"
done
printf '%s\n' "Built macOS integration harness: $root/PuckInputHarness.app"
if [ "$mode" = --run ]; then
    PUCK_TEST_COMMIT="$(git rev-parse HEAD)" "$root/PuckInputHarness.app/Contents/MacOS/PuckInputHarness" "$root"
fi
