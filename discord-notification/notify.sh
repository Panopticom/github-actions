#!/usr/bin/env bash
# Posts a push to a Discord webhook (action.yml's step): one embed per commit, capped at MAX_COMMITS
# (Discord allows at most 10 embeds and 6000 embed characters per message). Descriptions share what the
# titles leave of those characters: short ones are shown whole, and long ones split the rest evenly.
# Fails if Discord rejects the message. DRY_RUN=1 prints it instead.
set -euo pipefail

: "${GITHUB_EVENT_PATH:?}" "${GITHUB_REF_NAME:?}"
max=${MAX_COMMITS:-5}
[[ $max =~ ^([1-9]|10)$ ]] || { echo "::error::max-commits should be 1 to 10"; exit 1; }
if [ -z "${DISCORD_WEBHOOK:-}" ] && [ "${DRY_RUN:-0}" != 1 ]; then
  echo "::warning::no webhook set (is the secret defined for this repository?); not telling Discord"
  exit 0
fi

# Read the push from the event file: a large one doesn't fit in an environment variable.
total=$(jq '.commits | length' "$GITHUB_EVENT_PATH")
if [ "$total" -eq 0 ]; then
  echo "No commits in this push (branch created/deleted?), skipping."
  exit 0
fi

payload=$(jq --arg branch "$GITHUB_REF_NAME" --argjson max "$max" '
  # Input: description lengths. Output: the longest any may be for all to fit in $budget.
  # Discord allows 4096 per description.
  def fair_cap($budget):
    sort as $lengths
    | reduce range(length) as $i ({ left: $budget, cap: 4096 };
        (.left / (($lengths | length) - $i) | floor) as $share
        | if $lengths[$i] <= $share then .left -= $lengths[$i]
          else .left -= $share | .cap = ([.cap, $share] | min) end)
    | .cap;

  (.commits | length) as $total
  | .sender.avatar_url as $pusher_avatar
  | .compare as $compare
  | {
      content: (
        "\($total) new commit(s) pushed by \(.pusher.name) to [**\(.repository.name)/\($branch)**](\(.repository.html_url)/tree/\($branch))"
        + (if $total > $max then "\nShowing the latest \($max) of \($total) commits." else "" end)
      ),
      # Branch names must not ping anyone.
      allowed_mentions: { parse: [] },
      embeds: (.commits[-$max:] | map(
        (.message | split("\n")) as $lines
        | ($lines[1:] | join("\n") | ltrimstr("\n")) as $desc
        | {
            color: 3447003,
            author: { name: .author.name },
            title: ($lines[0] | .[:256]),
            url: .url,
            fields: [
              { name: "Commit Hash", value: "`\(.id)`", inline: true },
              { name: "Diff", value: "[link](\($compare))", inline: true }
            ]
          }
        + (if $desc == "" then {} else { description: $desc } end)
        # The author has no username when the commit email is not linked to a GitHub account:
        # show whoever pushed instead.
        + { thumbnail: { url: (if .author.username then "https://github.com/\(.author.username | @uri).png" else $pusher_avatar end) } }
      )
      # 5800, not 6000, leaves a margin in case Discord counts emoji as more than one.
      | (5800 - (map([.title, .author.name, (.fields[]? | .name, .value)] | map(length) | add) | add)) as $budget
      | (map(.description | length) | fair_cap($budget)) as $cap
      | map(if (.description | length) > $cap then .description |= .[:$cap - 1] + "…" else . end))
    }' "$GITHUB_EVENT_PATH")

if [ "${DRY_RUN:-0}" = 1 ]; then
  printf '%s\n' "$payload"
  exit 0
fi

curl -sS --fail-with-body --max-time 30 -H "Content-Type: application/json" \
  --data-binary @- "$DISCORD_WEBHOOK" <<<"$payload"
