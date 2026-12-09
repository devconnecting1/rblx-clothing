#!/usr/bin/env bash
# Download a zipped binary from a GitHub release, unpack it and add it to PATH.
#
# Usage: install-release.sh <owner/repo> <tag> <asset-glob> [<asset-glob> ...]
# The first asset glob that matches wins (lets us tolerate renamed release assets).
# Needs GH_TOKEN in the environment (gh CLI is preinstalled on GitHub runners).
set -euo pipefail

repo="$1"
tag="$2"
shift 2

dest="${RUNNER_TEMP:-/tmp}/tools/${repo//\//_}-${tag}"
mkdir -p "$dest"

for pattern in "$@"; do
  if gh release download "$tag" --repo "$repo" --pattern "$pattern" --dir "$dest" --clobber 2>/dev/null; then
    echo "Downloaded $repo@$tag asset matching '$pattern'"
    found=1
    break
  fi
done

if [ -z "${found:-}" ]; then
  echo "::error::No asset of $repo@$tag matched any of: $*"
  gh release view "$tag" --repo "$repo" --json assets --jq '.assets[].name' || true
  exit 1
fi

for archive in "$dest"/*.zip; do
  unzip -q -o "$archive" -d "$dest"
done
find "$dest" -type f ! -name '*.zip' -exec chmod +x {} +

echo "$dest" >> "${GITHUB_PATH:?GITHUB_PATH is not set}"
echo "Installed into $dest"
