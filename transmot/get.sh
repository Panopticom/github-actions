#!/usr/bin/env bash
# The transmot action's step (action.yml): downloads one version of transmot from its channel, and puts it on
# the PATH. The manifest is checked against the hash in the workflow, and each file against the manifest.
#
#   TOOL_URL       the channel's address
#   TOOL_MANIFEST  the SHA-256 of the manifest for linux-x86_64
set -euo pipefail

die() { echo "::error::$*" >&2; exit 1; }

: "${TOOL_URL:?}" "${TOOL_MANIFEST:?}" "${RUNNER_TEMP:?}" "${GITHUB_PATH:?}"
url=${TOOL_URL%/}
[[ $TOOL_MANIFEST =~ ^[0-9a-f]{64}$ ]] || die "manifest should be a SHA-256: 64 small hex digits"
[ "$(uname -s)-$(uname -m)" = Linux-x86_64 ] || die "this action runs on Linux x86_64 runners only"
for t in curl jq zstd sha256sum; do command -v "$t" >/dev/null || die "the runner has no $t"; done

work=$(mktemp -d "$RUNNER_TEMP/transmot.XXXXXX")
dir="$work/bin"
mkdir "$dir"

# fetch <path> <sha256> <file>
fetch() {
  local status
  status=$(curl -sSL --retry 3 --max-time 600 -D "$work/headers" -o "$3" -w '%{http_code}' "$url/$1") || die "can't download $url/$1"
  if [ "$status" != 200 ]; then
    ! grep -qi '^cf-mitigated: challenge' "$work/headers" || die "$url is behind a Cloudflare check for bots, which stops this runner"
    [ "$status" != 404 ] || die "$url doesn't have this version of transmot any more. The hash of a newer one goes into the workflow's manifest"
    die "$url/$1 answered $status"
  fi
  echo "$2  $3" | sha256sum -c --quiet - >/dev/null 2>&1 || die "$url/$1 isn't the file it should be"
}

fetch "docs/sha256/$TOOL_MANIFEST.json" "$TOOL_MANIFEST" "$work/manifest.json"
platform=$(jq -r .platform "$work/manifest.json")
[ "$platform" = linux-x86_64 ] || die "that manifest is of the version for $platform, not linux-x86_64"

while IFS=$'\t' read -r path kind sha object compressed; do
  [ "$kind" = file ] || die "$path is a $kind, which this action doesn't know"
  [[ $path != /* && "/$path/" != */../* && $path != *\\* ]] || die "$path isn't a path for a file"
  mkdir -p "$(dirname "$dir/$path")"
  fetch "objects/sha256/$object" "$object" "$work/object"
  if [ "$compressed" = true ]; then
    zstd -d -q -f -o "$dir/$path" "$work/object" || die "can't unpack $path"
  else
    mv "$work/object" "$dir/$path"
  fi
  echo "$sha  $dir/$path" | sha256sum -c --quiet - >/dev/null 2>&1 || die "$path didn't unpack to the file it should be"
done < <(jq -r '.files[] | [.path, .kind // "file", .sha256 // "-", .zstd.sha256 // .sha256 // "-", .zstd != null] | @tsv' "$work/manifest.json")

program=$(jq -r 'first(.launch[] | select(.default == true)).path' "$work/manifest.json")
[ -f "$dir/$program" ] && [ "$(basename "$program")" = transmot ] || die "that manifest isn't one of transmot's"
chmod +x "$dir/$program"
dirname "$dir/$program" >>"$GITHUB_PATH"
echo "transmot $(jq -r .label "$work/manifest.json")"
