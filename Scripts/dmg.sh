#!/bin/bash
# Build a development image or package an already exported Developer ID app.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build dist
work="$(mktemp -d "$PWD/.build/dmg.XXXXXX")"
trap 'rm -rf "$work"' EXIT
root="$work/image"
app="$root/AgentGitManager.app"
label=io.agentgitmanager.desktop
arch="$(uname -m)"
mkdir -p "$root"
if [[ ! -f .deps/openssl-stage/var/empty/agm/lib/libcrypto.a || ! -f .deps/lib/libagmtransport.a ]]; then
  bash Scripts/bootstrap.sh
fi

if [[ -n "${DISTRIBUTION_APP:-}" ]]; then
  sourceApp="$DISTRIBUTION_APP"
  authority='Developer ID Application:'
  kind=pre-notarization
  timestamp=--timestamp
else
  derived="$PWD/.build/dmg-derived"
  xcodebuild -project AgentGitManager.xcodeproj -scheme AgentGitManager -configuration Release \
    -destination "platform=macOS,arch=$arch" -derivedDataPath "$derived" \
    CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO build
  sourceApp="$derived/Build/Products/Release/AgentGitManager.app"
  authority='Apple Development:'
  kind=local
  timestamp=--timestamp=none
fi

codesign --verify --strict "$sourceApp"
codesign -dvv "$sourceApp" 2>&1 | grep "^Authority=$authority" >/dev/null || {
  echo "Expected a $authority signature." >&2
  exit 1
}
codesign -d --extract-certificates="$work/cert" "$sourceApp" 2>/dev/null
identity="$(shasum -a 1 "$work/cert0" | awk '{print $1}')"
codesign -d --entitlements - --xml "$sourceApp" > "$work/permissions.plist" 2>/dev/null
group="$(plutil -extract keychain-access-groups.0 raw "$work/permissions.plist")"
[[ "$group" == *".$label" ]]
[[ "$(plutil -extract CFBundleIdentifier raw "$sourceApp/Contents/Info.plist")" == "$label" ]]
[[ "$(/usr/libexec/PlistBuddy -c "Print :com.apple.security.get-task-allow" "$work/permissions.plist" 2>/dev/null || true)" != true ]]
version="$(plutil -extract CFBundleShortVersionString raw "$sourceApp/Contents/Info.plist")"
[[ "$version" =~ ^[0-9]+(\.[0-9]+)*$ ]]
name="AgentGitManager-$version-$arch-$kind.dmg"

ditto "$sourceApp" "$app"
ln -s /Applications "$root/Applications"
helpers="$app/Contents/Helpers"
agents="$app/Contents/Library/LaunchAgents"
licenses="$app/Contents/Resources/Licenses"
mkdir -p "$helpers" "$agents" "$licenses"
install -m 644 "App/$label.plist" "$agents/"
plutil -lint "$agents/$label.plist"
# Keep the original manifest for unregistering the development/0.1.0 job.
if [[ "$kind" == pre-notarization ]]; then
  cp "$agents/$label.plist" "$agents/$label.agent.plist"
  plutil -replace Label -string "$label.agent" "$agents/$label.agent.plist"
fi
install -m 644 .deps/git/COPYING "$licenses/libgit2.txt"
install -m 644 .deps/git/AUTHORS "$licenses/libgit2-authors.txt"
install -m 644 .deps/ssh/COPYING "$licenses/libssh2.txt"
install -m 644 .deps/crypto-portable/LICENSE.txt "$licenses/OpenSSL.txt"
install -m 644 .deps/git/deps/llhttp/LICENSE-MIT "$licenses/llhttp.txt"
install -m 644 .deps/git/deps/zlib/LICENSE "$licenses/zlib.txt"
install -m 644 .deps/git/deps/pcre2/LICENCE.md "$licenses/pcre2.md"

# Strip build-time debug maps from the staged copies before signing.
/usr/bin/strip -S -x "$app/Contents/MacOS/AgentGitManager"
for tool in agm agm-mcp; do
  swift build -c release --product "$tool"
  bin="$(swift build -c release --show-bin-path)"
  install -m 755 "$bin/$tool" "$helpers/$tool"
  /usr/bin/strip -S -x "$helpers/$tool"
  codesign --force --options runtime "$timestamp" --sign "$identity" "$helpers/$tool"
done
for binary in "$app/Contents/MacOS/AgentGitManager" "$helpers/agm" "$helpers/agm-mcp"; do
  lipo -verify_arch "$arch" "$binary"
  if LC_ALL=C grep -aFq "$HOME/" "$binary"; then
    echo "Local path found in $(basename "$binary"). Rebuild dependencies and clean the Release build." >&2
    exit 1
  fi
done
codesign --force --options runtime "$timestamp" --sign "$identity" \
  --entitlements "$work/permissions.plist" --generate-entitlement-der "$app"
codesign --verify --deep --strict "$app"
hdiutil create -format UDZO -fs HFS+ -volname AgentGitManager -srcfolder "$root" "$work/$name"
codesign --sign "$identity" "$timestamp" "$work/$name"
codesign --verify "$work/$name"
hdiutil verify "$work/$name"
mv "$work/$name" "dist/$name"
(cd dist && shasum -a 256 "$name" > "$name.sha256")
echo "Created dist/$name ($kind, NOT for public distribution)"
