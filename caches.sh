#!/bin/sh
# Caches Omarchy Everything can show and clear.
#   caches.sh list         one row per cache that exists:
#                          id <TAB> bytes <TAB> needs-root (0/1) <TAB> path
#   caches.sh clear <id>   clear one cache, by id. The id is checked against
#                          the fixed list below, or, for "dir:<name>", must be
#                          a plain folder directly inside ~/.cache: a path is
#                          never taken from the caller.
# Every cache here is refilled by its program when needed. Caches that need
# root (pacman's package cache, the journal) open a terminal that asks for
# the password instead of clearing here.
export LC_ALL=C
set -u
c="${XDG_CACHE_HOME:-$HOME/.cache}"
d="${XDG_DATA_HOME:-$HOME/.local/share}"

# id|needs-root|folders measured and cleared (space separated)
known() {
  cat <<EOF
npm|0|$HOME/.npm/_cacache $HOME/.npm/_npx
yarn|0|$c/yarn $HOME/.yarn/berry/cache
pnpm|0|$d/pnpm/store $c/pnpm
bun|0|$HOME/.bun/install/cache $c/bun $c/.bun
go-build|0|$c/go-build
go-mod|0|$HOME/go/pkg/mod
mise|0|$c/mise
uv|0|$c/uv
pip|0|$c/pip
composer|0|$c/composer
node-gyp|0|$c/node-gyp
yay|0|$c/yay
paru|0|$c/paru
chromium|0|$c/chromium
google-chrome|0|$c/google-chrome
browsers|0|$c/ms-playwright $c/puppeteer $c/chromium-headless
jetbrains|0|$c/JetBrains
tracker|0|$c/tracker3
thumbnails|0|$c/thumbnails
trash|0|$d/Trash/files $d/Trash/info
pacman|1|/var/cache/pacman/pkg
EOF
}

size_of() {
  # Folders that don't exist count as nothing; du's errors are noise.
  total=0
  for p in "$@"; do
    [ -d "$p" ] || continue
    s=$(nice -n 19 du -s -B1 "$p" 2>/dev/null | cut -f1)
    total=$((total + ${s:-0}))
  done
  echo "$total"
}

any_exists() {
  for p in "$@"; do [ -d "$p" ] && return 0; done
  return 1
}

# Folders in ~/.cache the list above doesn't cover, 50 MB and up.
covered_names() {
  known | cut -d'|' -f3 | tr ' ' '\n' | grep "^$c/" | sed "s|^$c/||; s|/.*||" | sort -u
}

list() {
  known | while IFS='|' read -r id root paths; do
    # shellcheck disable=SC2086
    any_exists $paths || continue
    # shellcheck disable=SC2086
    printf '%s\t%s\t%s\t%s\n' "$id" "$(size_of $paths)" "$root" "$(echo $paths | cut -d' ' -f1)"
  done
  if command -v docker >/dev/null 2>&1; then
    # Docker measures its own: build cache and images nothing uses.
    timeout 10 docker system df --format '{{.Type}}\t{{.Reclaimable}}' 2>/dev/null | while IFS="$(printf '\t')" read -r type reclaim; do
      case "$type" in
        "Build Cache") printf 'docker-build\t%s\t0\t%s\n' "$(human_to_bytes "$reclaim")" "docker" ;;
        Images) printf 'docker-images\t%s\t0\t%s\n' "$(human_to_bytes "$reclaim")" "docker" ;;
      esac
    done
  fi
  if command -v journalctl >/dev/null 2>&1; then
    j=$(journalctl --disk-usage 2>/dev/null | grep -oE '[0-9.]+[KMGT]' | head -n 1)
    [ -n "$j" ] && printf 'journal\t%s\t1\t/var/log/journal\n' "$(human_to_bytes "$j")"
  fi
  covered=$(covered_names)
  for p in "$c"/* "$c"/.[!.]*; do
    [ -d "$p" ] && [ ! -L "$p" ] || continue
    name=$(basename "$p")
    echo "$covered" | grep -qxF "$name" && continue
    case "$name" in omarchy-everything|omarchy) continue ;; esac
    s=$(size_of "$p")
    [ "$s" -ge 52428800 ] && printf 'dir:%s\t%s\t0\t%s\n' "$name" "$s" "$p"
  done
}

# "1.2GB", "650.3MB (40%)", "94.3M" -> bytes.
human_to_bytes() {
  echo "$1" | awk '{
    if (match($0, /[0-9.]+/) == 0) { print 0; exit }
    n = substr($0, RSTART, RLENGTH); u = toupper(substr($0, RSTART + RLENGTH, 1))
    m = 1; if (u == "K") m = 1000; else if (u == "M") m = 1000^2; else if (u == "G") m = 1000^3; else if (u == "T") m = 1000^4
    printf "%.0f\n", n * m
  }'
}

# Remove what is inside each folder, keeping the folder itself.
empty_folders() {
  for p in "$@"; do
    [ -d "$p" ] && [ ! -L "$p" ] || continue
    find "$p" -mindepth 1 -maxdepth 1 -exec rm -rf -- {} + 2>/dev/null
  done
}

in_terminal() {
  omarchy-launch-floating-terminal-with-presentation "$1" >/dev/null 2>&1 &
}

clear_one() {
  id="$1"
  case "$id" in
    dir:*)
      name=${id#dir:}
      case "$name" in ""|.|..|*/*) echo "refused: $id" >&2; exit 2 ;; esac
      covered_names | grep -qxF "$name" && { echo "refused: $id" >&2; exit 2; }
      empty_folders "$c/$name"
      return
      ;;
    go-build) command -v go >/dev/null && go clean -cache; return ;;
    # Module files are read-only; only go can remove them cleanly.
    go-mod) command -v go >/dev/null && go clean -modcache; return ;;
    mise) command -v mise >/dev/null && mise cache clear >/dev/null 2>&1; return ;;
    docker-build) timeout 300 docker builder prune -f >/dev/null 2>&1; return ;;
    docker-images) timeout 300 docker image prune -a -f >/dev/null 2>&1; return ;;
    pacman) in_terminal "sudo paccache -rk1 && sudo paccache -ruk0"; return ;;
    journal) in_terminal "sudo journalctl --vacuum-time=2weeks"; return ;;
  esac
  row=$(known | awk -F'|' -v id="$id" '$1 == id')
  [ -n "$row" ] || { echo "refused: $id" >&2; exit 2; }
  paths=$(echo "$row" | cut -d'|' -f3)
  # shellcheck disable=SC2086
  empty_folders $paths
}

case "${1:-}" in
  list) list ;;
  clear) [ $# -eq 2 ] || exit 2; clear_one "$2" ;;
  *) echo "usage: caches.sh list | clear <id>" >&2; exit 2 ;;
esac
