#!/bin/bash
# Builds Smolder on this Mac and starts it at login.
#   ./install.sh            the widget and menu bar flame
#   ./install.sh --energy   also shows your plan limits (sets Claude Code's status line)
set -euo pipefail
cd "$(dirname "$0")"

LABEL=com.divv.smolder
APP="$HOME/Applications/Smolder.app"
BIN="$APP/Contents/MacOS/Smolder"
AGENT="$HOME/Library/LaunchAgents/$LABEL.plist"

if [ "$(sw_vers -productVersion | cut -d. -f1)" -lt 14 ]; then echo "Smolder needs macOS 14 or later."; exit 1; fi
if ! xcrun --find swiftc >/dev/null 2>&1; then
  echo "Apple's command line tools are missing. Run this, then try again:"; echo "  xcode-select --install"; exit 1
fi

echo "Building..."
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
xcrun swiftc -O -swift-version 5 -parse-as-library main.swift -o "$TMP/Smolder"

mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$(dirname "$AGENT")"
[ -n "${NO_START:-}" ] || launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null || true
mv -f "$TMP/Smolder" "$BIN"
cp Info.plist "$APP/Contents/Info.plist"
cp main.swift "$APP/Contents/Resources/main.swift"
codesign --force --sign - "$APP" 2>/dev/null

cat > "$AGENT" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>Label</key><string>$LABEL</string>
<key>ProgramArguments</key><array><string>$BIN</string></array>
<key>RunAtLoad</key><true/>
<key>KeepAlive</key><dict><key>SuccessfulExit</key><false/></dict>
<key>LimitLoadToSessionType</key><string>Aqua</string>
<key>ProcessType</key><string>Interactive</string>
</dict></plist>
PLIST

if [ "${1:-}" = "--energy" ]; then
  /usr/bin/python3 - "$BIN" <<'PY'
import json, os, shlex, shutil, sys, time
path = os.path.expanduser("~/.claude/settings.json")
command = shlex.quote(sys.argv[1]) + " --statusline"
try:
    with open(path) as f: settings = json.load(f)
except FileNotFoundError:
    settings = {}
except ValueError:
    sys.exit("~/.claude/settings.json is not valid JSON, so it was left alone.")
now = (settings.get("statusLine") or {}).get("command", "")
if "Smolder" in now:
    print("Energy bars are already connected.")
elif now:
    print("You already have a status line, so it was left alone. The README shows how to use both.")
else:
    if os.path.exists(path): shutil.copy2(path, path + ".before-smolder-%d" % time.time())
    settings["statusLine"] = {"type": "command", "command": command}
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w") as f: json.dump(settings, f, indent=2, ensure_ascii=False); f.write("\n")
    print("Energy bars connected. They fill in after your next Claude Code reply.")
PY
fi

[ -n "${NO_START:-}" ] || launchctl bootstrap "gui/$(id -u)" "$AGENT"
echo "Done. Look for the flame in your menu bar. The first count can take a minute or two."
