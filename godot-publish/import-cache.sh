#!/usr/bin/env bash
# import-cache.sh restore|restart|save <project-dir> <cache-dir> <godot-version>
#
# Keeps a project's imported assets (.godot/imported) between runs, so Godot only imports what
# changed. `restore`, before the import, puts them in place; `save`, after it, checks that Godot
# imported what was missing and marks them good for the next run.
#
# Godot itself doesn't notice every change here (new import settings, for one, are only seen through
# its editor cache), so this decides: an asset's imported files are kept only if the asset, its
# .import file and every file that one names are the same as when they were made. Another Godot
# version, project settings, addon or side file (.bin, .mtl) starts over, and so does a run that
# was cut off. `save` fails if Godot imported none of what was missing; `restart`
# then clears everything for a full import.
set -euo pipefail

[ $# -eq 4 ] || { echo "usage: import-cache.sh restore|restart|save <project-dir> <cache-dir> <godot-version>" >&2; exit 2; }
what=$1 cache=$3 godot=$4
note() { echo "godot-publish: $*" >&2; }
mkdir -p "$cache"
cache=$(cd "$cache" && pwd)
cd "$2"

# What imports may depend on besides the asset: not the version just stamped into project.godot.
common() {
  echo "godot $godot"
  grep -v '^config/version=' project.godot | sha256sum
  { find . -path ./.godot -prune -o -type f \( -path './addons/*' -o -name '*.bin' -o -name '*.mtl' \) -print0; } |
    sort -z | xargs -0r sha256sum
}

# One line for each imported asset: <start of its files' names in .godot/imported> <hash>. Those
# names are <asset>-<md5 of its path>, then an extension.
assets() {
  local f src start refs
  while IFS= read -r -d '' f; do
    src=${f%.import}
    [ -f "$src" ] || continue
    start=$(grep -oE '\.godot/imported/[^"]+-[0-9a-f]{32}' "$f" | head -n1 || true)
    [ -n "$start" ] || continue
    refs=$(grep -oE 'res://[^"]+' "$f" | grep -v '^res://\.godot/' | sort -u || true)
    printf '%s\t%s\n' "${start#.godot/imported/}" "$(
      {
        sha256sum <"$src"
        sha256sum <"$f"
        while IFS= read -r ref; do
          ref=${ref#res://}
          if [ -f "$ref" ]; then echo "$ref"; sha256sum <"$ref"; fi
        done <<<"$refs"
      } | sha256sum | cut -d' ' -f1
    )"
  done < <(find . -path ./.godot -prune -o -name '*.import' -type f -print0 | sort -z)
}

# awk: the start of an imported file's name, as `assets` prints it.
start_of='
  BEGIN { for (i = 0; i < 32; i++) md5 = md5 "[0-9a-f]" }
  function start(name) { return match(name, "-" md5 "\\.") ? substr(name, 1, RSTART + 32) : "" }
'

# Which assets of the list have no imported files, as lines of the list.
missing() {
  (cd "$cache/imported" && find . -type f ! -name '*.md5' -print) |
    awk -F'\t' "$start_of"'
      FILENAME == "-" { have[start(substr($0, 3))] = 1; next }
      !($1 in have)
    ' - "$cache/assets.new"
}

link() {
  mkdir -p .godot
  rm -rf .godot/imported
  ln -s "$cache/imported" .godot/imported
}

case $what in
  restore)
    common >"$cache/common.new"
    assets >"$cache/assets.new"
    if [ -f "$cache/assets" ] && cmp -s "$cache/common" "$cache/common.new" && [ -d "$cache/imported" ]; then
      # Drop the files of assets that changed or are gone.
      grep -Fxf "$cache/assets" "$cache/assets.new" | cut -f1 >"$cache/same" || true
      (cd "$cache/imported" && find . -type f -print) |
        awk "$start_of"'
          FILENAME != "-" { same[$0] = 1; next }
          !(start(substr($0, 3)) in same) { print substr($0, 3) }
        ' "$cache/same" - | tr '\n' '\0' | (cd "$cache/imported" && xargs -0r rm -f --)
      # Assets Godot couldn't import last time, and that are the same, aren't expected now either.
      touch "$cache/failed"
    else
      rm -rf "$cache/imported" "$cache/failed"
      mkdir -p "$cache/imported"
      touch "$cache/failed"
    fi
    # Only `save` makes these files good again.
    rm -f "$cache/assets" "$cache/common"
    missing | grep -vFxf "$cache/failed" >"$cache/missing" || true
    note "imported assets kept from the last run: $(($(wc -l <"$cache/assets.new") - $(wc -l <"$cache/missing"))) of $(wc -l <"$cache/assets.new")"
    link
    ;;
  restart)
    # The lists stay: Godot may have rewritten .import files of assets it couldn't import.
    rm -rf "$cache/imported" .godot
    mkdir -p "$cache/imported"
    cp "$cache/assets.new" "$cache/missing"
    link
    ;;
  save)
    # Godot can fail to import and still exit 0: then nothing that was missing is there.
    missing >"$cache/failed"
    if [ -s "$cache/missing" ] && [ "$(grep -cFxf "$cache/missing" "$cache/failed" || true)" -eq "$(wc -l <"$cache/missing")" ]; then
      exit 1
    fi
    mv "$cache/common.new" "$cache/common"
    mv "$cache/assets.new" "$cache/assets"
    ;;
  *) echo "import-cache.sh: restore, restart or save?" >&2; exit 2 ;;
esac
