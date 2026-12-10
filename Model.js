// Pure helpers for Omarchy Everything: they turn the text collect.sh prints
// into numbers the panel shows. Nothing here touches files or the shell, so
// tests/model.test.mjs runs it as it is.
//
// collect.sh output is treated as untrusted: every string is cut to a fixed
// length and every list to a fixed size before the panel sees it.

var maxLabel = 64
var maxRows = 16
var historyLength = 60

function clean(value) {
  return String(value === undefined || value === null ? "" : value).replace(/[\u0000-\u001f\u007f]/g, " ").trim().slice(0, maxLabel)
}

function num(value, fallback) {
  var n = Number(value)
  return isFinite(n) ? n : (fallback === undefined ? 0 : fallback)
}

// "@name" lines start sections; everything up to the next one belongs to it.
function sections(text) {
  var out = {}
  var current = null
  var lines = String(text || "").split("\n")
  for (var i = 0; i < lines.length; i++) {
    var line = lines[i]
    if (line.charAt(0) === "@") {
      current = line.slice(1).trim()
      out[current] = []
    } else if (current !== null && line.trim() !== "") {
      out[current].push(line)
    }
  }
  return out
}

function words(line) {
  return String(line).trim().split(/\s+/)
}

// /proc/stat cpu lines: busy and total jiffies per CPU, "cpu" first.
function cpuTimes(lines) {
  var out = []
  for (var i = 0; i < (lines || []).length; i++) {
    var w = words(lines[i])
    if (w[0].indexOf("cpu") !== 0) continue
    var total = 0
    for (var j = 1; j < w.length && j <= 8; j++) total += num(w[j])
    var idle = num(w[4]) + num(w[5])
    out.push({ name: w[0], busy: total - idle, total: total })
  }
  return out
}

function cpuUsage(prev, cur) {
  var result = { total: -1, cores: [] }
  if (!prev || !cur || prev.length !== cur.length) return result
  for (var i = 0; i < cur.length; i++) {
    var dt = cur[i].total - prev[i].total
    var pct = dt > 0 ? Math.max(0, Math.min(100, (cur[i].busy - prev[i].busy) * 100 / dt)) : 0
    if (i === 0) result.total = pct
    else result.cores.push(pct)
  }
  return result
}

// /proc/meminfo, in bytes.
function memory(lines) {
  var kb = {}
  for (var i = 0; i < (lines || []).length; i++) {
    var m = /^(\w+):\s+(\d+)/.exec(lines[i])
    if (m) kb[m[1]] = num(m[2]) * 1024
  }
  var total = kb.MemTotal || 0
  var available = kb.MemAvailable !== undefined ? kb.MemAvailable : (kb.MemFree || 0)
  return {
    total: total,
    used: Math.max(0, total - available),
    available: available,
    cached: (kb.Cached || 0) + (kb.Buffers || 0),
    swapTotal: kb.SwapTotal || 0,
    swapUsed: Math.max(0, (kb.SwapTotal || 0) - (kb.SwapFree || 0))
  }
}

// /proc/net/dev: received and sent bytes per interface.
function netCounters(lines) {
  var out = {}
  for (var i = 0; i < (lines || []).length; i++) {
    var parts = String(lines[i]).split(":")
    if (parts.length < 2) continue
    var name = clean(parts[0])
    var w = words(parts.slice(1).join(":"))
    out[name] = { rx: num(w[0]), tx: num(w[8]) }
  }
  return out
}

// Virtual interfaces are left out unless they carry an address the user
// would recognise; lo never shows.
function interestingInterface(name) {
  return name !== "lo" && !/^(veth|br-|docker|virbr|tun|tap)/.test(name)
}

function rates(prev, cur, seconds) {
  var out = []
  if (!prev || !cur || !(seconds > 0)) return out
  for (var name in cur) {
    if (!prev[name]) continue
    out.push({
      name: name,
      a: Math.max(0, (cur[name].a !== undefined ? cur[name].a - prev[name].a : cur[name].rx - prev[name].rx) / seconds),
      b: Math.max(0, (cur[name].b !== undefined ? cur[name].b - prev[name].b : cur[name].tx - prev[name].tx) / seconds)
    })
  }
  return out
}

function networks(prev, cur, seconds, addresses) {
  var list = rates(prev, cur, seconds).filter(function(r) {
    return interestingInterface(r.name) && (addresses[r.name] || r.a > 0 || r.b > 0)
  }).map(function(r) {
    return { name: r.name, down: r.a, up: r.b, address: addresses[r.name] || "" }
  })
  list.sort(function(x, y) { return (y.down + y.up) - (x.down + x.up) || x.name.localeCompare(y.name) })
  return list.slice(0, maxRows)
}

// `ip -o addr` rows: interface, family, address/prefix. IPv4 first.
function addresses(lines) {
  var out = {}
  for (var i = 0; i < (lines || []).length; i++) {
    var w = String(lines[i]).split("\t")
    if (w.length < 3) continue
    var name = clean(w[0])
    var addr = clean(w[2]).split("/")[0]
    if (!out[name] || (w[1] === "inet" && out[name].indexOf(":") >= 0)) out[name] = addr
  }
  return out
}

// /proc/diskstats: sectors (512 bytes) read and written, whole disks only.
function diskCounters(lines) {
  var out = {}
  for (var i = 0; i < (lines || []).length; i++) {
    var w = words(lines[i])
    var name = w[2] || ""
    if (!/^(nvme\d+n\d+|sd[a-z]+|vd[a-z]+|hd[a-z]+|mmcblk\d+)$/.test(name)) continue
    out[name] = { a: num(w[5]) * 512, b: num(w[9]) * 512 }
  }
  return out
}

function disks(prev, cur, seconds) {
  return rates(prev, cur, seconds).map(function(r) {
    return { name: r.name, read: r.a, write: r.b }
  }).sort(function(x, y) { return x.name.localeCompare(y.name) }).slice(0, maxRows)
}

// df -P -B1 rows. One filesystem mounted in several places (btrfs
// subvolumes) shows once, at its shortest mount point.
function filesystems(lines) {
  var byDevice = {}
  for (var i = 0; i < (lines || []).length; i++) {
    var w = words(lines[i])
    if (w.length < 6) continue
    var device = clean(w[0])
    var mount = clean(w.slice(5).join(" "))
    var fs = { device: device, mount: mount, size: num(w[1]), used: num(w[2]), free: num(w[3]) }
    if (!(fs.size > 0)) continue
    var key = device + ":" + fs.size
    if (!byDevice[key] || mount.length < byDevice[key].mount.length) byDevice[key] = fs
  }
  var list = []
  for (var k in byDevice) list.push(byDevice[k])
  list.sort(function(a, b) { return a.mount.localeCompare(b.mount) })
  return list.slice(0, maxRows)
}

// hwmon rows: chip, label, millidegrees.
function temperatures(lines) {
  var out = []
  for (var i = 0; i < (lines || []).length; i++) {
    var w = String(lines[i]).split("\t")
    if (w.length < 3) continue
    var c = num(w[2], NaN) / 1000
    if (!isFinite(c) || c <= -40 || c >= 150) continue
    out.push({ chip: clean(w[0]), label: clean(w[1]), celsius: c })
  }
  return out.slice(0, 32)
}

// The number people mean by "CPU temperature": the package sensor (Intel
// coretemp "Package id 0", AMD k10temp "Tctl"), else the hottest core.
function cpuTemperature(temps) {
  var hottest = -1
  for (var i = 0; i < temps.length; i++) {
    var t = temps[i]
    if ((t.chip === "coretemp" && /^Package/.test(t.label)) || (t.chip === "k10temp" && (t.label === "Tctl" || t.label === "Tdie")))
      return t.celsius
    if (t.chip === "coretemp" || t.chip === "k10temp" || t.chip === "zenpower") hottest = Math.max(hottest, t.celsius)
  }
  return hottest
}

// The sensors grouped by chip, hottest first, for the temperatures card.
function temperatureGroups(temps) {
  var groups = {}
  var order = []
  for (var i = 0; i < temps.length; i++) {
    var t = temps[i]
    if (!groups[t.chip]) { groups[t.chip] = { chip: t.chip, max: -999, sensors: [] }; order.push(t.chip) }
    groups[t.chip].sensors.push(t)
    groups[t.chip].max = Math.max(groups[t.chip].max, t.celsius)
  }
  return order.map(function(c) { return groups[c] }).sort(function(a, b) { return b.max - a.max })
}

function fans(lines) {
  return (lines || []).map(function(l) {
    var w = String(l).split("\t")
    return { chip: clean(w[0]), rpm: num(w[1], -1) }
  }).filter(function(f) { return f.rpm >= 0 }).slice(0, maxRows)
}

// scaling_cur_freq per policy, kHz, to average and fastest MHz.
function frequency(lines) {
  var values = (lines || []).map(function(l) { return num(l, NaN) / 1000 }).filter(isFinite)
  if (values.length === 0) return { average: -1, max: -1 }
  var sum = 0, max = 0
  for (var i = 0; i < values.length; i++) { sum += values[i]; max = Math.max(max, values[i]) }
  return { average: sum / values.length, max: max }
}

function gpus(lines) {
  return (lines || []).map(function(l) {
    var w = String(l).split("\t")
    return { card: clean(w[0]), driver: clean(w[1]), mhz: num(w[2], -1), maxMhz: num(w[3], -1), busy: num(w[4], -1) }
  }).filter(function(g) { return g.driver !== "" }).slice(0, 4)
}

function batteries(lines) {
  return (lines || []).map(function(l) {
    var w = String(l).split("\t")
    return { name: clean(w[0]), percent: num(w[1], -1), status: clean(w[2]) }
  }).filter(function(b) { return b.percent >= 0 }).slice(0, 4)
}

// busctl prints: s "balanced"
function profile(lines) {
  var m = /"([a-z-]+)"/.exec((lines || []).join(" "))
  return m ? m[1] : ""
}

// The CPU Boss service's status, if it is installed and running.
function cpuBoss(lines, nowMs) {
  try {
    var s = JSON.parse((lines || []).join("\n") || "null")
    if (!s || typeof s !== "object" || Array.isArray(s)) return null
    if (typeof s.updated !== "number" || nowMs - s.updated > 6000) return null
    return {
      guard: s.guard === true,
      holding: s.holding === true,
      tempLimit: num(s.tempLimit, 0),
      power: num(s.power, -1),
      powerCap: num(s.appliedPowerLimit, -1),
      throttles: num(s.throttles, -1)
    }
  } catch (e) {
    return null
  }
}

function processes(lines) {
  return (lines || []).map(function(l) {
    var w = words(l)
    return { pid: num(w[0]), cpu: num(w[1]), mem: num(w[2]), rss: num(w[3]) * 1024, name: clean(w.slice(4).join(" ")) }
  }).filter(function(p) { return p.pid > 0 && p.name !== "" }).slice(0, 10)
}

function keyValues(lines) {
  var out = {}
  for (var i = 0; i < (lines || []).length; i++) {
    var w = String(lines[i]).split("\t")
    if (w.length >= 2) out[clean(w[0])] = clean(w.slice(1).join(" "))
  }
  return out
}

function containers(lines) {
  return (lines || []).map(function(l) {
    var w = String(l).split("\t")
    return { name: clean(w[0]), status: clean(w[1]) }
  }).filter(function(c) { return c.name !== "" }).slice(0, 12)
}

function failedUnits(lines) {
  return (lines || []).map(clean).filter(function(u) { return u !== "" }).slice(0, maxRows)
}

function uptimeSeconds(lines) {
  return num(words((lines || [""])[0] || "")[0], -1)
}

function loadAverage(lines) {
  var w = words((lines || [""])[0] || "")
  return [num(w[0], -1), num(w[1], -1), num(w[2], -1)]
}

// A rolling window for the sparklines; returns a new array so QML notices.
function pushHistory(list, value) {
  var next = (list || []).slice(Math.max(0, (list || []).length - historyLength + 1))
  next.push(isFinite(value) ? value : 0)
  return next
}

// Bytes to the unit that keeps the number short: [value, unit].
function bytes(n) {
  var units = ["B", "KB", "MB", "GB", "TB"]
  var v = Math.max(0, num(n))
  var i = 0
  while (v >= 1024 && i < units.length - 1) { v /= 1024; i++ }
  return [v, units[i]]
}

function decimalsFor(value) {
  return value >= 100 || value === Math.round(value) ? 0 : 1
}

// Days, hours and minutes, for "up 3d 4h".
function uptimeParts(seconds) {
  var s = Math.max(0, Math.floor(num(seconds)))
  return { days: Math.floor(s / 86400), hours: Math.floor(s % 86400 / 3600), minutes: Math.floor(s % 3600 / 60) }
}

function clamp(v, lo, hi) {
  return Math.max(lo, Math.min(hi, v))
}
