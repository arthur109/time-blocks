#!/bin/zsh
# Builds, signs and publishes a version. Installed copies update to it by themselves.
#   ./release.sh 1.2
set -euo pipefail
cd "${0:A:h}"

version=${1:?"Which version? For example: ./release.sh 1.2"}
key="$HOME/Library/Application Support/Time Blocks/update-signing-key"
app="build/Build/Products/Release/Time Blocks.app"
out="build/release"

sed -i '' "s/MARKETING_VERSION: .*/MARKETING_VERSION: \"$version\"/" project.yml
mkdir -p build
xcodegen generate --quiet
xcodebuild -project TimeBlocks.xcodeproj -scheme TimeBlocks -configuration Release \
  -destination 'generic/platform=macOS' -derivedDataPath build DEPLOYMENT_POSTPROCESSING=YES build > build/release.log 2>&1 \
  || { grep 'error:' build/release.log; exit 1 }

rm -rf "$out" && mkdir -p "$out"

# With a Developer ID certificate the app opens on any Mac without a warning.
identity=$(security find-identity -v -p codesigning | sed -n 's/.*"\(Developer ID Application: .*\)"/\1/p' | head -1)
if [[ -n "$identity" ]]; then
  # What is inside comes first, as the app's signature covers it.
  codesign --force --options runtime --timestamp --identifier com.arthur109.timeblocks.command \
    --sign "$identity" "$app/Contents/Helpers/timeblocks"
  codesign --force --options runtime --timestamp --sign "$identity" "$app"
  ditto -c -k --keepParent "$app" "$out/notarize.zip"
  xcrun notarytool submit "$out/notarize.zip" --keychain-profile time-blocks --wait
  xcrun stapler staple "$app"
  rm "$out/notarize.zip"
fi
codesign --verify --strict "$app"

ditto -c -k --keepParent "$app" "$out/Time-Blocks.zip"
swift Tools/sign.swift manifest "$key" "$version" "$out/Time-Blocks.zip" > "$out/update.json"

Tools/dmg/make.sh "$app" "$out/Time-Blocks.dmg"
if [[ -n "$identity" ]]; then
  codesign --timestamp --sign "$identity" "$out/Time-Blocks.dmg"
  xcrun notarytool submit "$out/Time-Blocks.dmg" --keychain-profile time-blocks --wait
  xcrun stapler staple "$out/Time-Blocks.dmg"
fi

[[ "${DRY_RUN:-}" == 1 ]] && exit

git add -A
git diff --cached --quiet || git commit -m "Version $version" \
  -m "Co-Authored-By: Claude Opus 5.6 <noreply@anthropic.com>"
git push origin HEAD
gh release create "v$version" "$out/Time-Blocks.dmg" "$out/Time-Blocks.zip" "$out/update.json" \
  --repo arthur109/time-blocks --target "$(git rev-parse HEAD)" --title "$version" --notes ""
