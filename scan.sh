#!/bin/sh
# The deeper looks Omarchy Everything takes only when a card is clicked:
#   scan.sh storage   walk the home folder: biggest folders and files,
#                     every node_modules, developer caches (slow: a minute
#                     or two the first time). The result is also saved to
#                     ~/.cache/omarchy-everything/storage.txt.
#   scan.sh storage-saved   print the last saved storage scan.
#   scan.sh docker    containers, images, volumes and what could be freed.
#   scan.sh browser   Chromium profiles: size, cookie and history counts,
#                     extensions, and which sites keep the most cookies.
#                     Cookie values are never read, only their site names.
#   scan.sh zed       Zed's recent projects and the size of its data.
# Output is "@section" blocks, as in collect.sh. Read only, except the
# storage cache file; no root, no network. Progress goes to stderr.
export LC_ALL=C
set -u
cache_dir="${XDG_CACHE_HOME:-$HOME/.cache}/omarchy-everything"

# Database files stay locked while their app runs, so read a private copy.
copy_db() {
  tmp=$(mktemp -d) || return 1
  for f in "$1" "$1-wal" "$1-shm"; do [ -r "$f" ] && cp "$f" "$tmp/" 2>/dev/null; done
  echo "$tmp/$(basename "$1")"
}

storage() {
  echo "@scanned"; date +%s
  echo "progress folders" >&2
  echo "@folders"
  # One walk gives the home folder's top level and one level inside it.
  nice -n 19 ionice -c3 du -x -B1 -d2 "$HOME" 2>/dev/null | sort -nr | head -n 80

  echo "progress files" >&2
  # A second walk (faster now the first warmed the cache) finds big files
  # and every node_modules, without descending into one.
  list=$(mktemp)
  nice -n 19 ionice -c3 find "$HOME" -xdev \
    \( -type d -name node_modules -prune -printf 'N\t%p\n' \) -o \
    \( -type f -size +100M -printf 'F\t%s\t%p\n' \) 2>/dev/null > "$list"
  echo "@files"
  grep '^F' "$list" | cut -f2- | sort -nr | head -n 30

  echo "progress node_modules" >&2
  echo "@node"
  grep '^N' "$list" | cut -f2- | tr '\n' '\0' | xargs -0 -r nice -n 19 du -s -B1 2>/dev/null | sort -nr
  rm -f "$list"

  echo "progress caches" >&2
  echo "@caches"
  for d in "$HOME/.npm" "$HOME/.cache/yarn" "$HOME/.local/share/pnpm" "$HOME/.bun" \
           "$HOME/.cargo" "$HOME/.rustup" "$HOME/go/pkg" "$HOME/.gradle" "$HOME/.m2" \
           "$HOME/.cache/.bun" "$HOME/.cache/JetBrains" "$HOME/.cache/tracker3" "$HOME/.cache/pip" "$HOME/.cache/go-build" "$HOME/.cache/chromium" \
           "$HOME/.cache/google-chrome" "$HOME/.cache/yay" "$HOME/.cache/paru" \
           "$HOME/.local/share/Trash" "/var/cache/pacman/pkg"; do
    [ -d "$d" ] && du -s -B1 "$d" 2>/dev/null
  done | sort -nr
}

docker_scan() {
  command -v docker >/dev/null 2>&1 || { echo "@missing"; return; }
  echo "@df"; timeout 10 docker system df --format '{{.Type}}\t{{.TotalCount}}\t{{.Active}}\t{{.Size}}\t{{.Reclaimable}}' 2>/dev/null
  echo "@containers"; timeout 5 docker ps -a --format '{{.Names}}\t{{.Image}}\t{{.State}}\t{{.Status}}' 2>/dev/null | head -n 40
  echo "@images"; timeout 5 docker images --format '{{.Repository}}:{{.Tag}}\t{{.Size}}\t{{.CreatedSince}}' 2>/dev/null | head -n 40
  echo "@volumes"; timeout 5 docker volume ls --format '{{.Name}}\t{{.Driver}}' 2>/dev/null | head -n 40
}

browser() {
  root="$HOME/.config/chromium"
  [ -r "$root/Local State" ] || { echo "@missing"; return; }
  echo "@cache"; du -s -B1 "$HOME/.cache/chromium" 2>/dev/null | cut -f1
  echo "@profiles"
  jq -r '.profile.info_cache // {} | to_entries[] | "\(.key)\t\(.value.name // "")"' "$root/Local State" 2>/dev/null |
  while IFS="$(printf '\t')" read -r dir name; do
    p="$root/$dir"
    [ -d "$p" ] || continue
    size=$(du -s -B1 "$p" 2>/dev/null | cut -f1)
    cookies=""; sites=""; history=""
    if [ -r "$p/Cookies" ]; then
      db=$(copy_db "$p/Cookies")
      cookies=$(sqlite3 -readonly "$db" "select count(*) from cookies" 2>/dev/null)
      sites=$(sqlite3 -readonly "$db" "select count(distinct host_key) from cookies" 2>/dev/null)
      rm -rf "$(dirname "$db")"
    fi
    if [ -r "$p/History" ]; then
      db=$(copy_db "$p/History")
      history=$(sqlite3 -readonly "$db" "select count(*) from urls" 2>/dev/null)
      rm -rf "$(dirname "$db")"
    fi
    extensions=$(find "$p/Extensions" -mindepth 1 -maxdepth 1 -type d 2>/dev/null | wc -l)
    printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$dir" "$name" "$size" "$cookies" "$sites" "$history" "$extensions"
  done

  # Which sites keep the most cookies, all profiles together: names only.
  echo "@cookiesites"
  for c in "$root"/*/Cookies; do
    [ -r "$c" ] || continue
    db=$(copy_db "$c")
    sqlite3 -readonly -separator "$(printf '\t')" "$db" "select host_key, count(*) from cookies group by host_key" 2>/dev/null
    rm -rf "$(dirname "$db")"
  done | awk -F'\t' '{ sub(/^\./, "", $1); n[$1] += $2 } END { for (h in n) printf "%s\t%d\n", h, n[h] }' | sort -t"$(printf '\t')" -k2 -nr | head -n 25
}

zed() {
  data="$HOME/.local/share/zed"
  [ -d "$data" ] || { echo "@missing"; return; }
  echo "@data"
  for d in "$data"/* "$HOME/.cache/zed" "$HOME/.config/zed"; do
    [ -d "$d" ] && du -s -B1 "$d" 2>/dev/null
  done | sort -nr
  echo "@recent"
  db=$(ls -d "$data"/db/*-stable/db.sqlite 2>/dev/null | head -n 1)
  if [ -n "$db" ]; then
    copy=$(copy_db "$db")
    sqlite3 -readonly -separator "$(printf '\t')" "$copy" \
      "select timestamp, replace(paths, char(10), ' + ') from workspaces where paths is not null and paths != '' order by timestamp desc limit 20" 2>/dev/null
    rm -rf "$(dirname "$copy")"
  fi
}

case "${1:-}" in
  storage) mkdir -p "$cache_dir"; storage | tee "$cache_dir/storage.txt.new" && mv "$cache_dir/storage.txt.new" "$cache_dir/storage.txt" ;;
  storage-saved) cat "$cache_dir/storage.txt" 2>/dev/null ;;
  docker) docker_scan ;;
  browser) browser ;;
  zed) zed ;;
  *) echo "usage: scan.sh storage|storage-saved|docker|browser|zed" >&2; exit 2 ;;
esac
