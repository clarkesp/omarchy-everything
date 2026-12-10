#!/bin/sh
# Display names of every installed plugin, read from their manifests:
# id <TAB> name. Omarchy Everything uses them to label the bar's widgets.
# Read only.
export LC_ALL=C
{
  find "${OMARCHY_PATH:-/usr/share/omarchy}/shell/plugins" -name 'manifest.json' -o -name '*.manifest.json' 2>/dev/null
  for d in "${XDG_CONFIG_HOME:-$HOME/.config}/omarchy/plugins"/*/; do
    [ -f "$d/manifest.json" ] && echo "$d/manifest.json"
  done
} | while read -r f; do
  jq -r 'select(.id != null) | [.id, (.barWidget.displayName // .name // .id)] | map(tostring | gsub("[\t\n]"; " ")) | @tsv' "$f" 2>/dev/null
done
