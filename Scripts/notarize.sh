#!/bin/bash
# Submit only an explicitly selected Developer ID image to Apple's notary service.
set -euo pipefail
cd "$(dirname "$0")/.."
image="${1:?Pass dist/AgentGitManager-VERSION-ARCH-pre-notarization.dmg}"
[[ "$(basename "$image")" =~ ^AgentGitManager-[0-9]+\.[0-9]+\.[0-9]+-(arm64|x86_64)-pre-notarization\.dmg$ ]] || {
  echo "Only a pre-notarization DMG can be submitted." >&2
  exit 1
}
: "${NOTARY_PROFILE:?Set the name of your notarytool Keychain profile}"
codesign -dvv "$image" 2>&1 | grep '^Authority=Developer ID Application:' >/dev/null
bash Scripts/check-dmg.sh "$image"
output="${image%-pre-notarization.dmg}.dmg"
[[ ! -e "$output" ]] || { echo "Release already exists: $output" >&2; exit 1; }
work="$(mktemp -d "$PWD/.build/notary.XXXXXX")"
trap 'rm -rf "$work"' EXIT
xcrun notarytool submit "$image" --keychain-profile "$NOTARY_PROFILE" --wait --output-format plist > "$work/result.plist"
plutil -p "$work/result.plist"
[[ "$(plutil -extract status raw "$work/result.plist")" == Accepted ]]
cp "$image" "$work/release.dmg"
xcrun stapler staple "$work/release.dmg"
xcrun stapler validate "$work/release.dmg"
spctl --assess --type open --context context:primary-signature --verbose=2 "$work/release.dmg"
bash Scripts/check-dmg.sh "$work/release.dmg"
mv "$work/release.dmg" "$output"
(cd "$(dirname "$output")" && shasum -a 256 "$(basename "$output")" > "$(basename "$output").sha256")
echo "Ready for release testing: $output"
