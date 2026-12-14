#!/bin/zsh
set -euo pipefail
cd "${0:A:h}/.."
zsh scripts/build.sh
destination="$HOME/Applications/BrewUpdater.app"
agent="$HOME/Library/LaunchAgents/fi.local.BrewUpdater.plist"
mkdir -p "$HOME/Applications" "$HOME/Library/LaunchAgents"
launchctl bootout "gui/$(id -u)/fi.local.BrewUpdater" 2>/dev/null || true
ditto build/BrewUpdater.app "$destination"
# PlistBuddy handles spaces and XML characters in the user's home path.
rm -f "$agent"
/usr/libexec/PlistBuddy -c 'Add :Label string fi.local.BrewUpdater' "$agent"
/usr/libexec/PlistBuddy -c 'Add :ProgramArguments array' "$agent"
/usr/libexec/PlistBuddy -c "Add :ProgramArguments:0 string $destination/Contents/MacOS/BrewUpdater" "$agent"
/usr/libexec/PlistBuddy -c 'Add :RunAtLoad bool true' "$agent"
/usr/libexec/PlistBuddy -c 'Add :KeepAlive bool true' "$agent"
launchctl bootstrap "gui/$(id -u)" "$agent"
echo "BrewUpdater asennettu ja käynnistetty."
