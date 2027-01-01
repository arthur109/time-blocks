#!/bin/zsh
# Publishes a commit from a clean copy of it. Tools/pre-push runs this, see there.
set -euo pipefail
checkout=$PWD
cd "${0:A:h}"
PATH+=:/opt/homebrew/bin:/usr/local/bin

commit=$1 remote=$2
repo=arthur109/time-blocks
trap 'print -u2 "\nNOT PUBLISHED. Nothing has changed for anyone. Fix the problem above and push again."' ZERR

latest=$(gh release view --repo $repo --json tagName --jq .tagName)
latest=${latest#v}

# A push that broke off after publishing only has to finish.
if [[ "$(gh api "repos/$repo/commits/v$latest" --jq .sha)" == "$commit" ]]; then
  print "This commit is already out as $latest."
  exit
fi

# The version in project.yml if it is a new one, and otherwise the next one.
version=$(sed -n 's/.*MARKETING_VERSION: "\(.*\)"/\1/p' project.yml)
if [[ "$(printf '%s\n' "$latest" "$version" | sort -V | tail -1)" == "$latest" ]]; then
  version=${latest%.*}.$((${latest##*.} + 1))
fi

print "Building, signing and notarizing $version. This takes a few minutes."
DRY_RUN=1 ./release.sh "$version"

# release.sh also builds without a certificate, but that must not reach anyone by itself.
app="build/Build/Products/Release/Time Blocks.app"
[[ "$(defaults read "$PWD/$app/Contents/Info" CFBundleShortVersionString)" == "$version" ]]
if ! xcrun stapler validate -q "$app" || ! xcrun stapler validate -q build/release/Time-Blocks.dmg; then
  print -u2 "The app isn't signed and notarized."
  false
fi

if [[ "${DRY_RUN:-}" == 1 ]]; then
  print "\n$version is ready, but this was a dry run, so it was not published."
  exit
fi

# Someone who stopped the push doesn't expect a release from it any more.
kill -0 "$PUSH_PID"

# The release needs the commit to be on GitHub, and the push itself comes after this.
git -C "$checkout" push --quiet --no-verify "$remote" "${commit}:refs/tags/v$version"
gh release create "v$version" build/release/{Time-Blocks.dmg,Time-Blocks.zip,update.json} \
  --repo $repo --verify-tag --title "$version" --notes "" || {
  git -C "$checkout" push --quiet --no-verify "$remote" --delete "v$version"
  false
}
trap - ZERR
print "\nPublished $version."

# Local builds with an older number would replace themselves with this release.
current=$(sed -n 's/.*MARKETING_VERSION: "\(.*\)"/\1/p' "$checkout/project.yml") || exit 0
if [[ "$current" != "$version" && "$(printf '%s\n' "$current" "$version" | sort -V | tail -1)" == "$version" ]]; then
  sed -i '' -E "s/(MARKETING_VERSION: )\"$current\"/\1\"$version\"/" "$checkout/project.yml" || true
  print "project.yml now says $version, to go with your next commit."
fi
