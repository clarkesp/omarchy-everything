#!/bin/sh
# One snapshot of the machine's vitals, read only, for Omarchy Everything.
# Each section starts with a line "@name"; Model.js parses them. It reads
# /proc and /sys and runs a few standard tools; it takes no arguments from
# the shell except "slow", which adds the parts worth checking less often.
# Nothing here needs root, writes anything, or touches the network.
export LC_ALL=C

echo "@stat"; grep '^cpu' /proc/stat
echo "@mem"; cat /proc/meminfo
echo "@load"; cat /proc/loadavg
echo "@uptime"; cat /proc/uptime
echo "@net"; tail -n +3 /proc/net/dev
echo "@disk"; cat /proc/diskstats
echo "@freq"; cat /sys/devices/system/cpu/cpufreq/policy*/scaling_cur_freq 2>/dev/null

echo "@temp"
for h in /sys/class/hwmon/hwmon*; do
  [ -r "$h/name" ] || continue
  name=$(cat "$h/name")
  for t in "$h"/temp*_input; do
    [ -r "$t" ] || continue
    base=${t%_input}
    label=$(cat "${base}_label" 2>/dev/null || basename "$base")
    printf '%s\t%s\t%s\n' "$name" "$label" "$(cat "$t" 2>/dev/null)"
  done
done

echo "@fan"
for f in /sys/class/hwmon/hwmon*/fan*_input; do
  [ -r "$f" ] || continue
  printf '%s\t%s\n' "$(cat "$(dirname "$f")/name")" "$(cat "$f" 2>/dev/null)"
done

echo "@gpu"
for c in /sys/class/drm/card[0-9]; do
  [ -d "$c/device" ] || continue
  cur=$(cat "$c/gt_cur_freq_mhz" 2>/dev/null || cat "$c/device/pp_dpm_sclk" 2>/dev/null | grep '\*' | grep -o '[0-9]*Mhz' | tr -d 'Mhz')
  max=$(cat "$c/gt_max_freq_mhz" 2>/dev/null)
  busy=$(cat "$c/device/gpu_busy_percent" 2>/dev/null)
  driver=$(basename "$(readlink "$c/device/driver" 2>/dev/null)")
  printf '%s\t%s\t%s\t%s\t%s\n' "$(basename "$c")" "$driver" "$cur" "$max" "$busy"
done

echo "@battery"
for b in /sys/class/power_supply/*; do
  [ "$(cat "$b/type" 2>/dev/null)" = "Battery" ] || continue
  printf '%s\t%s\t%s\n' "$(basename "$b")" "$(cat "$b/capacity" 2>/dev/null)" "$(cat "$b/status" 2>/dev/null)"
done

echo "@profile"
busctl get-property org.freedesktop.UPower.PowerProfiles /org/freedesktop/UPower/PowerProfiles \
  org.freedesktop.UPower.PowerProfiles ActiveProfile 2>/dev/null

echo "@cpuboss"; cat /run/cpu-boss/status.json 2>/dev/null; echo

echo "@df"; df -P -B1 -x tmpfs -x devtmpfs -x efivarfs -x overlay -x squashfs 2>/dev/null | tail -n +2
echo "@ip"; ip -o addr show scope global 2>/dev/null | awk '{print $2"\t"$3"\t"$4}'
# Every process's counters (CPU ticks, memory), for the busiest lists and
# per-app totals. "@self" lets the panel leave this script out: it is busy
# only while it runs.
echo "@self"; echo $$
echo "@procs"; cat /proc/[0-9]*/stat 2>/dev/null

echo "@volume"; wpctl get-volume @DEFAULT_AUDIO_SINK@ 2>/dev/null
echo "@mic"; wpctl get-volume @DEFAULT_AUDIO_SOURCE@ 2>/dev/null

if [ "${1:-}" = "slow" ]; then
  echo "@info"
  printf 'host\t%s\n' "$(cat /etc/hostname 2>/dev/null)"
  printf 'kernel\t%s\n' "$(uname -r)"
  printf 'omarchy\t%s\n' "$(omarchy version 2>/dev/null | head -n 1)"
  printf 'os\t%s\n' "$(. /etc/os-release 2>/dev/null; echo "$PRETTY_NAME")"
  printf 'cpu\t%s\n' "$(grep -m1 'model name' /proc/cpuinfo | cut -d: -f2- | sed 's/^ *//')"
  printf 'threads\t%s\n' "$(nproc)"
  # Each process's fair share of memory (PSS): shared pages split between
  # the processes sharing them, so Chromium's 40 processes add up to what it
  # really uses. Readable for your own processes only.
  echo "@pss"; grep -H '^Pss:' /proc/[0-9]*/smaps_rollup 2>/dev/null
  echo "@windows"
  hyprctl clients -j 2>/dev/null | jq -r '.[] | [.workspace.id, .workspace.name, .class, .title] | map(tostring | gsub("[\t\n]"; " ")) | @tsv' 2>/dev/null | head -n 60
  echo "@brightness"; brightnessctl -m -c backlight 2>/dev/null | head -n 1
  echo "@connections"; nmcli -t -f NAME,TYPE,DEVICE connection show --active 2>/dev/null
  echo "@wireless"; tail -n +3 /proc/net/wireless 2>/dev/null
  echo "@btpower"; timeout 1 bluetoothctl show 2>/dev/null | grep -m1 Powered
  echo "@bluetooth"; timeout 1 bluetoothctl devices Connected 2>/dev/null | head -n 8
  # Updates pacman already knows about from its last sync; no network.
  echo "@updates"; pacman -Qu 2>/dev/null | wc -l
  # Running containers only: cheap. Disk use makes Docker measure every
  # image, so scan.sh asks for that once when the panel opens.
  echo "@docker"
  if command -v docker >/dev/null 2>&1; then
    timeout 2 docker ps --format '{{.Names}}\t{{.Status}}' 2>/dev/null | head -n 12
  fi
  echo "@failed"
  systemctl --failed --no-legend --plain 2>/dev/null | awk '{print $1}' | head -n 8
  systemctl --user --failed --no-legend --plain 2>/dev/null | awk '{print "user:"$1}' | head -n 8
fi
