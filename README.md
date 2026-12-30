# Shared GitHub Actions

| Action | Does |
|---|---|
| [`godot-publish`](godot-publish/action.yml) | Exports a Godot 4 project for each platform, and publishes it to its transmot channel |
| [`publish`](publish/action.yml) | Publishes builds made any other way to a transmot channel |
| [`transmot`](transmot/action.yml) | Puts one exact version of the transmot program on the PATH |
| [`discord`](discord-release-announcement/action.yml) | Announces a release on Discord, with the tag's message as its notes |
| [`discord-notification`](discord-notification/action.yml) | Tells a Discord channel about every push |

```yaml
- uses: Panopticom/github-actions/godot-publish@v1.0.0
```

Each `action.yml` starts with an example and lists its inputs. The publishing guide for games is
[in games-underground](https://github.com/Panopticom/games-underground/blob/main/docs/publishing.md).

`scripts/` has what several actions share, and `flake.nix` the tools they need on a runner without them.
`nix flake check` runs shellcheck on every script.

**Releases:** workflows name a tag, so a change here reaches nobody until they move to a newer one. Never move a
tag. The games-underground launcher writes workflows with these actions: when it needs something new of them,
change `actions_tag` in its `src/publish/workflow.zig`.
