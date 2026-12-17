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

// ---------- Added for the detail views ----------

// "bytes<TAB>path" rows (du, find), newest scan first. Paths under home
// show as ~/...
function tidyPath(path, home, max) {
  var p = String(path || "").replace(/[\u0000-\u001f\u007f]/g, " ")
  if (home && (p === home || p.indexOf(home + "/") === 0)) p = "~" + p.slice(home.length)
  return p.slice(0, max || 240)
}

function sizeRows(lines, home, limit) {
  var out = []
  for (var i = 0; i < (lines || []).length; i++) {
    var tab = String(lines[i]).indexOf("\t")
    if (tab < 0) continue
    var size = num(String(lines[i]).slice(0, tab), -1)
    var path = String(lines[i]).slice(tab + 1)
    if (size < 0 || path === "") continue
    out.push({ size: size, path: path, label: tidyPath(path, home) })
  }
  out.sort(function(a, b) { return b.size - a.size })
  return out.slice(0, limit || 30)
}

function depthUnder(path, home) {
  if (path === home) return 0
  return String(path).slice(home.length).split("/").length - 1
}

// The storage scan: home folder top level, the biggest folders one level
// inside, big files, every node_modules and developer caches.
function storageScan(s, home) {
  if (!s || s.scanned === undefined) return null
  var folders = sizeRows(s.folders, home, 200)
  var total = 0
  var top = [], inner = []
  for (var i = 0; i < folders.length; i++) {
    var d = depthUnder(folders[i].path, home)
    if (d === 0) total = folders[i].size
    else if (d === 1) top.push(folders[i])
    else if (d === 2) inner.push(folders[i])
  }
  var node = sizeRows(s.node, home, 500)
  var nodeTotal = 0
  for (var j = 0; j < node.length; j++) nodeTotal += node[j].size
  // node_modules found but too many to size are still counted.
  return {
    scanned: num((s.scanned || [])[0], 0) * 1000,
    total: total,
    top: top.slice(0, 15),
    inner: inner.slice(0, 20),
    files: sizeRows(s.files, home, 25),
    node: node.slice(0, 40),
    nodeCount: node.length,
    nodeTotal: nodeTotal,
    caches: sizeRows(s.caches, home, 20)
  }
}

// Tab-separated rows into objects. Fields named "path" or "paths" keep up
// to 400 characters, so a long path still opens the right folder.
function tabRows(lines, fields, limit) {
  var out = []
  for (var i = 0; i < (lines || []).length && out.length < (limit || 40); i++) {
    var w = String(lines[i]).split("\t")
    if (w.length < fields.length) continue
    var row = {}
    for (var k = 0; k < fields.length; k++) {
      var long = fields[k] === "path" || fields[k] === "paths"
      row[fields[k]] = long ? String(w[k]).replace(/[\u0000-\u001f\u007f]/g, " ").trim().slice(0, 400) : clean(w[k])
    }
    out.push(row)
  }
  return out
}

function dockerScan(s) {
  if (!s || s.missing !== undefined) return null
  return {
    usage: tabRows(s.df, ["type", "total", "active", "size", "reclaimable"], 8),
    containers: tabRows(s.containers, ["name", "image", "state", "status"]),
    images: tabRows(s.images, ["name", "size", "created"]),
    volumes: tabRows(s.volumes, ["name", "driver"])
  }
}

function browserScan(s) {
  if (!s || s.missing !== undefined) return null
  var profiles = tabRows(s.profiles, ["dir", "name", "size", "cookies", "sites", "history", "extensions"], 40).map(function(p) {
    return { dir: p.dir, name: p.name || p.dir, size: num(p.size), cookies: num(p.cookies, -1), sites: num(p.sites, -1), history: num(p.history, -1), extensions: num(p.extensions, -1) }
  })
  profiles.sort(function(a, b) { return b.size - a.size })
  var total = 0
  for (var i = 0; i < profiles.length; i++) total += profiles[i].size
  return {
    cache: num((s.cache || [])[0], 0),
    profiles: profiles,
    profilesTotal: total,
    cookieSites: tabRows(s.cookiesites, ["site", "count"], 25).map(function(c) { return { site: c.site, count: num(c.count) } })
  }
}

function zedScan(s, home) {
  if (!s || s.missing !== undefined) return null
  return {
    data: sizeRows(s.data, home, 20),
    recent: tabRows(s.recent, ["when", "paths"], 20).map(function(r) {
      var first = String(r.paths).split(" + ")[0]
      return { when: r.when, path: first, label: String(r.paths).split(" + ").map(function(x) { return tidyPath(x, home) }).join(" + ") }
    })
  }
}

// /proc/[pid]/stat lines: "pid (name) state ppid ... utime stime ... rss".
// The name can hold spaces and brackets, so the fields count from the last
// ")". Returns pid -> { pid, ppid, name, ticks, rssPages }.
function procStats(lines) {
  var out = {}
  var n = 0
  for (var i = 0; i < (lines || []).length && n < 4000; i++) {
    var line = String(lines[i])
    var open = line.indexOf("(")
    var close = line.lastIndexOf(")")
    if (open < 0 || close < open) continue
    var f = line.slice(close + 2).split(" ")
    var pid = num(line.slice(0, open))
    if (!(pid > 0) || f.length < 22) continue
    out[pid] = { pid: pid, ppid: num(f[1]), name: clean(line.slice(open + 1, close)), ticks: num(f[11]) + num(f[12]), rssPages: num(f[21]) }
    n++
  }
  return out
}

// grep -H output: "/proc/123/smaps_rollup:Pss:   4567 kB" -> pid -> bytes.
function pssMap(lines) {
  var out = {}
  for (var i = 0; i < (lines || []).length; i++) {
    var m = /^\/proc\/(\d+)\/smaps_rollup:Pss:\s+(\d+)/.exec(String(lines[i]))
    if (m) out[m[1]] = num(m[2]) * 1024
  }
  return out
}

// One row per process with its CPU use since the previous snapshot (percent
// of one core, as top shows it) and its memory: the fair share when known,
// else resident size. selfPid and its children (the collector) are left out.
function processTable(prev, cur, seconds, pss, selfPid, ticksPerSecond, pageSize) {
  var hz = ticksPerSecond || 100
  var page = pageSize || 4096
  var out = []
  for (var key in cur) {
    var p = cur[key]
    if (p.pid === selfPid || p.ppid === selfPid) continue
    var before = prev ? prev[key] : null
    var cpu = before && seconds > 0 ? Math.max(0, (p.ticks - before.ticks) * 100 / (hz * seconds)) : 0
    var mem = pss && pss[key] !== undefined ? pss[key] : p.rssPages * page
    out.push({ pid: p.pid, ppid: p.ppid, name: p.name, cpu: cpu, rss: mem })
  }
  return out
}

function topBy(table, key, limit) {
  return table.slice().sort(function(a, b) { return b[key] - a[key] }).slice(0, limit || 10)
}

// Processes grouped by name: chromium's 40 processes become one row.
function groupedByName(table, limit) {
  var byName = {}
  for (var i = 0; i < table.length; i++) {
    var p = table[i]
    var g = byName[p.name] || (byName[p.name] = { name: p.name, count: 0, rss: 0, cpu: 0 })
    g.count++; g.rss += p.rss; g.cpu += p.cpu
  }
  var list = []
  for (var n in byName) list.push(byName[n])
  list.sort(function(a, b) { return b.rss - a.rss })
  return list.slice(0, limit || 20)
}

// An app and everything it started (Zed's language servers, Chromium's
// renderers). Roots are processes whose name matches; children follow.
function appTree(table, pattern) {
  var children = {}
  for (var i = 0; i < table.length; i++) (children[table[i].ppid] = children[table[i].ppid] || []).push(table[i])
  var seen = {}
  var members = []
  function add(p, depth) {
    if (seen[p.pid] || members.length > 300) return
    seen[p.pid] = true
    members.push({ pid: p.pid, name: p.name, rss: p.rss, cpu: p.cpu, depth: depth })
    var kids = children[p.pid] || []
    for (var k = 0; k < kids.length; k++) add(kids[k], depth + 1)
  }
  for (var j = 0; j < table.length; j++) {
    var p = table[j]
    if (pattern.test(p.name) && !(seen[p.ppid])) {
      var parent = null
      for (var m = 0; m < table.length; m++) if (table[m].pid === p.ppid) { parent = table[m]; break }
      if (!parent || !pattern.test(parent.name)) add(p, 0)
    }
  }
  var rss = 0, cpu = 0
  for (var x = 0; x < members.length; x++) { rss += members[x].rss; cpu += members[x].cpu }
  return { running: members.length > 0, count: members.length, rss: rss, cpu: cpu, members: members }
}

// hyprctl clients as TSV: workspace id, workspace name, class, title.
function windows(lines) {
  return tabRows(lines, ["workspaceId", "workspace", "app", "title"], 60).map(function(w) {
    return { workspaceId: num(w.workspaceId), workspace: w.workspace, app: w.app, title: w.title }
  }).sort(function(a, b) { return a.workspaceId - b.workspaceId || a.app.localeCompare(b.app) })
}

// wpctl: "Volume: 0.63 [MUTED]"
function volume(lines) {
  var line = (lines || []).join(" ")
  var m = /Volume:\s*([\d.]+)/.exec(line)
  return { percent: m ? Math.round(num(m[1]) * 100) : -1, muted: /MUTED/.test(line) }
}

// brightnessctl -m: "intel_backlight,backlight,500,52%,960"
function brightness(lines) {
  var w = String((lines || [""])[0] || "").split(",")
  return w.length >= 4 ? num(String(w[3]).replace("%", ""), -1) : -1
}

// nmcli active connections NAME:TYPE:DEVICE, plus link quality out of 70.
function wifi(s) {
  var out = { name: "", device: "", signal: -1, wired: "" }
  var rows = s.connections || []
  for (var i = 0; i < rows.length; i++) {
    // nmcli -t escapes ":" inside names as "\:".
    var parts = String(rows[i]).replace(/\\:/g, "\u0001").split(":").map(function(x) { return x.replace(/\u0001/g, ":") })
    if (parts.length < 3) continue
    if (/wireless/.test(parts[1]) && out.name === "") { out.name = clean(parts[0]); out.device = clean(parts[2]) }
    if (/ethernet/.test(parts[1]) && out.wired === "") out.wired = clean(parts[0])
  }
  var q = (s.wireless || [])
  for (var j = 0; j < q.length; j++) {
    var w = words(q[j])
    if (w[0] === out.device + ":") out.signal = clamp(Math.round(num(w[2]) * 100 / 70), 0, 100)
  }
  return out
}

function bluetooth(s) {
  var powered = /Powered:\s*yes/.test((s.btpower || []).join(" "))
  var devices = (s.bluetooth || []).map(function(l) {
    var m = /^Device\s+\S+\s+(.*)$/.exec(String(l))
    return m ? clean(m[1]) : ""
  }).filter(function(n) { return n !== "" }).slice(0, 8)
  return { powered: powered, devices: devices }
}

function ago(ms, nowMs) {
  var s = Math.max(0, Math.round((nowMs - ms) / 1000))
  if (s < 90) return { unit: "seconds", n: s }
  if (s < 5400) return { unit: "minutes", n: Math.round(s / 60) }
  if (s < 129600) return { unit: "hours", n: Math.round(s / 3600) }
  return { unit: "days", n: Math.round(s / 86400) }
}

// ---------- Caches, packages and the bar's apps ----------

// caches.sh list: id, bytes, needs root, then every folder. Ids are checked again by
// caches.sh before anything is cleared; here they only need to look right.
function cacheList(lines) {
  var out = []
  for (var i = 0; i < (lines || []).length && out.length < 60; i++) {
    var w = String(lines[i]).split("\t")
    if (w.length < 4 || !/^(dir:)?[A-Za-z0-9._-]+$/.test(w[0])) continue
    var id = w[0]
    out.push({
      id: id,
      size: num(w[1], 0),
      root: w[2] === "1",
      // Every folder a clear empties, in full: all are shown before confirming.
      paths: w.slice(3).map(function(p) { return p.replace(/[\u0000-\u001f\u007f]/g, " ") }),
      // A folder found in ~/.cache rather than one from the fixed list.
      other: id.indexOf("dir:") === 0,
      name: id.indexOf("dir:") === 0 ? clean(id.slice(4)) : id
    })
  }
  out.sort(function(a, b) { return b.size - a.size })
  return out
}

function cacheTotal(list) {
  var t = 0
  for (var i = 0; i < (list || []).length; i++) t += list[i].size
  return t
}

// "Jan Steffens (heftig) <heftig@archlinux.org>" -> "Jan Steffens (heftig)"
function packagerName(p) {
  var s = clean(String(p || "").replace(/<[^>]*>/g, ""))
  return s === "" || s === "Unknown Packager" ? "" : s
}

var managerOrder = ["pacman", "mise", "npm", "bun", "uv", "go", "cargo", "composer", "gem", "flatpak", "snap"]

// packages.sh output -> one flat list of packages.
function packageScan(s) {
  if (!s) return []
  var out = []
  for (var m = 0; m < managerOrder.length; m++) {
    var manager = managerOrder[m]
    var rows = s[manager] || []
    for (var i = 0; i < rows.length && out.length < 6000; i++) {
      var w = String(rows[i]).split("\t")
      if (w.length < 6 || clean(w[0]) === "") continue
      out.push({
        name: clean(w[0]),
        version: clean(w[1]),
        size: num(w[2], -1),
        explicit: w[3] !== "dependency",
        packager: packagerName(w[4]),
        manager: manager,
        origin: clean(w[5])
      })
    }
  }
  return out
}

// The heading a package files under for each way of grouping.
//   manager:  pacman splits by repository (core, extra, AUR); others by tool
//   packager: who built it; packages from other managers go under the manager
//   reason:   asked for, or pulled in as a dependency
function groupKey(p, mode) {
  if (mode === "packager") return p.packager !== "" ? p.packager : (p.manager === "pacman" ? "Unknown packager" : p.origin)
  if (mode === "reason") return p.explicit ? "explicit" : "dependency"
  return p.manager === "pacman" ? "pacman · " + p.origin : p.origin
}

// Grouped, biggest group first, biggest package first. filter matches the
// name, packager or origin; limit caps the rows shown per group (the count
// and total still cover the whole group).
function packageGroups(packages, mode, filter, limit) {
  var f = String(filter || "").toLowerCase().trim()
  var groups = {}
  var order = []
  for (var i = 0; i < (packages || []).length; i++) {
    var p = packages[i]
    if (f !== "" && (p.name + " " + p.packager + " " + p.origin).toLowerCase().indexOf(f) < 0) continue
    var key = groupKey(p, mode)
    if (!groups[key]) { groups[key] = { key: key, count: 0, total: 0, explicit: 0, rows: [] }; order.push(key) }
    var g = groups[key]
    g.count++
    if (p.size > 0) g.total += p.size
    if (p.explicit) g.explicit++
    g.rows.push(p)
  }
  var list = order.map(function(k) { return groups[k] })
  list.sort(function(a, b) { return b.total - a.total || b.count - a.count })
  for (var j = 0; j < list.length; j++) {
    list[j].rows.sort(function(a, b) { return b.size - a.size || a.name.localeCompare(b.name) })
    list[j].rows = list[j].rows.slice(0, limit || 30)
  }
  return list.slice(0, 40)
}

function packageTotals(packages) {
  var t = { count: 0, size: 0, managers: 0 }
  var seen = {}
  for (var i = 0; i < (packages || []).length; i++) {
    t.count++
    if (packages[i].size > 0) t.size += packages[i].size
    if (!seen[packages[i].manager]) { seen[packages[i].manager] = true; t.managers++ }
  }
  return t
}

// What a click on a bar widget's tile does. Most widgets have a panel the
// shell can summon; these few act straight from the bar instead.
var barActions = {
  "omarchy.system-update": "update",
  "omarchy.keyboard-layout": "keyboard",
  "omarchy.workspaces": "desktop",
  "omarchy.tray": "none",
  "omarchy.indicators": "none",
  "omarchy.spacer": "skip",
  "omarchy.active-window": "none"
}

var barIcons = {
  "omarchy.menu": "\u{F08C7}",
  "omarchy.workspaces": "\u{F056E}",
  "omarchy.clock": "\u{F0150}",
  "omarchy.indicators": "\u{F009C}",
  "omarchy.elsewhen": "\u{F01E7}",
  "omarchy.weather": "\u{F0595}",
  "omarchy.system-update": "\u{F06B0}",
  "omarchy.tray": "\u{F1294}",
  "omarchy.keyboard-layout": "\u{F030C}",
  "omarchy.agents": "\u{F06A9}",
  "omarchy.bluetooth": "\u{F00AF}",
  "omarchy.network": "\u{F05A9}",
  "omarchy.mv7plus": "\u{F036C}",
  "omarchy.microphone": "\u{F036C}",
  "omarchy.audio": "\u{F057E}",
  "omarchy.monitor": "\u{F0379}",
  "omarchy.power": "\u{F0425}",
  "omarchy.battery": "\u{F0079}",
  "omarchy.camera": "\u{F0100}",
  "omarchy.dropbox": "\u{F01E3}",
  "omarchy.media": "\u{F075A}",
  "omarchy.tailscale": "\u{F0582}",
  "io.github.clarkesp.cpu-boss": "\u{F0EE0}",
  "superwhisper.panel": "\u{F036C}"
}

var sectionOrder = ["left", "centerBegin", "center", "centerEnd", "right", "tray"]

// Every widget on the bar, in bar order, read from the bar's own layout so
// a widget added later shows up without changing this plugin. plugins is
// `omarchy-shell shell listPlugins` (for names); selfId is left out.
function barApps(layout, plugins, selfId) {
  var names = {}
  for (var i = 0; i < (plugins || []).length; i++) {
    var p = plugins[i]
    if (p && typeof p.id === "string") names[p.id] = clean(p.name || p.id)
  }
  var out = []
  var seen = {}
  var sections = sectionOrder.slice()
  for (var k in (layout || {})) if (sections.indexOf(k) < 0) sections.push(k)
  for (var s = 0; s < sections.length; s++) {
    var entries = (layout || {})[sections[s]]
    if (!Array.isArray(entries)) continue
    for (var e = 0; e < entries.length && out.length < 60; e++) {
      var id = entries[e] && typeof entries[e].id === "string" ? entries[e].id : ""
      if (id === "" || id === selfId || seen[id] || !/^[A-Za-z0-9._-]+$/.test(id)) continue
      var action = barActions[id] || "summon"
      if (action === "skip") continue
      seen[id] = true
      out.push({ id: id, name: names[id] || clean(id.split(".").pop()), section: sections[s], icon: barIcons[id] || "\u{F0431}", action: action })
    }
  }
  return out
}

// names.sh rows: id, display name -> the list barApps reads names from.
function pluginNames(lines) {
  var out = []
  for (var i = 0; i < (lines || []).length && out.length < 300; i++) {
    var w = String(lines[i]).split("\t")
    if (w.length >= 2 && w[0] !== "") out.push({ id: clean(w[0]), name: clean(w[1]) })
  }
  return out
}

function parseJson(text, fallback) {
  try { var v = JSON.parse(String(text || "")); return v === null || v === undefined ? fallback : v } catch (e) { return fallback }
}
