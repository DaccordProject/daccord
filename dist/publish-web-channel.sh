#!/usr/bin/env bash
# Publishes a web export to the rolling `web-latest` prerelease, which is what
# daccord.gg/chat/ serves: accordwebsite's image build downloads its
# daccord-web.zip. Both tagged releases (release.yml) and master-only web
# deploys (web-deploy.yml) publish here, so the website never falls back to an
# older client when it rebuilds for its own reasons.
#
# The release is a prerelease and never marked latest, so `/releases/latest`
# (the in-app updater, package manifests, the website's download links) keeps
# pointing at the newest versioned vX.Y.Z release.
#
# Usage: dist/publish-web-channel.sh <daccord-web.zip> <commit-sha>
# Needs GH_TOKEN with contents:write and GITHUB_REPOSITORY.
set -euo pipefail

zip="${1:?usage: publish-web-channel.sh <daccord-web.zip> <commit-sha>}"
sha="${2:?usage: publish-web-channel.sh <daccord-web.zip> <commit-sha>}"
repo="${GITHUB_REPOSITORY:?GITHUB_REPOSITORY must be set}"
tag="web-latest"

if [ "$(basename "$zip")" != "daccord-web.zip" ]; then
  echo "::error::expected an asset named daccord-web.zip, got $zip" >&2
  exit 1
fi
if ! [[ "$sha" =~ ^[0-9a-f]{40}$ ]]; then
  echo "::error::expected a full commit SHA, got $sha" >&2
  exit 1
fi

notes="Rolling build of the web client served at https://daccord.gg/chat/, built from ${sha}.

This is not a versioned release. Download the apps from the latest vX.Y.Z release."

if gh release view "$tag" --repo "$repo" >/dev/null 2>&1; then
  # Move the tag first so the release always names the commit its asset was
  # built from.
  gh api --method PATCH "repos/$repo/git/refs/tags/$tag" \
    -f sha="$sha" -F force=true >/dev/null
  gh release upload "$tag" "$zip" --repo "$repo" --clobber
  gh release edit "$tag" --repo "$repo" \
    --prerelease --latest=false --notes "$notes"
else
  gh release create "$tag" "$zip" --repo "$repo" --target "$sha" \
    --prerelease --latest=false \
    --title "Web client (rolling)" --notes "$notes"
fi
echo "Published daccord-web.zip from $sha to $tag."
