#!/bin/bash
# Mount read-only without launching or registering anything on the host Mac.
set -euo pipefail
image="${1:?Pass a DMG path}"
mount="$(mktemp -d)"
cleanup() {
  if [[ -d "$mount/AgentGitManager.app" ]]; then
    hdiutil detach "$mount" >/dev/null
  fi
  rmdir "$mount"
}
trap cleanup EXIT
codesign --verify "$image"
hdiutil verify "$image" >/dev/null
hdiutil attach -readonly -nobrowse -mountpoint "$mount" "$image" >/dev/null
app="$mount/AgentGitManager.app"
[[ "$(readlink "$mount/Applications")" == /Applications ]]
codesign --verify --deep --strict "$app"
plist="$app/Contents/Library/LaunchAgents/io.agentgitmanager.desktop.plist"
plutil -lint "$plist"
[[ "$(plutil -extract BundleProgram raw "$plist")" == Contents/MacOS/AgentGitManager ]]
if codesign -dvv "$app" 2>&1 | grep '^Authority=Developer ID Application:' >/dev/null; then
  agent="${plist%.plist}.agent.plist"
  plutil -lint "$agent"
  [[ "$(plutil -extract Label raw "$agent")" == io.agentgitmanager.desktop.agent ]]
  [[ "$(plutil -extract BundleProgram raw "$agent")" == Contents/MacOS/AgentGitManager ]]
  [[ "$(plutil -extract EnvironmentVariables.AGM_LAUNCHED raw "$agent")" == 1 ]]
  [[ "$(/usr/libexec/PlistBuddy -c 'Print :MachServices:io.agentgitmanager.desktop' "$agent")" == true ]]
fi
for path in MacOS/AgentGitManager Helpers/agm Helpers/agm-mcp; do
  exe="$app/Contents/$path"
  test -x "$exe"
  codesign --verify --strict "$exe"
  if LC_ALL=C grep -aFq '/Users/' "$exe"; then
    echo "Unexpected absolute home path in $path" >&2
    exit 1
  fi
done
test -f "$app/Contents/Resources/Licenses/libgit2.txt"
[[ "$(plutil -extract CFBundleIconName raw "$app/Contents/Info.plist")" == AppIcon ]]
test -s "$app/Contents/Resources/AppIcon.icns"
echo "Verified disk image, app, CLI, MCP, install link and LaunchAgent manifest."
