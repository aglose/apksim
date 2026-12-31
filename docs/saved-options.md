# Saved launch options and opening APKs from Finder

## Saved options
Launch options can be kept in files, so a launch (from a terminal or from Finder) does not need them typed again.

```bash
apksim config set --window front --appearance dark     # the defaults every launch starts from
apksim config set tablet --device tablet         # a named configuration
apksim --config tablet app.apk                         # load it; --no-defaults skips the defaults
apksim config show [NAME] | list | path [NAME] | rm [NAME] | add [NAME] --option ...
```

Omit the name or use `defaults` to select the defaults. An empty name is an error. `set` and `add` reject
`--help` anywhere in the options before writing the file. `rm`, `show` and `path` accept only an optional name.
`apksim config rm` removes the defaults. `apksim config rm tablet` removes only the named configuration.

Files live in `~/.config/apksim/` (`$XDG_CONFIG_HOME`, or `$APKSIM_CONFIG_DIR`): `defaults.conf` and `configs/NAME.conf`.
A file is plain text, one `--option value` or `--flag` per line (`#` lines and blank lines are skipped; the value is the
rest of the line, spaces inside it included; `apksim config` refuses a value that begins or ends with one). `--config` also takes a path to a file. A saved file is read, never run.

Order: defaults, then each `--config`, then the command line. The saved options go in front, so an option typed on the
command line wins over them. Repeatable options (`--feature`, `--setting`, `--prop`, `--peer`...) add to the saved ones.
Of two `--prop` options for one name the last wins, so `--prop NAME=` on the command line takes a saved one away.
Save `--engine` and ART's `--ez KEY true|false` only in a named configuration. The default file applies to both engines.
`--config`, `--no-defaults`, `--plugin`, `--allow-native`, `--no-native`, `--translate-arm64`, `--webview` and `-e KEY VALUE` cannot be saved.
Serve, beam and
the MCP server do not read these files, nor do the instances they start (`APKSIM_NO_DEFAULTS`); set it (or pass
`--no-defaults`) in scripts that need the same launch on every machine. A value that starts with `--` cannot be saved.
A bundle's `repro.sh` replays only the typed command line. A saved `--window` does not open a window in `--instrument` runs; only a
typed one does.

## Opening an APK from Finder (macOS, opt-in)
```bash
apksim finder install            # ~/Applications/apksim Open.app, listed under Open With for .apk
apksim finder install --default  # also make double-click use it (needs duti: brew install duti)
apksim finder status | remove
```
Without `--default` existing `.apk` associations are left alone. The app starts `apksim FILE` for each file it is given
(paths with spaces are quoted by AppleScript), so the saved defaults apply.

Not checked in CI: `finder.sh` runs only on a Mac (`osacompile`, PlistBuddy, Launch Services). The loader and
`apksim config` are checked by `scripts/check-launch-config.sh`.
