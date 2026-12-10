#!/bin/sh
# Every installed package Omarchy Everything can find, by package manager.
# Each section starts with "@manager"; rows are
#   name <TAB> version <TAB> bytes <TAB> reason <TAB> packager <TAB> origin
# reason is "explicit" (you asked for it) or "dependency" where the manager
# knows; packager is who built it (pacman) and origin the repository.
# Read only: nothing is installed, removed or downloaded.
export LC_ALL=C
set -u
tab=$(printf '\t')

dir_size() { nice -n 19 du -s -B1 "$1" 2>/dev/null | cut -f1; }

pacman_rows() {
  command -v pacman >/dev/null 2>&1 || return
  echo "@pacman"
  repos=$(mktemp)
  # Which repository each installed package came from; the rest are AUR or
  # built locally.
  # Written before the pipeline below starts reading it.
  if command -v expac >/dev/null 2>&1; then
    expac -S '%r\t%n' 2>/dev/null > "$repos"
  else
    pacman -Sl 2>/dev/null | awk '{print $1"\t"$2}' > "$repos"
  fi
  if command -v expac >/dev/null 2>&1; then
    expac -Q '%n\t%v\t%m\t%w\t%p' 2>/dev/null
  else
    pacman -Qi 2>/dev/null | awk -F': ' '
      /^Name/ {n=$2} /^Version/ {v=$2} /^Packager/ {p=$2}
      /^Install Reason/ {r = ($2 ~ /Explicitly/) ? "explicit" : "dependency"}
      /^Installed Size/ {
        split($2, a, " "); m = 1
        if (a[2] == "KiB") m = 1024; else if (a[2] == "MiB") m = 1048576; else if (a[2] == "GiB") m = 1073741824
        s = a[1] * m
      }
      /^$/ { if (n != "") printf "%s\t%s\t%.0f\t%s\t%s\n", n, v, s, r, p; n = "" }'
  fi | awk -F'\t' -v OFS='\t' -v foreign="$(command -v yay >/dev/null 2>&1 || command -v paru >/dev/null 2>&1 && echo aur || echo local)" '
    NR == FNR { repo[$2] = $1; next }
    {
      reason = ($4 == "explicit" || $4 == "explicitly installed") ? "explicit" : "dependency"
      print $1, $2, $3, reason, $5, ($1 in repo) ? repo[$1] : foreign
    }' "$repos" -
  rm -f "$repos"
}

mise_rows() {
  root="${MISE_DATA_DIR:-$HOME/.local/share/mise}/installs"
  [ -d "$root" ] || return
  echo "@mise"
  for t in "$root"/*; do
    [ -d "$t" ] || continue
    for v in "$t"/*; do
      # "latest" and "lts" are links to a real version.
      [ -d "$v" ] && [ ! -L "$v" ] || continue
      printf '%s\t%s\t%s\texplicit\t\tmise\n' "$(basename "$t")" "$(basename "$v")" "$(dir_size "$v")"
    done
  done
}

# Packages installed into a node_modules folder: name, version, size.
node_rows() {
  modules="$1"; origin="$2"
  for p in "$modules"/* "$modules"/@*/*; do
    [ -d "$p" ] || continue
    case "$(basename "$p")" in .*|@*) continue ;; esac
    name=${p#"$modules"/}
    version=$(jq -r '.version // ""' "$p/package.json" 2>/dev/null)
    printf '%s\t%s\t%s\texplicit\t\t%s\n' "$name" "$version" "$(dir_size "$p")" "$origin"
  done
}

npm_rows() {
  command -v npm >/dev/null 2>&1 || return
  modules=$(npm root -g 2>/dev/null)
  [ -d "$modules" ] || return
  echo "@npm"
  node_rows "$modules" "npm -g"
}

bun_rows() {
  modules="$HOME/.bun/install/global/node_modules"
  [ -f "$HOME/.bun/install/global/package.json" ] || return
  echo "@bun"
  # Only what was asked for, not everything it pulled in.
  jq -r '.dependencies // {} | keys[]' "$HOME/.bun/install/global/package.json" 2>/dev/null | while read -r name; do
    p="$modules/$name"
    [ -d "$p" ] || continue
    version=$(jq -r '.version // ""' "$p/package.json" 2>/dev/null)
    printf '%s\t%s\t%s\texplicit\t\tbun -g\n' "$name" "$version" "$(dir_size "$p")"
  done
}

uv_rows() {
  root="${XDG_DATA_HOME:-$HOME/.local/share}/uv/tools"
  [ -d "$root" ] || return
  echo "@uv"
  for p in "$root"/*; do
    [ -d "$p" ] || continue
    printf '%s\t\t%s\texplicit\t\tuv tool\n' "$(basename "$p")" "$(dir_size "$p")"
  done
}

bin_rows() {
  section="$1"; dir="$2"; origin="$3"
  [ -d "$dir" ] || return
  echo "@$section"
  for f in "$dir"/*; do
    [ -f "$f" ] || continue
    printf '%s\t\t%s\texplicit\t\t%s\n' "$(basename "$f")" "$(stat -c %s "$f")" "$origin"
  done
}

composer_rows() {
  vendor="${COMPOSER_HOME:-$HOME/.config/composer}/vendor"
  json="${COMPOSER_HOME:-$HOME/.config/composer}/composer.json"
  [ -f "$json" ] || return
  echo "@composer"
  jq -r '.require // {} | to_entries[] | "\(.key)\t\(.value)"' "$json" 2>/dev/null | while IFS="$tab" read -r name version; do
    printf '%s\t%s\t%s\texplicit\t\tcomposer global\n' "$name" "$version" "$(dir_size "$vendor/$name")"
  done
}

gem_rows() {
  for g in "$HOME"/.local/share/gem/ruby/*/gems; do
    [ -d "$g" ] || continue
    echo "@gem"
    for p in "$g"/*; do
      [ -d "$p" ] || continue
      base=$(basename "$p")
      printf '%s\t%s\t%s\texplicit\t\tgem --user\n' "${base%-*}" "${base##*-}" "$(dir_size "$p")"
    done
    return
  done
}

flatpak_rows() {
  command -v flatpak >/dev/null 2>&1 || return
  echo "@flatpak"
  flatpak list --app --columns=application,version,size,origin 2>/dev/null | while IFS="$tab" read -r app version size origin; do
    printf '%s\t%s\t%s\texplicit\t\t%s\n' "$app" "$version" "$size" "$origin"
  done
}

snap_rows() {
  command -v snap >/dev/null 2>&1 || return
  echo "@snap"
  snap list 2>/dev/null | tail -n +2 | while read -r name version _rev _track publisher _rest; do
    printf '%s\t%s\t\texplicit\t%s\tsnap\n' "$name" "$version" "$publisher"
  done
}

pacman_rows
mise_rows
npm_rows
bun_rows
uv_rows
bin_rows go "$HOME/go/bin" "go install"
bin_rows cargo "$HOME/.cargo/bin" "cargo install"
composer_rows
gem_rows
flatpak_rows
snap_rows
