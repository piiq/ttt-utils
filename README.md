# TTT plugins

Three plugins for TTT 2.0.0:

- [Quiet Green](ttt-quiet-green/README.md)
- [Sublime keymap](ttt-sublime-keymap/README.md)
- [Zeta completion](ttt-zeta-completion/README.md)

## Installation

Run this cell from the repository root with [Runme](https://runme.dev), or paste it into a shell. It replaces TTT's `keybindings.json` with the bundled profile.

```sh { name=install interactive=false }
set -euo pipefail
ttt_dir="${TTT_CONFIG_DIR:-$HOME/.config/ttt}"
for plugin in ttt-*; do
  mkdir -p "$ttt_dir/plugins/$plugin"
  cp -R "$plugin/." "$ttt_dir/plugins/$plugin/"
done
cp ttt-sublime-keymap/keybindings.json "$ttt_dir/keybindings.json"
```

Restart TTT and approve its plugin permissions. Configuration and usage are documented on each plugin's page above.

## License

The keymap, Zeta plugin, and root documentation use [MIT](LICENSE). Quiet Green uses [GPL-3.0-or-later](ttt-quiet-green/LICENSE), with upstream attribution in [NOTICE](ttt-quiet-green/NOTICE).
