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
run clear npm "$HOME/.npm/_cacache" "$HOME/.npm/_npx"
check "clear empties every listed folder" 'emptied "$HOME/.npm/_cacache" && emptied "$HOME/.npm/_npx"'
check "clear leaves other caches alone" '[ -f "$XDG_CACHE_HOME/yarn/sub/file" ] && [ -f "$XDG_CACHE_HOME/pip/sub/file" ]'
run clear "dir:odd name *" "$XDG_CACHE_HOME/odd name *"
check "clear dir: takes the name literally" 'emptied "$XDG_CACHE_HOME/odd name *" && [ -f "$XDG_CACHE_HOME/keep/sub/file" ]'
run clear uv "$XDG_CACHE_HOME/uv" 2>/dev/null
check "clear never follows a link" '[ -f "$tmp/outside/sub/file" ]'
for bad in "dir:.." "dir:a/b" "dir:" "dir:yarn" "dir:omarchy" "nonsense" "/etc"; do
  run clear "$bad" "$XDG_CACHE_HOME/keep" 2>/dev/null; code=$?
  check "refuses $bad" '[ "$code" -eq 2 ]'
done
check "folders a split path would hit are untouched" '[ -f "$tmp/my/sub/file" ] && [ -f "$tmp/my home other/sub/file" ] && [ -f "$tmp/work/home/sub/file" ]'
XDG_CACHE_HOME=relative run clear pip "$XDG_CACHE_HOME/pip" 2>/dev/null
check "a relative XDG path is ignored" '[ -f "$XDG_CACHE_HOME/pip/sub/file" ]'

# A clear is bound to the folders that were shown and confirmed.
refuses_changed() { # <what> <folder that must survive> <clear arguments>...
  what=$1; kept=$2; shift 2
  run clear "$@" 2>/dev/null; code=$?
  check "$what" '[ "$code" -eq 3 ] && [ -f "$kept/sub/file" ]'
}
y="$XDG_CACHE_HOME/yarn"; berry="$HOME/.yarn/berry/cache"
fill "$berry" # appears after the card showed only $y
refuses_changed "a folder that appeared since is not cleared" "$berry" yarn "$y"
check "nor is the one that was shown" '[ -f "$y/sub/file" ]'
refuses_changed "folders in another order do not match" "$y" yarn "$berry" "$y"
refuses_changed "two folders sent as one path do not match" "$y" yarn "$y
$berry"
refuses_changed "a folder that is not the cache's is not cleared" "$tmp/outside" yarn "$tmp/outside"
refuses_changed "dir: needs its own folder" "$XDG_CACHE_HOME/keep" "dir:keep" "$y"
run clear yarn 2>/dev/null; code=$?
check "refuses a clear with no confirmed folders" '[ "$code" -eq 2 ] && [ -f "$y/sub/file" ]'
run clear yarn "$y" "$berry"
check "clears once the new folder is confirmed too" 'emptied "$y" && emptied "$berry"'
refuses_changed "a folder that is gone does not match" "$tmp/outside" paru "$XDG_CACHE_HOME/paru"

# Stand-ins for go and mise: they answer from a file, and go logs its cleaning.
cat > "$tmp/bin/go" <<'EOF'
#!/bin/sh
case "$1 $2" in
  "env GOCACHE") cat "$STUB/gocache" ;;
  "env GOMODCACHE") cat "$STUB/gomod" ;;
  clean*) echo "$2 ${GOCACHE:-}|${GOMODCACHE:-}" >> "$STUB/log" ;;
esac
EOF
cat > "$tmp/bin/mise" <<'EOF'
#!/bin/sh
case "$*" in "cache path") cat "$STUB/mise" ;; *) echo "mise $*" >> "$STUB/log" ;; esac
EOF
chmod +x "$tmp/bin/go" "$tmp/bin/mise"
export STUB="$tmp"; unset GOCACHE GOMODCACHE
for t in old new; do fill "$tmp/$t go"; fill "$tmp/$t mod"; fill "$tmp/$t mise"; done
: > "$tmp/log"
echo "$tmp/new go" > "$tmp/gocache"; echo "$tmp/new mod" > "$tmp/gomod"; echo "$tmp/new mise" > "$tmp/mise"
refuses_changed "a moved Go build cache is not cleared" "$tmp/new go" go-build "$tmp/old go"
refuses_changed "a moved Go module cache is not cleared" "$tmp/new mod" go-mod "$tmp/old mod"
refuses_changed "a moved mise cache is not cleared" "$tmp/new mise" mise "$tmp/old mise"
check "no cleaner ran for a moved cache" '[ ! -s "$tmp/log" ]'
run clear go-build "$tmp/new go"; run clear go-mod "$tmp/new mod"; run clear mise "$tmp/new mise"
check "go is told to clean the confirmed folders" '[ "$(cat "$tmp/log")" = "-cache $tmp/new go|
-modcache |$tmp/new mod" ]'
check "mise: only the confirmed folder is emptied" 'emptied "$tmp/new mise" && [ -f "$tmp/old mise/sub/file" ]'

[ "$fails" -eq 0 ] && echo "all passed" || { echo "$fails failed"; exit 1; }
