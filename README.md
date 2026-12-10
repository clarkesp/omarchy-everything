# Omarchy Everything

![Omarchy Everything open over the desktop](preview.png)

**Your whole machine in one drop-down.** One icon in the Omarchy bar opens a
screen-sized panel with the time and everything happening on the computer:
CPU, memory, temperatures, power, network, storage, processes, Docker,
Chromium, Zed, failed services, every widget on your bar, the caches filling
your disk, and every package you have installed.

It reads nothing while it is closed. While it is open it takes a read-only
snapshot once a second, and it runs the slower scans only when you click
their card.

## What's in it

- **On your bar.** A tile for every widget on your bar, in bar order, read
  from the bar's own layout. A widget you add to the bar later shows up here
  by itself. Click a tile to open that widget's own panel. Audio, microphone,
  Bluetooth and Power have a quick button on the tile (mute, Bluetooth on or
  off, next power profile) that works without leaving the drop-down.
- **Vitals.** CPU per thread with a one-minute history, speed and load;
  memory and swap; every temperature sensor and fan; power draw (with
  [CPU Boss](https://github.com/clarkesp/omarchy-cpu-boss-plugin) installed),
  power profile, GPU and battery; network speed per interface; drives and
  disk activity.
- **Processes.** The busiest and the biggest, and every app with all its
  processes added together, so Chromium's 40 processes count as one.
- **Storage.** Click to scan your home folder for its biggest folders and
  files, and every `node_modules` with its size. Click a row to open it.
- **Caches.** Every developer and app cache on the machine with its size
  (npm, Bun, Yarn, Go, mise, uv, pip, Composer, yay, Chromium, Playwright,
  JetBrains, Docker, pacman, the journal, and any other big folder in
  `~/.cache`), what it is, and a **Clear** button.
  ![The caches view](docs/caches.png)
- **Packages.** Every installed package from pacman (split into core,
  extra, multilib, omarchy and AUR), mise, npm, Bun, uv, Go, Cargo,
  Composer, gem and Flatpak, with sizes. Group them by package manager, by
  who built them, or by whether you installed them or they came in as a
  dependency, and search by name.
  ![The packages view](docs/packages.png)
- **Docker, Chromium and Zed.** Containers, images and what Docker could
  free; Chromium's profiles, cookie counts per site (site names only) and
  windows; Zed's processes, recent projects (click to open) and data.

English and Portuguese, following the language you pick in Omarchy.

## Install

```sh
omarchy plugin add https://github.com/clarkesp/omarchy-everything.git --enable
```

The icon appears on the right of the bar. Click it, or open a view straight
from a terminal or a hotkey:

```sh
omarchy-shell io.github.clarkesp.omarchy-everything toggle
omarchy-shell io.github.clarkesp.omarchy-everything.view show caches
```

Views: `processes`, `storage`, `docker`, `browser`, `zed`, `desktop`,
`caches`, `packages`.

## Remove

```sh
omarchy plugin remove io.github.clarkesp.omarchy-everything
```

That removes the widget from the bar and deletes the plugin. The last
home-folder scan stays in `~/.cache/omarchy-everything/` until you delete
that folder.

## Use

Click a card with a `›` for the detail behind it. **Esc** steps back out of
a detail view, then closes. Arrow keys scroll.

To clear a cache, click **Clear**, then **Yes, clear** within six seconds.
The plugin then measures again and tells you how much it freed. pacman's
package cache and the system journal belong to root: their Clear opens a
terminal that asks for your password (`sudo paccache -rk1 && sudo paccache
-ruk0`, `sudo journalctl --vacuum-time=2weeks`).

## What it changes on your system

Nothing, unless you ask it to.

- It never writes to your configuration, the bar layout, or any file
  outside its own cache folder. The only file it writes by itself is the
  result of the home-folder scan, in `~/.cache/omarchy-everything/`.
- A cache is cleared only after you click Clear and then confirm. It
  empties that cache's folder, or runs the cache's own cleaner (`go clean`,
  `mise cache clear`, `docker builder prune`, `docker image prune -a`).
  Programs fill their caches again when they need them.
- The quick buttons on the bar tiles do what the bar's own widgets do:
  `wpctl set-mute`, `bluetoothctl power`, `powerprofilesctl set`, and
  `hyprctl switchxkblayout` for the keyboard tile.
- It never uses the network, never runs `sudo` itself, and never reads
  cookie values or page contents: only counts and site names.

## Dependencies

Omarchy 4.6 or later. Everything else it needs ships with Omarchy: `sh`,
`jq`, `sqlite3`, coreutils and findutils, `hyprctl`, `wpctl`, `nmcli`,
`bluetoothctl`, `brightnessctl`, `busctl`, `pacman`, `expac`, `paccache`
(`pacman-contrib`) and `docker`. It installs nothing.

These add to what it shows when they are there:

| Tool | Adds |
|---|---|
| Being in the `docker` group, with the Docker service running | containers, images and Docker caches |
| `mise`, `npm`, `bun`, `uv`, `go`, `cargo`, `composer`, `gem`, `flatpak` | their packages and caches |
| [CPU Boss](https://github.com/clarkesp/omarchy-cpu-boss-plugin) | CPU power draw, power cap and guard state |

Without one, its part of the drop-down is left out or says it isn't there.

## Develop

Tests for the parsing, without the shell:

```sh
node tests/model.test.mjs
omarchy plugin validate .
```

The shell scripts (`collect.sh`, `scan.sh`, `caches.sh`, `packages.sh`,
`names.sh`) print plain text sections that `Model.js` parses. See
[AGENTS.md](AGENTS.md) for how the pieces fit together.

## License

MIT. See [LICENSE](LICENSE). The screenshots are the author's own desktop,
with the host name, network name, address and window titles replaced.
