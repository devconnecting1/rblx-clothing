#!/usr/bin/env bash
# CI driver shared by .github/workflows/publish.yml and cloud-tests.yml.
#
# Environment:
#   ROBLOX_API_KEY, ROBLOX_UNIVERSE_ID, ROBLOX_PLACE_ID   credentials/IDs (missing -> skip with a notice)
#   VERSION_TYPE   Saved | Published
#   RUN_TESTS      "true" to run the cloud tests (default false)
#   PUBLISH_API    versions (default) | assets
#   PLACE_FILE     built place (default build/AtelierCatalog.rbxl)
#
# Flow:
#   Saved                 upload as Saved                          -> (tests on that version)
#   Published + tests     upload as Saved -> tests on that version -> upload as Published ONLY if tests passed
#   Published, no tests   upload as Published
set -euo pipefail

VERSION_TYPE="${VERSION_TYPE:?VERSION_TYPE must be Saved or Published}"
RUN_TESTS="${RUN_TESTS:-false}"
PUBLISH_API="${PUBLISH_API:-versions}"
PLACE_FILE="${PLACE_FILE:-build/AtelierCatalog.rbxl}"
TOOLS="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

summary() {
  if [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then printf '%s\n' "$*" >>"$GITHUB_STEP_SUMMARY"; fi
}

missing=()
[ -n "${ROBLOX_API_KEY:-}" ] || missing+=("secret ROBLOX_API_KEY")
[ -n "${ROBLOX_UNIVERSE_ID:-}" ] || missing+=("variable ROBLOX_UNIVERSE_ID")
[ -n "${ROBLOX_PLACE_ID:-}" ] || missing+=("variable ROBLOX_PLACE_ID")
if [ "${#missing[@]}" -gt 0 ]; then
  list="${missing[*]}"
  echo "::notice title=Roblox step skipped::Not configured yet: ${list}. Nothing was uploaded. See docs/CLOUD.md."
  summary "### Skipped: Roblox is not configured yet"
  summary ""
  summary "Missing: ${list}. The place was built (see the artifact) but **nothing was uploaded**. Follow docs/CLOUD.md, then run this workflow again."
  exit 0
fi
if [ ! -f "$PLACE_FILE" ]; then
  echo "::error::Place file not found: $PLACE_FILE"
  exit 1
fi

# Uploads the place; echoes nothing but sets $LAST_VERSION.
upload() {
  local type="$1" out
  out="$(mktemp)"
  GITHUB_OUTPUT="$out" node "$TOOLS/publish-place.mjs" "$PLACE_FILE" --type "$type" --api "$PUBLISH_API"
  LAST_VERSION="$(sed -n 's/^version_number=//p' "$out" | tail -n 1)"
  rm -f "$out"
  if [ -z "$LAST_VERSION" ]; then
    echo "::error::The upload did not report a version number."
    exit 1
  fi
}

# Runs the cloud tests against one place version. Returns non-zero if any of them failed.
run_tests() {
  local version="$1" rc=0
  node "$TOOLS/run-luau.mjs" "$TOOLS/tests/cloud-smoke.luau" --version "$version" \
    --title "Cloud smoke test (place version ${version})" || rc=1
  node "$TOOLS/run-luau.mjs" tests/run.luau --version "$version" --rewrite-repo-requires \
    --title "Unit tests executed in the Roblox engine (place version ${version})" || rc=1
  return "$rc"
}

if [ "$VERSION_TYPE" = "Published" ] && [ "$RUN_TESTS" = "true" ]; then
  echo "::group::Stage 1/2 - upload as Saved (not live) to test it"
  upload Saved
  saved_version="$LAST_VERSION"
  echo "::endgroup::"
  echo "::group::Cloud tests on place version ${saved_version}"
  if ! run_tests "$saved_version"; then
    echo "::endgroup::"
    summary "### Not published"
    summary "Cloud tests failed on saved version ${saved_version}, so the place was **not** published. Fix the failures and run again."
    exit 1
  fi
  echo "::endgroup::"
  echo "::group::Stage 2/2 - publish (live)"
  upload Published
  echo "::endgroup::"
  summary "### Result"
  summary "Tests passed on saved version ${saved_version}; published version **${LAST_VERSION}** (identical content) is live."
  exit 0
fi

upload "$VERSION_TYPE"
published_version="$LAST_VERSION"
if [ "$RUN_TESTS" = "true" ]; then
  echo "::group::Cloud tests on place version ${published_version}"
  run_tests "$published_version" || {
    echo "::endgroup::"
    exit 1
  }
  echo "::endgroup::"
fi
