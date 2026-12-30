#!/usr/bin/env bash
# The Godot publish action's main step (godot-publish/action.yml): gets Godot and its export templates,
# stamps the version, runs the tests, exports every preset and publishes the builds with
# transmot (scripts/transmot-push.sh). Linux x86_64 runners only. Settings come from the GU_* and TM_*
# variables that action.yml sets.
set -euo pipefail

die() { echo "::error::$*" >&2; exit 1; }
note() { echo "godot-publish: $*" >&2; }
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)

: "${GU_GODOT_VERSION:?}" "${GU_EXPORTS:?}" "${GU_INSTALL:?}" "${GU_DOTNET:?}"
project=${GU_PROJECT:-.}
[ -f "$project/project.godot" ] || die "no project.godot in '$project' (set the project input)"
[ "$(uname -s)-$(uname -m)" = Linux-x86_64 ] || die "this action runs on Linux x86_64 runners only"

# --- version ------------------------------------------------------------------------------------

version=${GU_VERSION:-}
if [ -z "$version" ]; then
  [ "${GITHUB_REF_TYPE:-}" = tag ] || die "not run from a tag: set the version input"
  version=$GITHUB_REF_NAME
fi
version=${version#v}
semver='^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)(-[0-9A-Za-z.-]+)?(\+[0-9A-Za-z.-]+)?$'
[[ $version =~ $semver ]] || die "version '$version' is not semver (tags look like v1.2.3 or v1.2.3-beta.1)"
branch=${GU_BRANCH:-}
if [ -z "$branch" ] && [ -n "${GU_PRERELEASE_BRANCH:-}" ] && [ -n "${BASH_REMATCH[4]}" ]; then
  branch=$GU_PRERELEASE_BRANCH
fi
echo "version=$version" >>"${GITHUB_OUTPUT:-/dev/null}"
# Found out now, not after an hour of exporting.
command -v transmot >/dev/null || die "transmot isn't on this runner's PATH (https://github.com/Panopticom/transmot)"
[ -f "${TM_CONFIG:=transmot.toml}" ] || die "there's no $TM_CONFIG: it says what the channel is and where it goes (https://github.com/Panopticom/games-underground/blob/main/docs/publishing.md)"
export TM_CONFIG
note "publishing $version${branch:+ to branch $branch}"

# What the channel's admins want cleared of what this runner keeps.
requests=${GU_CACHE_REQUESTS:-${TRANSMOT_CACHE_REQUESTS:-}}
if [ -n "${GU_CACHE_DIR:-}" ] && [ -d "$requests" ]; then
  transmot clear-caches --cache "$(dirname "$GU_CACHE_DIR")" --cache-requests "$requests" || note "warning: can't clear the caches"
fi

# --- a home for Godot, .NET and NuGet -----------------------------------------------------------

# Some self-hosted runners have no writable home directory, and Godot wants one.
if ! [ -d "${HOME:-}" ] || ! [ -w "${HOME:-}" ]; then
  export HOME="$RUNNER_TEMP/gu-home"
  mkdir -p "$HOME"
fi
# Godot looks for export templates under $XDG_DATA_HOME; keep them with the editor (and in the
# action's cache).
tools=${GU_TOOLS_DIR:-$RUNNER_TEMP/gu-godot}
export XDG_DATA_HOME="$tools/data" XDG_CONFIG_HOME="$RUNNER_TEMP/gu-godot-config" XDG_CACHE_HOME="$RUNNER_TEMP/gu-godot-cache"
mkdir -p "$XDG_DATA_HOME/godot/export_templates" "$XDG_CONFIG_HOME" "$XDG_CACHE_HOME"

# --- Godot ----------------------------------------------------------------------------------------

# "4.7.2" means the stable release; "4.8-beta2" names a pre-release.
release=$GU_GODOT_VERSION
[[ $release == *-* ]] || release="$release-stable"
[[ $release =~ ^[0-9]+\.[0-9]+(\.[0-9]+)*-[a-z0-9]+$ ]] || die "godot-version '$GU_GODOT_VERSION' should look like 4.7.2 or 4.8-beta2"
mono=''
[ "$GU_DOTNET" = true ] && mono=_mono

install_download() {
  local base="https://github.com/godotengine/godot-builds/releases/download/$release"
  # Godot_v4.7.2-stable_linux.x86_64.zip, or Godot_v4.7.2-stable_mono_linux_x86_64.zip for .NET.
  local editor="Godot_v${release}${mono}_linux.x86_64.zip"
  [ -z "$mono" ] || editor="Godot_v${release}_mono_linux_x86_64.zip"
  local templates="Godot_v${release}${mono}_export_templates.tpz"
  local dl="$tools/download"
  godot=$(find "$tools/editor" -maxdepth 2 -type f -name "Godot_v${release}${mono}_linux*x86_64" 2>/dev/null | head -n1 || true)
  if [ -n "$godot" ] && [ -n "$(ls -A "$XDG_DATA_HOME/godot/export_templates")" ]; then
    note "Godot $release${mono:+ (.NET)} from the cache"
    return
  fi
  note "downloading Godot $release${mono:+ (.NET)} and its export templates"
  rm -rf "$dl" "$tools/editor"
  mkdir -p "$dl" "$tools/editor"
  local f
  for f in SHA512-SUMS.txt "$editor" "$templates"; do
    curl -fsSL --retry 3 -o "$dl/$f" "$base/$f" || die "can't download $base/$f (is $release a Godot release?)"
  done
  # Checked against the release's own list of hashes, fetched from the same place over TLS.
  (cd "$dl" && grep -E " (\*)?($editor|$templates)\$" SHA512-SUMS.txt | sha512sum -c --quiet -) ||
    die "the Godot downloads don't match the release's SHA512-SUMS.txt"
  unzip -q "$dl/$editor" -d "$tools/editor"
  local t
  t=$(mktemp -d)
  unzip -q "$dl/$templates" -d "$t"
  local name
  name=$(tr -d '\r\n' <"$t/templates/version.txt")
  rm -rf "${XDG_DATA_HOME:?}/godot/export_templates/$name"
  mv "$t/templates" "$XDG_DATA_HOME/godot/export_templates/$name"
  rm -rf "$t" "$dl"
  godot=$(find "$tools/editor" -maxdepth 2 -type f -name "Godot_v${release}${mono}_linux*x86_64" | head -n1)
  [ -n "$godot" ] || die "no Godot executable in $editor"
  chmod +x "$godot"
}

install_nix() {
  [ -n "${GU_NIXPKGS:-}" ] || die "install: nix needs the nixpkgs input (a nixpkgs revision with this Godot)"
  local mm attr out templates
  # Nix would keep its cache under XDG_CACHE_HOME, set above, and stops at one that a self-hosted
  # runner only half deleted after an earlier job. So it gets a new one each time, deleted
  # when it's done or fails; one from a job that was killed goes here.
  rm -rf "$RUNNER_TEMP"/gu-nix-cache.* || true
  NIX_CACHE_HOME=$(mktemp -d "$RUNNER_TEMP/gu-nix-cache.XXXXXX")
  export NIX_CACHE_HOME
  trap 'rm -rf "$NIX_CACHE_HOME"' EXIT
  mm=$(echo "$GU_GODOT_VERSION" | cut -d. -f1,2 | tr . _)
  attr="godotPackages_$mm"
  # A nixpkgs revision never changes, so what was built from it can be kept (nix-keep.sh).
  local fixed=''
  [[ ! $GU_NIXPKGS =~ [/=][0-9a-f]{40}($|[?\&]) ]] || fixed=$GU_NIXPKGS
  keep() { # keep <name> <what the build depends on besides nixpkgs> <nix build arguments...>
    local name=$1 key=${fixed:+$fixed $2}
    shift 2
    bash "$here/nix-keep.sh" "$name" "$key" "$@"
  }
  if [ -n "$mono" ]; then
    # The .NET editor's wrapper pins one .NET version; the unwrapped editor uses the SDK on PATH.
    out=$(keep godot-mono "$attr" "$GU_NIXPKGS#$attr.godot-mono.unwrapped^out")
    templates=$(keep templates-mono "$attr" "$GU_NIXPKGS#$attr.export-templates-mono-bin")
    # Every SDK the dotnet-version input names, as one dotnet.
    local sdks='' v
    while IFS= read -r v; do
      v=$(echo "$v" | xargs)
      [ -n "$v" ] && sdks="$sdks d.sdk_${v%%.*}_0"
    done <<<"${GU_DOTNET_VERSION:-}"
    [ -n "$sdks" ] || die "install: nix with C# needs the dotnet-version input, e.g. 8.0.x"
    local dotnet
    dotnet=$(keep dotnet "$sdks" --impure --expr "
      let d = (builtins.getFlake \"$GU_NIXPKGS\").legacyPackages.x86_64-linux.dotnetCorePackages;
      in d.combinePackages [ $sdks ]")
    export PATH="$dotnet/bin:$PATH" DOTNET_ROOT="$dotnet/share/dotnet"
  else
    # ^out: by default nix builds (and prints) the man pages' output too.
    out=$(keep godot "$attr" "$GU_NIXPKGS#$attr.godot^out")
    templates=$(keep templates "$attr" "$GU_NIXPKGS#$attr.export-templates-bin")
  fi
  godot=$(find "$out/bin" -maxdepth 1 -name 'godot*' -perm -u+x | head -n1)
  [ -n "$godot" ] || die "no godot executable in $out/bin"
  local d
  for d in "$templates"/share/godot/export_templates/*; do
    ln -sfn "$d" "$XDG_DATA_HOME/godot/export_templates/$(basename "$d")"
  done
  rm -rf "$NIX_CACHE_HOME"
  trap - EXIT
  unset NIX_CACHE_HOME
}

install=$GU_INSTALL
if [ "$install" = auto ]; then
  if command -v nix >/dev/null && [ -n "${GU_NIXPKGS:-}" ]; then install=nix; else install=download; fi
fi
case $install in
  download) install_download ;;
  nix) install_nix ;;
  *) die "install must be auto, download or nix" ;;
esac
# The editor must be the version asked for: a mismatch makes exports fail in confusing ways.
got=$("$godot" --headless --version 2>/dev/null | tail -n1)
want=${release/-/.}
[[ $got == "$want"* ]] || die "Godot reports '$got', not $want"
note "using Godot $got"

# --- stamp, test, export ------------------------------------------------------------------------

mapfile -t stamp < <(bash "$here/stamp-version.sh" "$project" "$version")
[ ${#stamp[@]} -eq 2 ] || die "stamping the version failed"
note "stamped $version into project.godot${mono:+ and the .NET assembly}"

if [ -n "${GU_TEST:-}" ]; then
  note "running tests: $GU_TEST"
  (cd "$project" && bash -euo pipefail -c "$GU_TEST")
fi

# Godot's .blend importer needs Blender, and without it a headless import stops altogether, so no
# asset gets imported. Without Blender, leave .blend files out (a scene that uses one won't load).
if ! command -v blender >/dev/null &&
  find "$project" -name '*.blend' -not -path '*/.godot/*' -print -quit | grep -q .; then
  note "warning: .blend files found but no Blender on the runner; they won't be imported:"
  find "$project" -name '*.blend' -not -path '*/.godot/*' | sed 's/^/  /' >&2
  bash "$here/project-setting.sh" "$project/project.godot" filesystem import/blender/enabled false
fi

out_dir="$RUNNER_TEMP/gu-export"
rm -rf "$out_dir"
import_project() {
  (cd "$project" && "$godot" --headless --import) || die "Godot couldn't import the project"
  # Some import failures still exit 0: then nothing at all gets imported.
  if find "$project" -name '*.import' -not -path '*/.godot/*' -print -quit | grep -q . &&
    [ -z "$(ls -A "$project/.godot/imported" 2>/dev/null)" ]; then
    die "Godot imported none of the project's assets (see its errors above)"
  fi
}
if [ -z "${GU_CACHE_DIR:-}" ]; then
  import_project
else
  # Until this script ends, so `transmot clear-caches` leaves it alone.
  if command -v flock >/dev/null; then
    exec 9>>"$GU_CACHE_DIR/lock"
    flock -s 9
  fi
  mkdir -p "$GU_CACHE_DIR/import"
  # Projects nobody published for two months go.
  find "$GU_CACHE_DIR/import" -mindepth 1 -maxdepth 1 -type d -mtime +60 -exec rm -rf {} +
  import_cache="$GU_CACHE_DIR/import/$(printf '%s' "${GITHUB_REPOSITORY:-}:$project" | sha256sum | cut -c1-16)"
  bash "$here/import-cache.sh" restore "$project" "$import_cache" "$got"
  # For transmot serve, which shows admins what's kept.
  name=${GITHUB_REPOSITORY:-$(basename "$(cd "$project" && pwd)")}
  [ "$project" = . ] || name+=" ($project)"
  printf '%s\n' "$name" >"$import_cache/name"
  import_project
  if ! bash "$here/import-cache.sh" save "$project" "$import_cache" "$got"; then
    note "Godot imported none of the assets that changed; importing everything again"
    bash "$here/import-cache.sh" restart "$project" "$import_cache" "$got"
    import_project
    bash "$here/import-cache.sh" save "$project" "$import_cache" "$got" ||
      die "Godot imported none of the project's assets (see its errors above)"
  fi
fi
builds=()
while IFS= read -r line; do
  # (Not with xargs: a preset's name may have quotes in it.)
  line=${line#"${line%%[![:space:]]*}"}
  line=${line%"${line##*[![:space:]]}"}
  [ -n "$line" ] || continue
  # <preset>:<platform>:<executable>; the preset name may itself contain ':'.
  exe=${line##*:}
  rest=${line%:*}
  platform=${rest##*:}
  preset=${rest%:*}
  [ "$preset" != "$rest" ] || die "exports line '$line' should be <preset>:<platform>:<executable>"
  [[ $platform =~ ^[a-z0-9_-]+$ ]] || die "'$platform' isn't a platform (windows-x86_64, linux-x86_64, ...)"
  mkdir -p "$out_dir/$platform"
  note "exporting '$preset' -> $platform/$exe"
  # VersionPrefix/VersionSuffix: the .NET SDK makes the assembly version from them.
  (cd "$project" && env "${stamp[@]}" "$godot" --headless --export-release "$preset" "$out_dir/$platform/$exe")
  # Godot reports some failures (a missing preset, missing templates) without a non-zero exit.
  [ -s "$out_dir/$platform/$exe" ] || die "exporting '$preset' produced no $exe (see Godot's output above)"
  builds+=("$platform=$out_dir/$platform")
done <<<"$GU_EXPORTS"
[ ${#builds[@]} -gt 0 ] || die "the exports input lists no presets"

# --- publish ------------------------------------------------------------------------------------

TM_VERSION=$version TM_BRANCH=$branch bash "$here/../scripts/transmot-push.sh" "${builds[@]}"
rm -rf "$out_dir"
