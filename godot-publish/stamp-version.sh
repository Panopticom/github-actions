#!/usr/bin/env bash
# stamp-version.sh <project-dir> <semver>
#
# Writes a release's version into a Godot project before export, in CI only (nothing in the
# repository needs bumping):
#   project.godot       application/config/version = the full version, e.g. 1.2.0-beta.1. The
#                       game reads it with ProjectSettings.GetSetting("application/config/version").
#   export_presets.cfg  every Windows preset's application/file_version and product_version =
#                       1.2.0.0. Windows only takes four numbers, so pre-release and build
#                       suffixes are dropped there.
# For C#, also export VersionPrefix / VersionSuffix to the export step (version_env below
# prints them); a <Version> set in the project still wins.
set -euo pipefail

die() { echo "stamp-version: $*" >&2; exit 1; }

[ $# -eq 2 ] || die "usage: stamp-version.sh <project-dir> <semver>"
dir=$1 version=$2
semver='^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)(-[0-9A-Za-z.-]+)?(\+[0-9A-Za-z.-]+)?$'
[[ $version =~ $semver ]] || die "version '$version' is not semver, e.g. 1.2.3"
core="${BASH_REMATCH[1]}.${BASH_REMATCH[2]}.${BASH_REMATCH[3]}"
[ -f "$dir/project.godot" ] || die "$dir has no project.godot"

# Rewrites a file in place through awk, keeping its line endings.
rewrite() { # rewrite <file> <awk args...>
  local f=$1 tmp
  shift
  tmp=$(mktemp)
  awk "$@" "$f" >"$tmp"
  cat "$tmp" >"$f"
  rm -f "$tmp"
}

bash "$(dirname "${BASH_SOURCE[0]}")/project-setting.sh" "$dir/project.godot" application config/version "\"$version\""

presets="$dir/export_presets.cfg"
if [ -f "$presets" ]; then
  # Two passes: find the Windows presets' numbers, then set the versions in their options.
  # shellcheck disable=SC2016
  rewrite "$presets" -v v="$core.0" '
    function flush() {
      if (!opts) return
      if (!seen_f) print "application/file_version=\"" v "\"" cr
      if (!seen_p) print "application/product_version=\"" v "\"" cr
    }
    { cr = sub(/\r$/, "") ? "\r" : cr }
    NR == FNR {
      if ($0 ~ /^\[preset\.[0-9]+\]$/) { n = $0; gsub(/[^0-9]/, "", n) }
      if ($0 == "platform=\"Windows Desktop\"") win[n] = 1
      next
    }
    /^\[/ {
      flush()
      opts = 0; seen_f = 0; seen_p = 0
      if ($0 ~ /^\[preset\.[0-9]+\.options\]$/) { n = $0; gsub(/[^0-9]/, "", n); opts = (n in win) }
      print $0 cr
      next
    }
    opts && /^application\/file_version=/ { print "application/file_version=\"" v "\"" cr; seen_f = 1; next }
    opts && /^application\/product_version=/ { print "application/product_version=\"" v "\"" cr; seen_p = 1; next }
    { print $0 cr }
    END { flush() }' "$presets"
fi

# For the export step's environment: the .NET SDK builds the assembly version from these.
suffix=${version#"$core"}
suffix=${suffix#-}
suffix=${suffix%%+*}
echo "VersionPrefix=$core"
echo "VersionSuffix=$suffix"
