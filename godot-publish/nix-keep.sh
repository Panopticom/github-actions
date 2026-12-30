#!/usr/bin/env bash
# nix-keep.sh <name> <key> <nix build arguments...>
#
# `nix build`, printing the output's path. With a folder to keep things in (GU_CACHE_DIR), a link
# there also protects the output from Nix's garbage collection, and the next run with the same
# name and key takes it from the link without asking Nix. The key must name everything the output
# depends on; leave it empty if that isn't known (a nixpkgs branch, say), and Nix is always asked.
#
# Needs only coreutils and nix: NixOS's runner has no more until the action's first step is done.
set -euo pipefail

name=$1 key=$2
shift 2
if [ -z "${GU_CACHE_DIR:-}" ]; then
  exec nix build --no-link --print-out-paths "$@"
fi

roots="$GU_CACHE_DIR/nix"
mkdir -p "$roots"
# Links nobody used for two months: let Nix collect what they hold.
now=$(date +%s)
for link in "$roots"/*; do
  [ -L "$link" ] || continue
  [ $((now - $(stat -c %Y "$link"))) -lt $((60 * 24 * 3600)) ] || rm -f "$link"
done

link="$roots/$name"
if [ -n "$key" ]; then
  key=$(printf '%s' "$key" | sha256sum)
  link="$link-${key:0:16}"
  if [ -e "$link" ]; then # its target is still in the store
    touch -h "$link"
    readlink "$link"
    exit 0
  fi
fi
nix build --out-link "$link" --print-out-paths "$@"
