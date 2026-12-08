#!/usr/bin/env bash
#
# Regenerate sources.json from Meta's Muse Code release feed.
#
# This reads the same feed as the launcher that Meta's install.sh installs
# (https://api.meta.ai/muse-launcher.sh). Meta publishes no signature for the
# Linux binaries: no PGP key, no detached signature and no signed index. The
# feed is two JSON documents, and the trust chain is:
#
#   TLS to api.meta.ai              ->  the version on the stable channel
#   TLS to lookaside.facebook.com   ->  that release's manifest, with a sha256
#                                       and a size for each binary
#   TLS to lookaside.facebook.com   ->  the binary
#
# which is weaker than claude-desktop's chain to a pinned PGP key. What this
# script adds is a cross-check rather than a signature:
#
#   * the manifest and binary URLs must be exactly the ones expected for the
#     version that the channel names;
#   * the manifest must describe that same version;
#   * each binary is downloaded here, and its sha256 and size must match the
#     manifest. A manifest and a download that disagree fail here, not in Nix.
#
# Only then is the hash written down, as the SRI form Nix checks at build time.
# A compromise of Meta's own publishing pipeline is out of reach of any of
# this.
#
set -euo pipefail

readonly CHANNEL="muse-stable"
readonly CHANNEL_URL="https://api.meta.ai/muse-code/channels/$CHANNEL"
readonly DOWNLOAD_URL="https://lookaside.facebook.com/lookaside/muse/download/"

# Manifest key -> Nix system -> file name in the download URL. Meta's own
# names, not ours: x86_64 is "x86".
readonly PLATFORMS=("x86_linux:x86_64-linux:muse-x86-linux" "aarch64_linux:aarch64-linux:muse-aarch64-linux")

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
readonly ROOT
readonly SOURCES_JSON="$ROOT/sources.json"

log() { printf '\033[0;32m==>\033[0m %s\n' "$*" >&2; }
die() { printf '\033[0;31merror:\033[0m %s\n' "$*" >&2; exit 1; }

require_tools() {
  local missing=()
  for tool in curl jq nix sha256sum; do
    command -v "$tool" >/dev/null 2>&1 || missing+=("$tool")
  done
  [ ${#missing[@]} -eq 0 ] || die "missing required tools: ${missing[*]} (try: nix develop)"
}

# https only, redirects included. A stalled transfer is retried; a slow one is
# left alone, because the binaries are over 400 MB each.
fetch() {
  curl --fail --silent --show-error --location --max-redirs 3 \
    --proto '=https' --proto-redir '=https' \
    --connect-timeout 30 --speed-limit 1024 --speed-time 60 \
    --retry 3 --retry-delay 2 "$@"
}

main() {
  local check_only=false force=false
  while [ $# -gt 0 ]; do
    case "$1" in
      --check) check_only=true; shift ;;
      --force) force=true; shift ;;
      --help)
        cat <<'USAGE'
Usage: scripts/update.sh [--check] [--force]

Rewrites sources.json from Meta's Muse Code release feed, after downloading
each binary to confirm it matches the sha256 and size the manifest gives.

  --check   Report whether an update is available and exit non-zero if one
            is, without downloading or writing anything.
  --force   Download, verify and rewrite sources.json even when the pinned
            version is already the newest one, so that its contents can be
            compared against the feed.
USAGE
        exit 0 ;;
      *) die "unknown argument: $1" ;;
    esac
  done

  require_tools

  local workdir
  workdir="$(mktemp -d)"
  # Expanded now, not at trap time: $workdir is a local that is out of scope
  # by the time the EXIT trap runs.
  # shellcheck disable=SC2064
  trap "rm -rf '$workdir'" EXIT

  local channel release manifest_url latest_version latest_build
  log "fetching $CHANNEL_URL"
  channel="$(fetch "$CHANNEL_URL")"

  [ "$(jq -r '.channel' <<<"$channel")" = "$CHANNEL" ] ||
    die "the channel document is not for $CHANNEL"
  release="$(jq -er '.version | strings' <<<"$channel")" || die "channel has no version"
  manifest_url="$(jq -er '.manifest_url | strings' <<<"$channel")" || die "channel has no manifest_url"

  # The pattern Meta's launcher accepts: 1.4.28-R10562.1.
  [[ "$release" =~ ^([0-9]+\.[0-9]+\.[0-9]+)-(R[0-9]+(\.[0-9]+)?)$ ]] ||
    die "version '$release' is not <major.minor.patch>-R<build>"
  latest_version="${BASH_REMATCH[1]}"
  latest_build="${BASH_REMATCH[2]}"

  local url_base="$DOWNLOAD_URL?channel=muse&version=$release&file="
  [ "$manifest_url" = "${url_base}manifest.json" ] ||
    die "unexpected manifest url: $manifest_url"

  local current_version current_build
  current_version="$(jq -r '.version' "$SOURCES_JSON" 2>/dev/null || echo none)"
  current_build="$(jq -r '.build' "$SOURCES_JSON" 2>/dev/null || echo none)"
  log "current: $current_version ($current_build), latest: $latest_version ($latest_build)"

  if [ "$current_version" = "$latest_version" ] && [ "$current_build" = "$latest_build" ] && [ "$force" = false ]; then
    log "already up to date"
    exit 0
  fi

  if [ "$check_only" = true ]; then
    log "update available: $current_version ($current_build) -> $latest_version ($latest_build)"
    exit 1
  fi

  local manifest
  log "fetching $manifest_url"
  manifest="$(fetch "$manifest_url")"
  [ "$(jq -r '.version' <<<"$manifest")" = "$release" ] ||
    die "the manifest does not describe $release"
  [ "$(jq -r '.checksum_algorithm' <<<"$manifest")" = sha256 ] ||
    die "the manifest does not use sha256"

  local json entry key system file url sha256 size actual actual_size sri
  json="$(jq -n --arg version "$latest_version" --arg build "$latest_build" \
    '{version: $version, build: $build, sources: {}}')"

  # Both architectures come from the one manifest, so a release that is only
  # half published fails here and is not pinned.
  for entry in "${PLATFORMS[@]}"; do
    IFS=: read -r key system file <<<"$entry"

    url="$(jq -er --arg key "$key" '.artifacts[$key].url | strings' <<<"$manifest")" ||
      die "$key: manifest has no url"
    sha256="$(jq -er --arg key "$key" '.artifacts[$key].checksum | strings' <<<"$manifest")" ||
      die "$key: manifest has no checksum"
    size="$(jq -er --arg key "$key" '.artifacts[$key].size | numbers' <<<"$manifest")" ||
      die "$key: manifest has no size"

    # The whole string, not the host alone, so that a manifest cannot name one
    # release and link another.
    [ "$url" = "$url_base$file" ] || die "$key: unexpected url: $url"
    [[ "$sha256" =~ ^[0-9a-f]{64}$ ]] || die "$key: checksum is not 64 lowercase hex digits"

    log "downloading $url"
    fetch --output "$workdir/$file" "$url"

    actual="$(sha256sum "$workdir/$file" | cut -d' ' -f1)"
    [ "$actual" = "$sha256" ] ||
      die "$system: the binary hashes to $actual but the manifest says $sha256"
    actual_size="$(stat -c %s "$workdir/$file")"
    [ "$actual_size" = "$size" ] ||
      die "$system: the binary is $actual_size bytes but the manifest says $size"
    log "$system: sha256 and size match the manifest"

    sri="$(nix hash convert --hash-algo sha256 --to sri "$actual")"
    json="$(jq \
      --arg system "$system" \
      --arg url "$url" \
      --arg hash "$sri" \
      --argjson size "$size" \
      '.sources[$system] = {url: $url, hash: $hash, size: $size}' \
      <<<"$json")"
    rm -f "$workdir/$file"
  done

  printf '%s\n' "$json" >"$SOURCES_JSON"
  log "wrote $SOURCES_JSON at $latest_version ($latest_build)"
}

main "$@"
