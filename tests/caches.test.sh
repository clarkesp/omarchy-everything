#!/bin/sh
# Tests caches.sh on made-up folders in a temporary home whose path has spaces
# and a *: clearing must empty exactly the listed folders and nothing else.
set -u
script=$(cd "$(dirname "$0")/.." && pwd)/caches.sh
tmp=$(mktemp -d) || exit 1
trap 'rm -rf -- "$tmp"' EXIT
fails=0
check() { if eval "$2"; then echo "ok   $1"; else echo "FAIL $1"; fails=$((fails + 1)); fi; }

# "my home *" splits into "my", "home" and a glob if it is ever left unquoted.
export HOME="$tmp/my home *" XDG_CACHE_HOME="$tmp/my home */c ache" XDG_DATA_HOME="$tmp/my home */da ta"
# Only system tools: no go, mise or docker answering for the real machine.
mkdir -p "$tmp/bin"
for t in sh cat cut du nice find rm grep head awk timeout; do ln -s "$(command -v "$t")" "$tmp/bin/$t"; done
run() { PATH="$tmp/bin" "$tmp/bin/sh" "$script" "$@"; }
fill() { mkdir -p "$1/sub" && echo x > "$1/sub/file" && echo x > "$1/.hidden"; }
emptied() { [ -d "$1" ] && [ -z "$(ls -A "$1")" ]; }

fill "$HOME/.npm/_cacache"; fill "$HOME/.npm/_npx"; fill "$XDG_CACHE_HOME/yarn"; fill "$XDG_CACHE_HOME/pip"
fill "$XDG_CACHE_HOME/odd name *"; fill "$XDG_CACHE_HOME/keep"
# What a split or expanded path would hit.
fill "$tmp/my"; fill "$tmp/my home other"; fill "$tmp/work/home"; fill "$tmp/outside"
ln -s "$tmp/outside" "$XDG_CACHE_HOME/uv"
cd "$tmp/work" || exit 1

tab=$(printf '\t')
out=$(run list)
check "list names every folder of a cache" 'echo "$out" | grep -qF "0$tab$HOME/.npm/_cacache$tab$HOME/.npm/_npx"'
check "list leaves out a linked folder" '! echo "$out" | grep -q "^uv"'
run clear npm
check "clear empties every listed folder" 'emptied "$HOME/.npm/_cacache" && emptied "$HOME/.npm/_npx"'
check "clear leaves other caches alone" '[ -f "$XDG_CACHE_HOME/yarn/sub/file" ] && [ -f "$XDG_CACHE_HOME/pip/sub/file" ]'
run clear "dir:odd name *"
check "clear dir: takes the name literally" 'emptied "$XDG_CACHE_HOME/odd name *" && [ -f "$XDG_CACHE_HOME/keep/sub/file" ]'
run clear uv
check "clear never follows a link" '[ -f "$tmp/outside/sub/file" ]'
for bad in "dir:.." "dir:a/b" "dir:" "dir:yarn" "dir:omarchy" "nonsense" "/etc"; do
  run clear "$bad" 2>/dev/null; code=$?
  check "refuses $bad" '[ "$code" -eq 2 ]'
done
check "folders a split path would hit are untouched" '[ -f "$tmp/my/sub/file" ] && [ -f "$tmp/my home other/sub/file" ] && [ -f "$tmp/work/home/sub/file" ]'
XDG_CACHE_HOME=relative run clear pip
check "a relative XDG path is ignored" '[ -f "$XDG_CACHE_HOME/pip/sub/file" ]'

[ "$fails" -eq 0 ] && echo "all passed" || { echo "$fails failed"; exit 1; }
