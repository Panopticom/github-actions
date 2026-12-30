#!/usr/bin/env bash
# project-setting.sh <project.godot> <section> <key> <value>
#
# Sets one setting in a Godot project file, in place: replaces `key=...` in `[section]`, or adds it
# at the end of the section, or adds the section. <value> is written as is, so quote strings
# yourself: project-setting.sh project.godot application config/version '"1.2.0"'.
set -euo pipefail

[ $# -eq 4 ] || { echo "usage: project-setting.sh <project.godot> <section> <key> <value>" >&2; exit 2; }
file=$1 section=$2 key=$3 value=$4
[ -f "$file" ] || { echo "project-setting: no $file" >&2; exit 1; }

tmp=$(mktemp)
# shellcheck disable=SC2016 # an awk program: $0 is awk's
awk -v header="[$section]" -v key="$key" -v line="$key=$value" '
  { cr = sub(/\r$/, "") ? "\r" : cr }
  /^\[/ {
    if (in_sec && !done) { print line cr; done = 1 }
    in_sec = ($0 == header)
  }
  in_sec && index($0, key "=") == 1 { if (!done) print line cr; done = 1; next }
  { print $0 cr }
  END {
    if (!done) {
      if (!in_sec) { print "" cr; print header cr; print "" cr }
      print line cr
    }
  }' "$file" >"$tmp"
cat "$tmp" >"$file"
rm -f "$tmp"
