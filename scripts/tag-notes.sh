#!/usr/bin/env bash
# tag-notes.sh <tag> [<repo-dir>]
#
# Prints the message of an annotated git tag (`git tag -a v1.2.0 -m "..."`), for a release's
# notes; prints nothing for a lightweight tag or one without a message. A signed tag's signature
# is left out.
#
# CI checkouts often have the tag only as a pointer to the commit, without the tag object that
# holds the message (actions/checkout does this), so it fetches the tag from origin if needed.
set -euo pipefail

[ $# -ge 1 ] && [ $# -le 2 ] || { echo "usage: tag-notes.sh <tag> [<repo-dir>]" >&2; exit 2; }
tag=${1#refs/tags/}
cd "${2:-.}"

type=$(git cat-file -t "refs/tags/$tag" 2>/dev/null || true)
if [ "$type" != tag ]; then
  git fetch --quiet --no-tags origin "+refs/tags/$tag:refs/tags/$tag" 2>/dev/null ||
    echo "tag-notes: couldn't fetch tag $tag from origin" >&2
  type=$(git cat-file -t "refs/tags/$tag" 2>/dev/null || true)
fi
[ "$type" = tag ] || exit 0

# The message as it was written: git's `contents:subject` would join a first paragraph of several
# lines, such as a list, into one.
git for-each-ref --format='%(contents)' "refs/tags/$tag" |
  sed -E -e 's/[[:space:]]*$//' -e '/^-----BEGIN (PGP SIGNATURE|PGP MESSAGE|SSH SIGNATURE|SIGNED MESSAGE)-----$/,$d' |
  awk 'NF { for (; blank > 0; blank--) print ""; print; started = 1; next } started { blank++ }'
