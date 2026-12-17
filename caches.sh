#!/bin/sh
# Caches Omarchy Everything can show and clear.
#   caches.sh list         one row per cache that exists:
#                          id <TAB> bytes <TAB> needs-root (0/1) <TAB> path
#                          and one more <TAB> path for each further folder
#   caches.sh clear <id> <folder>...
#                          clear one cache, by id. The id is checked against
#                          the fixed list below, or, for "dir:<name>", must be
#                          a plain folder directly inside ~/.cache. The folders
#                          are the ones the user was shown and confirmed. They
#                          are only compared: if the cache's folders are not
#                          exactly those any more, nothing is cleared and the
#                          exit code is 3.
# Every cache here is refilled by its program when needed. Caches that need
# root (pacman's package cache, the journal) open a terminal that asks for
# the password instead of clearing here.
export LC_ALL=C
set -u
case "$HOME" in /?*) ;; *) echo "caches.sh: HOME is not a folder path" >&2; exit 2 ;; esac
# A relative XDG path is invalid by the XDG spec: use the default instead.
c="${XDG_CACHE_HOME:-}"
case "$c" in /?*) ;; *) c="$HOME/.cache" ;; esac
d="${XDG_DATA_HOME:-}"
case "$d" in /?*) ;; *) d="$HOME/.local/share" ;; esac

ids="npm yarn pnpm bun go-build go-mod mise uv pip composer node-gyp yay paru
chromium google-chrome browsers jetbrains tracker thumbnails trash pacman"
pacman_dir=/var/cache/pacman/pkg
journal_dir=/var/log/journal

# A folder this script may measure and clear: an absolute path to a real
# folder, not a link, with no control characters (the output is tab and line
# separated).
usable() {
  case "$1" in /|"$HOME"|"$HOME/"|*[[:cntrl:]]*) return 1 ;; /*) ;; *) return 1 ;; esac
  [ -d "$1" ] && [ ! -L "$1" ]
}

# with_folders <id> <function>: call the function with the cache's usable
# folders, each as its own argument. Measuring, showing and clearing all get
# their folders here, so they always agree, and a space or a * in a path stays
# part of that path. Returns 1 when the cache has no folder, 2 for an unknown id.
with_folders() {
  then_run=$2
  case "$1" in
    npm) set -- "$HOME/.npm/_cacache" "$HOME/.npm/_npx" ;;
    yarn) set -- "$c/yarn" "$HOME/.yarn/berry/cache" ;;
    pnpm) set -- "$d/pnpm/store" "$c/pnpm" ;;
    bun) set -- "$HOME/.bun/install/cache" "$c/bun" "$c/.bun" ;;
    # go and mise can keep their caches anywhere, so ask them where.
    go-build) set -- "$(go env GOCACHE 2>/dev/null)" ;;
    go-mod) set -- "$(go env GOMODCACHE 2>/dev/null)" ;;
    mise) set -- "$(mise cache path 2>/dev/null)" ;;
    uv) set -- "$c/uv" ;;
    pip) set -- "$c/pip" ;;
    composer) set -- "$c/composer" ;;
    node-gyp) set -- "$c/node-gyp" ;;
    yay) set -- "$c/yay" ;;
    paru) set -- "$c/paru" ;;
    chromium) set -- "$c/chromium" ;;
    google-chrome) set -- "$c/google-chrome" ;;
    browsers) set -- "$c/ms-playwright" "$c/puppeteer" "$c/chromium-headless" ;;
    jetbrains) set -- "$c/JetBrains" ;;
    tracker) set -- "$c/tracker3" ;;
    thumbnails) set -- "$c/thumbnails" ;;
    trash) set -- "$d/Trash/files" "$d/Trash/info" ;;
    pacman) set -- "$pacman_dir" ;;
    *) return 2 ;;
  esac
  left=$#
  while [ "$left" -gt 0 ]; do
    folder=$1; shift
    if usable "$folder"; then set -- "$@" "$folder"; fi
    left=$((left - 1))
  done
  [ $# -gt 0 ] || return 1
  "$then_run" "$@"
}

# Names in ~/.cache the list above covers, or that are Omarchy's own: never
# offered, or cleared, as a "dir:" cache.
covered() {
  case "$1" in
    yarn|pnpm|bun|.bun|go-build|mise|uv|pip|composer|node-gyp|yay|paru) return 0 ;;
    chromium|google-chrome|ms-playwright|puppeteer|chromium-headless) return 0 ;;
    JetBrains|tracker3|thumbnails|omarchy|omarchy-everything) return 0 ;;
  esac
  return 1
}

size_of() {
  # du's errors are noise.
  total=0
  for p in "$@"; do
    s=$(nice -n 19 du -s -B1 -- "$p" 2>/dev/null | cut -f1)
    total=$((total + ${s:-0}))
  done
  echo "$total"
}

# One row for the cache in $id, naming every folder a clear would empty.
row() {
  root=0; [ "$id" = pacman ] && root=1
  printf '%s\t%s\t%s' "$id" "$(size_of "$@")" "$root"
  printf '\t%s' "$@"
  printf '\n'
}

list() {
  for id in $ids; do with_folders "$id" row; done
  if command -v docker >/dev/null 2>&1; then
    # Docker measures its own: build cache and images nothing uses.
    timeout 10 docker system df --format '{{.Type}}\t{{.Reclaimable}}' 2>/dev/null | while IFS="$(printf '\t')" read -r type reclaim; do
      case "$type" in
        "Build Cache") printf 'docker-build\t%s\t0\t%s\n' "$(human_to_bytes "$reclaim")" "docker" ;;
        Images) printf 'docker-images\t%s\t0\t%s\n' "$(human_to_bytes "$reclaim")" "docker" ;;
      esac
    done
  fi
  if usable "$journal_dir" && command -v journalctl >/dev/null 2>&1; then
    j=$(journalctl -D "$journal_dir" --disk-usage 2>/dev/null | grep -oE '[0-9.]+[KMGT]' | head -n 1)
    [ -n "$j" ] && printf 'journal\t%s\t1\t%s\n' "$(human_to_bytes "$j")" "$journal_dir"
  fi
  # Folders in ~/.cache the list above doesn't cover, 50 MB and up.
  for other in "$c"/* "$c"/.[!.]*; do
    usable "$other" || continue
    name=${other##*/}
    covered "$name" && continue
    s=$(size_of "$other")
    [ "$s" -ge 52428800 ] && printf 'dir:%s\t%s\t0\t%s\n' "$name" "$s" "$other"
  done
  return 0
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
    usable "$p" || continue
    find "$p" -mindepth 1 -maxdepth 1 -exec rm -rf -- {} + 2>/dev/null
  done
}

in_terminal() {
  omarchy-launch-floating-terminal-with-presentation "$1" >/dev/null 2>&1 &
}

# A list of folders in a form two lists can be compared in. The count comes
# first, so one odd path can never pass for two.
listed() { printf '%s\n' "$#" "$@"; }

changed() { echo "changed: $id" >&2; exit 3; }

# Clear the cache in $id, whose folders are now "$@": only if those are exactly
# the folders the user confirmed. Each way of clearing is held to these same
# folders, and none of them looks its folders up again.
clear_confirmed() {
  [ "$(listed "$@")" = "$confirmed" ] || changed
  case "$id" in
    # Go module files are read-only, and the build cache folder also holds
    # fuzzing data worth keeping: go clears both, told which folder to use.
    go-build) GOCACHE="$1" go clean -cache ;;
    go-mod) GOMODCACHE="$1" go clean -modcache ;;
    docker-build) timeout 300 docker builder prune -f >/dev/null 2>&1 ;;
    docker-images) timeout 300 docker image prune -a -f >/dev/null 2>&1 ;;
    pacman) in_terminal "sudo paccache -c $pacman_dir -rk1 && sudo paccache -c $pacman_dir -ruk0" ;;
    journal) in_terminal "sudo journalctl -D $journal_dir --vacuum-time=2weeks" ;;
    # mise too: its own "cache clear" also deletes things outside this folder.
    *) empty_folders "$@" ;;
  esac
  return 0
}

# clear_one <id> <folder>...: the folders are what the card showed.
clear_one() {
  id=$1; shift
  confirmed=$(listed "$@")
  case "$id" in
    dir:*)
      name=${id#dir:}
      case "$name" in ""|.|..|*/*) echo "refused: $id" >&2; exit 2 ;; esac
      covered "$name" && { echo "refused: $id" >&2; exit 2; }
      usable "$c/$name" || changed
      clear_confirmed "$c/$name"
      return
      ;;
    docker-build|docker-images) clear_confirmed docker; return ;;
    journal) usable "$journal_dir" || changed; clear_confirmed "$journal_dir"; return ;;
  esac
  with_folders "$id" clear_confirmed
  case $? in
    1) changed ;; # none of its folders is left
    2) echo "refused: $id" >&2; exit 2 ;;
  esac
}

case "${1:-}" in
  list) list ;;
  clear) [ $# -ge 3 ] || { echo "refused: clear needs the folders that were confirmed" >&2; exit 2; }
    shift; clear_one "$@" ;;
  *) echo "usage: caches.sh list | clear <id> <folder>..." >&2; exit 2 ;;
esac
