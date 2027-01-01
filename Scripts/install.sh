#!/bin/zsh
# Builds, copies to /Applications and starts Polykit through its login agent.
set -euo pipefail
cd "${0:A:h}/.."
Scripts/build.sh
agent=~/Library/LaunchAgents/com.akash.polykit.plist
launchctl bootout "gui/$UID/com.akash.polykit" 2>/dev/null || true
pkill -x Polykit 2>/dev/null || true
for i in {1..20}; do pgrep -x Polykit >/dev/null || break; sleep 0.2; done
ditto dist/Polykit.app /Applications/Polykit.app
if [[ ! -f "$agent" ]]; then
  # The first start creates the login agent. After that, restart through it so crash recovery works right away.
  open /Applications/Polykit.app
  for i in {1..25}; do [[ -f "$agent" ]] && break; sleep 0.2; done
  if [[ -f "$agent" ]]; then pkill -x Polykit || true; sleep 1; fi
fi
if [[ -f "$agent" ]]; then launchctl bootstrap "gui/$UID" "$agent"; fi
echo "Polykit is running"
