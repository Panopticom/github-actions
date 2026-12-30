#!/usr/bin/env bash
# Posts a release announcement to a Discord webhook (discord-release-announcement/action.yml's step). Settings come
# from GU_* variables; needs bash, curl, jq and git. GU_DRY_RUN=1 prints the message instead.
set -euo pipefail

note() { echo "discord: $*" >&2; }
# Not being able to announce shouldn't fail a release that is already out, unless asked to.
fail() {
  if [ "${GU_FAIL_ON_ERROR:-false}" = true ]; then
    echo "::error::discord: $*" >&2
    exit 1
  fi
  echo "::warning::discord: $*" >&2
  exit 0
}
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)

webhook=${GU_WEBHOOK:-}
if [ -z "$webhook" ] && [ "${GU_DRY_RUN:-0}" != 1 ]; then
  echo "::warning::discord: no webhook set (is the secret defined in this repository?); not announcing" >&2
  exit 0
fi
if [ -n "$webhook" ] && ! [[ $webhook =~ ^https://(ptb\.|canary\.)?discord(app)?\.com/api/webhooks/[0-9]+/[A-Za-z0-9_-]+$ ]]; then
  fail "the webhook doesn't look like a Discord webhook URL (https://discord.com/api/webhooks/<id>/<token>)"
fi
for tool in curl jq; do command -v "$tool" >/dev/null || fail "$tool is not on PATH"; done

server=${GITHUB_SERVER_URL:-https://github.com}
repo=${GITHUB_REPOSITORY:-}
ref=${GITHUB_REF_NAME:-}
is_tag=0
[ "${GITHUB_REF_TYPE:-}" = tag ] && is_tag=1

name=${GU_NAME:-${repo##*/}}
version=${GU_VERSION:-}
[ -n "$version" ] || [ "$is_tag" = 0 ] || version=$ref
version=${version#v}
title=${GU_TITLE:-}
[ -n "$title" ] || title="$name${version:+ $version} is out"
url=${GU_URL:-}
# Players can open the launcher link; a private repository's tag page, not.
[ -n "$url" ] || url=${GU_LAUNCHER_LINK:-}
if [ -z "$url" ] && [ -n "$repo" ] && [ -n "$ref" ]; then
  url="$server/$repo/tree/$ref"
fi

notes=${GU_NOTES:-}
if [ -z "$notes" ] && [ "$is_tag" = 1 ]; then
  notes=$(bash "$here/../scripts/tag-notes.sh" "$ref" 2>/dev/null || true)
fi

commit='' commit_url=''
if [ "${GU_SHOW_COMMIT:-true}" = true ]; then
  sha=${GITHUB_SHA:-$(git rev-parse HEAD 2>/dev/null || true)}
  if [ -n "$sha" ]; then
    commit=${sha:0:7}
    [ -z "$repo" ] || commit_url="$server/$repo/commit/$sha"
  fi
fi

# label|url lines -> [{label, url}]
links=$(printf '%s\n' "${GU_LINKS:-}" | jq -Rn '[inputs | select(test("\\S")) | . as $line
  | (capture("^\\s*(?<label>[^|]*?)\\s*\\|\\s*(?<url>https?://\\S+)\\s*$") // error("bad line: " + $line))]') ||
  fail "links: write one <label>|<url> per line"

payload=$(jq -n \
  --arg title "$title" --arg url "$url" --arg message "${GU_MESSAGE:-}" --arg notes "$notes" \
  --arg changelog "${GU_CHANGELOG_URL:-}" --argjson links "$links" --arg play "${GU_LAUNCHER_LINK:-}" \
  --arg commit "$commit" --arg commit_url "$commit_url" \
  --arg sender "${GU_SENDER:-}" --arg sender_url "${GU_SENDER_URL:-}" \
  --arg role "${GU_MENTION_ROLE:-}" --arg color "${GU_COLOR:-5209343}" \
  --arg username "${GU_USERNAME:-}" --arg avatar "${GU_AVATAR_URL:-}" '
  # Discord limits: title 256, description 4096, field value 1024, all text in an embed 6000.
  def cut($n): if length > $n then .[0:$n - 1] + "…" else . end;
  ($links | map({name: (.label | cut(256)), value: ("[" + (.url | split("/") | last | cut(100)) + "](" + .url + ")" | cut(1024)), inline: true})) as $link_fields
  | (if $commit == "" then [] else [{name: "Commit", inline: true,
       value: (if $commit_url == "" then "`" + $commit + "`" else "[`" + $commit + "`](" + $commit_url + ")" end)}] end) as $commit_field
  | (if $play == "" then [] else [{name: "Play", value: ("[Open in launcher](" + $play + ")"), inline: true}] end) as $play_field
  | ($play_field + $link_fields + $commit_field)[0:25] as $fields
  | (if $changelog == "" then "" else "\n\n[Full change log](" + $changelog + ")" end) as $tail
  | ([$message, $notes] | map(select(. != "")) | join("\n\n")) as $body
  # Room left for the description after the title, fields and author.
  | ([$title, $sender] + ($fields | map(.name, .value)) | map(length) | add // 0) as $used
  | ([4096, 6000 - $used] | min) - ($tail | length) as $room
  | {
      allowed_mentions: (if $role == "" then {parse: []} else {roles: [$role]} end),
      embeds: [({
        title: ($title | cut(256)),
        description: (($body | cut($room)) + $tail),
        color: ($color | tonumber),
        fields: $fields
      }
      + (if $url == "" then {} else {url: $url} end)
      + (if $sender == "" then {} else {author: ({name: $sender} + (if $sender_url == "" then {} else {url: $sender_url, icon_url: ($sender_url + ".png")} end))} end))]
    }
  + (if $role == "" then {} else {content: ("<@&" + $role + ">")} end)
  + (if $username == "" then {} else {username: $username} end)
  + (if $avatar == "" then {} else {avatar_url: $avatar} end)
') || fail "couldn't build the message (is color a number?)"

if [ "${GU_DRY_RUN:-0}" = 1 ]; then
  printf '%s\n' "$payload"
  exit 0
fi

resp=$(mktemp)
trap 'rm -f "$resp"' EXIT
code=$(curl -sS --retry 3 -A "games-underground-discord (games-underground)" -o "$resp" -w '%{http_code}' \
  -H "Content-Type: application/json" --data-binary "$payload" "$webhook?wait=true") ||
  fail "couldn't reach Discord"
case $code in
  2??) note "announced: $title" ;;
  401 | 403 | 404) fail "Discord refused the webhook ($code): it was deleted or the URL is wrong" ;;
  *) fail "Discord answered $code: $(head -c 500 "$resp")" ;;
esac
