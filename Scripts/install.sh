#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
: "${TEAM_ID:?Set TEAM_ID to your own signing team}"
[[ -f .deps/lib/libagmtransport.a ]] || bash Scripts/bootstrap.sh
app=AgentGitManager
label=io.agentgitmanager.desktop
dest="$HOME/Applications"
tools="$dest/AgentGitManagerTools"
plist="$HOME/Library/LaunchAgents/$label.plist"
domain="gui/$(id -u)"
xcodebuild -project "$app.xcodeproj" -scheme "$app" -configuration Release \
  -destination 'platform=macOS' -derivedDataPath DerivedData \
  DEVELOPMENT_TEAM="$TEAM_ID" CODE_SIGN_STYLE=Automatic CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO build
product="DerivedData/Build/Products/Release/$app.app"
codesign --verify --strict "$product"
codesign -dv "$product" 2>&1 | grep -Fx "TeamIdentifier=$TEAM_ID"
entitlements=$(codesign -d --entitlements - --xml "$product" 2>/dev/null)
group=$(plutil -extract keychain-access-groups.0 raw - <<< "$entitlements")
[[ "$group" == *".$label" ]] || exit 1
if [[ "$(/usr/libexec/PlistBuddy -c "Print :com.apple.security.get-task-allow" /dev/stdin <<< "$entitlements" 2>/dev/null || true)" == true ]]; then
  echo "Refusing a debuggable service build." >&2
  exit 1
fi
swift build -c release --product agm
swift build -c release --product agm-mcp
bin=$(swift build -c release --show-bin-path)
umask 077
mkdir -p "$tools" "$HOME/Library/LaunchAgents"
launchctl bootout "$domain/$label" 2>/dev/null || true
if [[ -e "$dest/$app.app" ]]; then
  mv "$dest/$app.app" "$dest/$app-$(date +%s).app"
fi
ditto "$product" "$dest/$app.app"
install -m 755 "$bin/agm" "$bin/agm-mcp" "$tools/"
plutil -create xml1 "$plist"
plutil -insert Label -string "$label" "$plist"
plutil -insert ProgramArguments -json '[]' "$plist"
plutil -insert ProgramArguments.0 -string "$dest/$app.app/Contents/MacOS/$app" "$plist"
plutil -insert RunAtLoad -bool YES "$plist"
plutil -insert EnvironmentVariables -json '{"AGM_LAUNCHED":"1"}' "$plist"
plutil -insert MachServices -json '{"io.agentgitmanager.desktop":true}' "$plist"
launchctl bootstrap "$domain" "$plist"
"$tools/agm" projects
