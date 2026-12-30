#!/usr/bin/env bash
# cache-dir.sh [folder]
#
# Prints the folder the Godot action keeps things in between runs, or nothing if there's none: the
# one given (the action's cache-dir input), else the runner service's CacheDirectory=, which
# systemd names in CACHE_DIRECTORY. "none" turns it off. Needs only coreutils.
set -euo pipefail

dir=${1:-${CACHE_DIRECTORY:-}}
dir=${dir%%:*} # systemd lists several with colons
[ -n "$dir" ] && [ "$dir" != none ] || exit 0
if mkdir -p "$dir/gu-godot" 2>/dev/null && [ -w "$dir/gu-godot" ]; then
  echo "$dir/gu-godot"
else
  echo "::warning::can't write to $dir, so nothing is kept between runs" >&2
fi
