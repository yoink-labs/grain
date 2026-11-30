#!/usr/bin/env bash
# Download the public RAW/DNG test fixtures listed in Fixtures/manifest.tsv
# into Fixtures/raw/ and verify each against its pinned sha256.
#
# Usage: scripts/fetch-fixtures.sh [filename ...]
#   With no arguments every manifest entry is fetched; otherwise only the
#   named entries. Files already present with the right sha256 are skipped.
#
# The RAW files are gitignored (Fixtures/raw/); only the manifest is tracked.
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
manifest="${repo_root}/Fixtures/manifest.tsv"
dest="${repo_root}/Fixtures/raw"
user_agent="fixture-fetch/1.0"

die() { echo "error: $*" >&2; exit 1; }

command -v curl >/dev/null || die "curl not found"
command -v shasum >/dev/null || die "shasum not found"
[[ -f "$manifest" ]] || die "manifest not found: $manifest"

mkdir -p "$dest"

sha256_of() { shasum -a 256 "$1" | awk '{print $1}'; }

wanted() {
  local name="$1"
  [[ ${#selected[@]} -eq 0 ]] && return 0
  local s
  for s in "${selected[@]}"; do [[ "$s" == "$name" ]] && return 0; done
  return 1
}

selected=("$@")
fetched=0 skipped=0 matched=0

# Columns: filename sha256 bytes url source license camera scene
while IFS=$'\t' read -r filename sha256 bytes url _source license _camera _scene; do
  [[ -z "$filename" || "$filename" == \#* || "$filename" == "filename" ]] && continue
  wanted "$filename" || continue
  matched=$((matched + 1))

  # Manifest values end up in paths/commands: keep them boring.
  [[ "$filename" =~ ^[A-Za-z0-9._-]+$ ]] || die "bad filename in manifest: $filename"
  [[ "$sha256" =~ ^[0-9a-f]{64}$ ]] || die "bad sha256 for $filename"
  [[ "$bytes" =~ ^[0-9]+$ ]] || die "bad byte count for $filename"
  [[ "$url" == https://* ]] || die "non-https url for $filename"

  out="${dest}/${filename}"
  if [[ -f "$out" ]]; then
    if [[ "$(sha256_of "$out")" == "$sha256" ]]; then
      echo "ok       ${filename} (already present)"
      skipped=$((skipped + 1))
      continue
    fi
    echo "stale    ${filename} (sha256 mismatch, re-downloading)"
  fi

  echo "fetch    ${filename} [${license}] <- ${url}"
  tmp="${out}.part"
  rm -f "$tmp"
  if ! curl -fL --retry 3 --retry-delay 2 --proto '=https' --proto-redir '=https' \
      -A "$user_agent" --silent --show-error -o "$tmp" "$url"; then
    rm -f "$tmp"
    die "download failed: ${filename} (${url})"
  fi

  actual_bytes="$(wc -c < "$tmp" | tr -d ' ')"
  actual_sha="$(sha256_of "$tmp")"
  if [[ "$actual_sha" != "$sha256" ]]; then
    rm -f "$tmp"
    die "SHA256 MISMATCH for ${filename}: expected ${sha256}, got ${actual_sha} (${actual_bytes} bytes, expected ${bytes})"
  fi
  [[ "$actual_bytes" == "$bytes" ]] || echo "warning: ${filename} is ${actual_bytes} bytes, manifest says ${bytes}" >&2

  mv -f "$tmp" "$out"
  echo "verified ${filename} (${actual_bytes} bytes)"
  fetched=$((fetched + 1))
done < "$manifest"

if [[ ${#selected[@]} -gt 0 && $matched -ne ${#selected[@]} ]]; then
  die "some requested fixtures are not in the manifest (${matched}/${#selected[@]} matched)"
fi

echo "done: ${fetched} downloaded, ${skipped} already present, in ${dest}"
