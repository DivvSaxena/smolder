#!/bin/bash
# Removes the app and its login item. Keeps your history unless you pass --all.
set -euo pipefail
LABEL=com.divv.smolder
[ -n "${NO_START:-}" ] || launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null || true
rm -f "$HOME/Library/LaunchAgents/$LABEL.plist"
rm -rf "$HOME/Applications/Smolder.app"
if [ "${1:-}" = "--all" ]; then rm -rf "$HOME/Library/Application Support/Smolder"; fi
echo "Smolder is removed."
if grep -q Smolder "$HOME/.claude/settings.json" 2>/dev/null; then
  echo "One thing left: delete the \"statusLine\" entry from ~/.claude/settings.json."
fi
