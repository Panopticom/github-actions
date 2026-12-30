#!/usr/bin/env bash
# transmot-push.sh <platform>=<folder>...
#
# The last step of both publishing actions (publish/, godot-publish/): `transmot push` of these builds,
# with the tag's message as the release's notes. Needs transmot on PATH. Settings:
#
#   TM_VERSION    the version players see
#   TM_CONFIG     the game's transmot.toml (default: transmot.toml)
#   TM_TARGET     optional: publish there instead of to the target in it
#   TM_BRANCH     optional: a branch other than stable
#   TM_BUILD      optional: the build number, instead of the next one
#   TM_NOTES      optional: the notes, instead of the tag's message
#   TM_KEY        the channel's release key, or
#   TM_KEY_FILE   its path
#   TM_URL        optional: the channel's address, for the launcher-link output
set -euo pipefail

die() { echo "::error::$*" >&2; exit 1; }
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)

[ $# -gt 0 ] || die "there are no builds to publish"
command -v transmot >/dev/null || die "transmot isn't on this runner's PATH (https://github.com/Panopticom/transmot)"
config=${TM_CONFIG:-transmot.toml}
[ -f "$config" ] || die "there's no $config: it says what the channel is and where it goes (https://github.com/Panopticom/games-underground/blob/main/docs/publishing.md)"

args=(push --config "$config" --label "${TM_VERSION:?}")
for build in "$@"; do args+=(--content "$build"); done
[ -z "${TM_TARGET:-}" ] || args+=(--target "$TM_TARGET")
[ -z "${TM_BRANCH:-}" ] || args+=(--branch "$TM_BRANCH")
[ -z "${TM_BUILD:-}" ] || args+=(--build "$TM_BUILD")
if [ -n "${TM_KEY:-}" ]; then
  export TRANSMOT_KEY=$TM_KEY # kept off the command line, and off the disk
elif [ -n "${TM_KEY_FILE:-}" ]; then
  args+=(--key "$TM_KEY_FILE")
else
  die "set the key (a secret) or key-file input"
fi

notes_file=$(mktemp)
trap 'rm -f "$notes_file"' EXIT
if [ -n "${TM_NOTES:-}" ]; then
  printf '%s\n' "$TM_NOTES" >"$notes_file"
elif [ "${GITHUB_REF_TYPE:-}" = tag ]; then
  bash "$here/tag-notes.sh" "$GITHUB_REF_NAME" >"$notes_file"
fi
if [ -s "$notes_file" ]; then
  echo "Release notes:"
  sed 's/^/  | /' "$notes_file"
  args+=(--notes-file "$notes_file")
else
  echo "No release notes (annotate the tag, git tag -a v1.2.0 -m '...', or set the notes input)."
fi

transmot "${args[@]}"

url=${TM_URL:-}
url=${url%/}
# The collection's page, which opens the game in players' launchers.
[ -z "$url" ] || echo "launcher-link=${url%/*}/open.html#${url##*/}" >>"${GITHUB_OUTPUT:-/dev/null}"
