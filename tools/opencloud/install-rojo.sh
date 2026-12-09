#!/usr/bin/env bash
# Installs a pinned Rojo on a GitHub-hosted Linux runner and puts it on PATH.
#   ROJO_VERSION=7.7.1 bash tools/opencloud/install-rojo.sh
# 1. Downloads the official release zip from github.com/rojo-rbx/rojo (tries the known asset names).
# 2. Falls back to `cargo install rojo --locked` (slower, ~5 min) if no asset could be downloaded.
set -euo pipefail

VERSION="${ROJO_VERSION:?set ROJO_VERSION, e.g. 7.7.1}"
DEST="${RUNNER_TEMP:-/tmp}/rojo-${VERSION}"
mkdir -p "$DEST"

arch="$(uname -m)"
case "$arch" in
  x86_64 | amd64) arch_names=("x86_64") ;;
  aarch64 | arm64) arch_names=("aarch64") ;;
  *) arch_names=() ;;
esac

installed=false
for a in "${arch_names[@]}"; do
  for asset in "rojo-${VERSION}-linux-${a}.zip" "rojo-${VERSION}-linux.zip"; do
    url="https://github.com/rojo-rbx/rojo/releases/download/v${VERSION}/${asset}"
    echo "Trying ${url}"
    if curl -fsSL --retry 3 -o "${DEST}/rojo.zip" "$url"; then
      unzip -o -q "${DEST}/rojo.zip" -d "$DEST"
      found="$(find "$DEST" -maxdepth 2 -type f -name rojo | head -n 1)"
      if [ -n "$found" ]; then
        [ "$found" = "${DEST}/rojo" ] || cp "$found" "${DEST}/rojo"
        chmod +x "${DEST}/rojo"
        installed=true
        break 2
      fi
    fi
  done
done

if [ "$installed" != true ]; then
  echo "Release download failed; building Rojo ${VERSION} from crates.io (this takes a few minutes)..."
  cargo install rojo --locked --version "${VERSION}" --root "$DEST/cargo"
  mkdir -p "$DEST"
  cp "$DEST/cargo/bin/rojo" "$DEST/rojo"
fi

if [ -n "${GITHUB_PATH:-}" ]; then
  echo "$DEST" >> "$GITHUB_PATH"
fi
export PATH="$DEST:$PATH"
rojo --version
