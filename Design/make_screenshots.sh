#!/bin/zsh
# Renders docs/screenshot-light.png and docs/screenshot-dark.png from the real app window.
# Uses the debug build's screenshot mode (SimpleTeX/App/ScreenshotMode.swift). Your SimpleTeX
# preferences are backed up first and restored exactly afterwards.
set -euo pipefail
cd "$(dirname "$0")/.."
export DEVELOPER_DIR=${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}
LSREG=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

xcodebuild build -project SimpleTeX.xcodeproj -scheme SimpleTeX -derivedDataPath build/DerivedData \
  -skipPackagePluginValidation -skipMacroValidation -quiet

# A built copy of the sample project, outside Dropbox/iCloud.
cp -R Design/screenshot-project "$WORK/heat-kernel-notes"
(cd "$WORK/heat-kernel-notes" && latexmk -pdf -interaction=nonstopmode main.tex >/dev/null 2>&1 || true)

defaults export com.example.SimpleTeX "$WORK/prefs.plist" 2>/dev/null || true
ditto build/DerivedData/Build/Products/Debug/SimpleTeX.app "$WORK/SimpleTeX.app"
$LSREG -f "$WORK/SimpleTeX.app"
mkdir -p docs

open -n -a "$WORK/SimpleTeX.app" \
  --env SIMPLETEX_SCREENSHOT_PROJECT="$WORK/heat-kernel-notes" --env SIMPLETEX_SCREENSHOT_OUTPUT="$PWD/docs" --args \
  -fontSize 13 -lineSpacing 1.2 -fontFamily "" -interfaceTextSize system -wrapMode window -theme Automatic \
  -lightTheme "Default Light" -darkTheme "Default Dark" -appAppearance system -vimMode NO -showLineNumbers YES
for i in {1..90}; do sleep 1; pgrep -f "$WORK/SimpleTeX.app" >/dev/null || break; done
pkill -TERM -f "$WORK/SimpleTeX.app" 2>/dev/null || true
$LSREG -u "$WORK/SimpleTeX.app"

# Restore preferences exactly (import, then drop keys that didn't exist before).
if [[ -f "$WORK/prefs.plist" ]]; then
  python3 - "$WORK/prefs.plist" <<'PY'
import plistlib, subprocess, sys
before = plistlib.load(open(sys.argv[1], "rb"))
now = plistlib.loads(subprocess.run(["defaults", "export", "com.example.SimpleTeX", "-"], capture_output=True).stdout)
subprocess.run(["defaults", "import", "com.example.SimpleTeX", sys.argv[1]], check=True)
for key in set(now) - set(before):
    subprocess.run(["defaults", "delete", "com.example.SimpleTeX", key], check=True)
PY
fi
ls -la docs/screenshot-*.png
