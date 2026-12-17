# Omarchy Everything: notes for agents

An Omarchy shell bar widget (id `io.github.clarkesp.omarchy-everything`): one
icon that opens a screen-sized drop-down with the machine's vitals, the bar's
widgets, caches and packages.

- Repo: `~/Desktop/omarchy/omarchy-everything`, public at
  https://github.com/clarkesp/omarchy-everything (listed in Omarchy's plugin
  directory from there). Siblings: `../omarchy-cpu-boss-app` and
  `../omarchy-cpu-boss-plugin`.
- Installed for development as a symlink:
  `~/.config/omarchy/plugins/io.github.clarkesp.omarchy-everything` → this repo.
- Version lives in `manifest.json` only.

## How it fits together

| File | Does |
|---|---|
| `manifest.json` | plugin manifest; `entryPoints.barWidget` is `Panel.qml` |
| `Panel.qml` | the widget, the drop-down (`KeyboardPanel`), every card and detail view, and the components at the bottom |
| `Model.js` | pure parsing: turns script output into objects. No files, no shell. Everything untrusted is cut to fixed lengths and counts here |
| `collect.sh` | the once-a-second snapshot (`slow` adds the every-five-seconds parts). Read only |
| `scan.sh` | the click-to-run looks: `storage`, `storage-saved`, `docker`, `browser`, `zed`. Only `storage` writes, to `~/.cache/omarchy-everything/` |
| `caches.sh` | `list` every cache with its size and all its folders; `clear <id> <folder>...` clears one, only if its folders are still exactly the confirmed ones (exit 3 if not). Both get their folders from `with_folders`, one argument per folder: never join paths into one string. Ids come from a fixed list in the script, or `dir:<name>` for a plain folder in `~/.cache`; the folders from the caller are only compared, never used as targets. Root caches open a terminal |
| `packages.sh` | every installed package by manager (`@pacman`, `@mise`, `@npm`, ...). Read only |
| `names.sh` | `id <TAB> display name` from every plugin manifest, to label the bar tiles |
| `i18n/` | strings; `en.json` is complete, `pt.json` covers Portuguese, `pt-BR.json` falls back to it |
| `tests/model.test.mjs` | runs `Model.js` under node on made-up input |

Scripts print `@section` lines followed by rows; `Model.sections()` splits
them. Add a section in the script, a parser in `Model.js`, a test, then the
QML.

## Rules

1. **Nothing changes without the user asking.** The drop-down reads; it
   writes only its storage scan. Clearing a cache takes Clear, then a
   confirming click at least 0.7 s later (`clearCache` in `Panel.qml`).
   The card's folders go with the id, and `clear_confirmed` in `caches.sh`
   clears nothing if they differ from the current ones. Never weaken that,
   and never clear a folder because QML named it.
2. **Commands run by argv** (`Util.execArgv`, `Process.command` arrays),
   never through a shell string with data in it.
3. **All text is plain** (`PlainLabel`, `textFormat: Text.PlainText`):
   process names, paths, window titles and package names come from the
   system.
4. **Nothing runs while closed.** Timers run on `root.opened`; heavy scans
   run when their view opens or a button is clicked.
5. **Never clear a real cache to test.** Ask the user first. `caches.sh list`
   is safe to run; `caches.sh clear` is not. `sh tests/caches.test.sh` tests
   clearing on made-up folders in a temporary home.
6. **Ask before pushing**, and before anything with `sudo`.
7. **Screenshots for the repo** must not show the host name, Wi-Fi name, IP
   address or window titles: replace them (see the README's license note).

## Checking a change

```sh
node tests/model.test.mjs
omarchy plugin validate .        # validate this folder, not the symlink
```

Then look at it in the real shell. Saving a file does not reload this
symlinked plugin, and neither does `omarchy-shell shell reloadPlugins`;
restart the shell once:

```sh
omarchy-restart-shell
omarchy-shell io.github.clarkesp.omarchy-everything open
omarchy-shell io.github.clarkesp.omarchy-everything.view show caches   # or packages, storage, ...
grim /tmp/look.png
```

The shell's log, for QML errors: `qs list` gives the instance id, then
`/run/user/$UID/quickshell/by-id/<id>/log.log`.

## Bar tiles

`Model.barApps` reads `root.bar.layoutConfig` (the live bar layout), so new
bar widgets appear without code changes. A click runs
`omarchy-shell shell summon <id>`, which opens that widget's panel in place
of the drop-down: the bar shows one panel at a time, and a plugin cannot
host another plugin's panel. Widgets without a panel get an action in
`barActions` (`update`, `keyboard`, `desktop`) or `none`. Icons are in
`barIcons`; unknown widgets get a puzzle piece.

## Submission checklist (Omarchy plugin directory)

- Public repo with install and removal instructions: README.
- License and external dependencies documented: README, `LICENSE` (MIT).
- Own the plugin and preview assets: screenshots are the author's desktop.
- Does not overwrite user configuration without consent: see rule 1.
