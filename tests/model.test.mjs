// Runs Model.js as the shell loads it (plain functions, no imports) and
// checks the parsing on a made-up snapshot. Run: node tests/model.test.mjs
import { readFileSync } from "node:fs"
import vm from "node:vm"
import assert from "node:assert/strict"

const M = {}
vm.runInNewContext(readFileSync(new URL("../Model.js", import.meta.url), "utf8") + "\nObject.assign(out, this)", { out: M })

// Values made inside the vm context have that context's Array and Object, so
// compare plain copies.
const same = (actual, expected) => assert.deepEqual(JSON.parse(JSON.stringify(actual)), expected)

let failures = 0
function test(name, fn) {
  try { fn(); console.log("ok   " + name) } catch (e) { failures++; console.log("FAIL " + name + "\n     " + e.message) }
}

const snap = (stat, net, disk) => [
  "@stat", ...stat,
  "@mem", "MemTotal:       16000000 kB", "MemFree:         2000000 kB", "MemAvailable:    6000000 kB",
  "Buffers:          100000 kB", "Cached:          3000000 kB", "SwapTotal:       4000000 kB", "SwapFree:        3000000 kB",
  "@load", "0.52 0.40 0.30 2/900 1234",
  "@uptime", "93784.12 500000.00",
  "@net", ...net,
  "@disk", ...disk,
  "@freq", "1200000", "3000000",
  "@temp", "acpitz\ttemp1\t27800", "coretemp\tCore 0\t61000", "coretemp\tPackage id 0\t64000", "nvme\tComposite\t41850", "bad\tx\tnot-a-number",
  "@fan", "nct6798\t1450",
  "@gpu", "card1\ti915\t300\t1200\t",
  "@battery",
  "@profile", 's "balanced"',
  "@cpuboss", JSON.stringify({ updated: 1000, guard: true, holding: true, tempLimit: 80, power: 38.5, appliedPowerLimit: 39, throttles: 0 }),
  "@df",
  "/dev/mapper/root 500000000000 120000000000 380000000000 26% /",
  "/dev/mapper/root 500000000000 120000000000 380000000000 26% /home",
  "/dev/nvme0n1p1 2000000000 250000000 1750000000 13% /boot",
  "@ip", "wlp2s0\tinet\t192.168.1.20/24", "docker0\tinet\t172.17.0.1/16", "wlp2s0\tinet6\tfe80::1/64",
  "@self", "999",
  "@procs", "4315 (chromium) S 1 0 0 0 0 0 0 0 0 0 100 50 0 0 0 0 1 0 0 0 1000", "47311 (zed-editor) S 1 0 0 0 0 0 0 0 0 0 10 5 0 0 0 0 1 0 0 0 4000",
].join("\n")

const a = M.sections(snap(
  ["cpu  100 0 100 800 0 0 0 0", "cpu0 50 0 50 400 0 0 0 0", "cpu1 50 0 50 400 0 0 0 0"],
  ["    lo: 1000 1 0 0 0 0 0 0 1000 1 0 0 0 0 0 0", "wlp2s0: 10000 10 0 0 0 0 0 0 5000 5 0 0 0 0 0 0", "docker0: 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0"],
  ["259 0 nvme0n1 10 0 1000 0 20 0 2000 0 0 0 0", "259 1 nvme0n1p1 1 0 100 0 1 0 100 0 0 0 0", "7 0 loop0 1 0 8 0 0 0 0 0 0 0 0"]))
const b = M.sections(snap(
  ["cpu  200 0 200 900 0 0 0 0", "cpu0 150 0 50 400 0 0 0 0", "cpu1 50 0 150 500 0 0 0 0"],
  ["    lo: 9000 9 0 0 0 0 0 0 9000 9 0 0 0 0 0 0", "wlp2s0: 30000 30 0 0 0 0 0 0 9000 9 0 0 0 0 0 0", "docker0: 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0"],
  ["259 0 nvme0n1 20 0 3000 0 40 0 6000 0 0 0 0", "259 1 nvme0n1p1 1 0 100 0 1 0 100 0 0 0 0"]))

test("sections split on @ lines", () => {
  assert.equal(a.stat.length, 3)
  same(a.battery, [])
})

test("CPU usage from two snapshots, total and per core", () => {
  const u = M.cpuUsage(M.cpuTimes(a.stat), M.cpuTimes(b.stat))
  assert.equal(Math.round(u.total), 67)    // 200 busy of 300
  same(u.cores.map(Math.round), [100, 50])
  assert.equal(M.cpuUsage(null, M.cpuTimes(b.stat)).total, -1)
})

test("memory in bytes, used = total - available", () => {
  const m = M.memory(a.mem)
  assert.equal(m.total, 16000000 * 1024)
  assert.equal(m.used, 10000000 * 1024)
  assert.equal(m.swapUsed, 1000000 * 1024)
})

test("network rates skip lo and idle virtual interfaces", () => {
  const n = M.networks(M.netCounters(a.net), M.netCounters(b.net), 2, M.addresses(b.ip))
  same(n.map(x => x.name), ["wlp2s0"])
  assert.equal(n[0].down, 10000)
  assert.equal(n[0].up, 2000)
  assert.equal(n[0].address, "192.168.1.20")
})

test("disk rates for whole disks only", () => {
  const d = M.disks(M.diskCounters(a.disk), M.diskCounters(b.disk), 1)
  same(d.map(x => x.name), ["nvme0n1"])
  assert.equal(d[0].read, 2000 * 512)
  assert.equal(d[0].write, 4000 * 512)
})

test("filesystems: one row per device, at its shortest mount", () => {
  const f = M.filesystems(a.df)
  same(f.map(x => x.mount), ["/", "/boot"])
})

test("CPU temperature is the package sensor; bad readings dropped", () => {
  const t = M.temperatures(a.temp)
  assert.equal(t.length, 4)
  assert.equal(M.cpuTemperature(t), 64)
  assert.equal(M.temperatureGroups(t)[0].chip, "coretemp")
})

test("profile, CPU Boss, frequency, GPU, fans, processes, load, uptime", () => {
  assert.equal(M.profile(a.profile), "balanced")
  assert.equal(M.cpuBoss(a.cpuboss, 2000).powerCap, 39)
  assert.equal(M.cpuBoss(a.cpuboss, 99999), null)          // stale status
  assert.equal(M.cpuBoss(["{not json"], 2000), null)
  same(M.frequency(a.freq), { average: 2100, max: 3000 })
  assert.equal(M.gpus(a.gpu)[0].mhz, 300)
  assert.equal(M.fans(a.fan)[0].rpm, 1450)
  assert.equal(M.topBy(M.processTable(null, M.procStats(a.procs), 0, {}, 999), "rss", 1)[0].name, "zed-editor")
  same(M.loadAverage(a.load), [0.52, 0.4, 0.3])
  same(M.uptimeParts(M.uptimeSeconds(a.uptime)), { days: 1, hours: 2, minutes: 3 })
})

test("untrusted text is cut short and stripped of control characters", () => {
  const p = Object.values(M.procStats(["1 (<img src=x>\u0007" + "a".repeat(200) + ") S 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 1 0 0 0 0"]))
  assert.ok(p[0].name.length <= M.maxLabel)
  assert.ok(!/\u0007/.test(p[0].name))
  const many = Array.from({ length: 50 }, (_, i) => `${i + 1} (x) S 1 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 1 0 0 0 0`)
  assert.equal(M.topBy(M.processTable(null, M.procStats(many), 0, {}, -1), "cpu", 10).length, 10)
  assert.ok(M.tidyPath("/home/u/a\nb", "/home/u") === "~/a b")
})

test("helpers: bytes, history window", () => {
  same(M.bytes(1536), [1.5, "KB"])
  let h = []
  for (let i = 0; i < 100; i++) h = M.pushHistory(h, i)
  assert.equal(h.length, M.historyLength)
  assert.equal(h[h.length - 1], 99)
})

test("storage scan: home total, levels, node_modules count and total", () => {
  const home = "/home/u"
  const r = M.storageScan(M.sections([
    "@scanned", "1700000000",
    "@folders", "1000\t/home/u", "600\t/home/u/Desktop", "500\t/home/u/Desktop/app", "300\t/home/u/.cache",
    "@files", "250\t/home/u/big.iso",
    "@node", "100\t/home/u/Desktop/app/node_modules", "50\t/home/u/Desktop/b/node_modules",
    "@caches", "300\t/home/u/.cache",
  ].join("\n")), home)
  assert.equal(r.total, 1000)
  same(r.top.map(x => x.label), ["~/Desktop", "~/.cache"])
  same(r.inner.map(x => x.label), ["~/Desktop/app"])
  assert.equal(r.nodeCount, 2)
  assert.equal(r.nodeTotal, 150)
  assert.equal(r.scanned, 1700000000000)
  assert.equal(M.storageScan(M.sections(""), home), null)
})

test("process table: live CPU, fair-share memory, collector left out, names with spaces", () => {
  const stat = (pid, ppid, name, ticks, pages) => `${pid} (${name}) S ${ppid} 0 0 0 0 0 0 0 0 0 ${ticks} 0 0 0 0 0 1 0 0 0 ${pages}`
  const before = M.procStats([stat(10, 1, "zed-editor", 100, 10), stat(11, 10, "node", 0, 10), stat(12, 11, "Web Content (x)", 0, 1), stat(50, 1, "sh", 0, 1), stat(51, 50, "cat", 0, 1)])
  const after = M.procStats([stat(10, 1, "zed-editor", 150, 10), stat(11, 10, "node", 200, 10), stat(12, 11, "Web Content (x)", 0, 1), stat(50, 1, "sh", 0, 1), stat(51, 50, "cat", 0, 1)])
  assert.equal(after[12].name, "Web Content (x)")
  const t = M.processTable(before, after, 2, M.pssMap(["/proc/11/smaps_rollup:Pss:      2000 kB"]), 50)
  same(t.map(p => p.pid).sort((a, b) => a - b), [10, 11, 12])
  assert.equal(t.find(p => p.pid === 10).cpu, 25)       // 50 ticks over 2 s
  assert.equal(t.find(p => p.pid === 11).cpu, 100)
  assert.equal(t.find(p => p.pid === 11).rss, 2000 * 1024) // PSS wins
  assert.equal(t.find(p => p.pid === 10).rss, 10 * 4096)   // else RSS
  const z = M.appTree(t, /^zed/)
  assert.equal(z.count, 3)
  same(z.members.map(m => m.depth), [0, 1, 2])
  assert.equal(M.appTree(t, /^nothing$/).running, false)
  assert.equal(M.groupedByName(t).length, 3)
})

test("desktop: volume, wifi with escaped colon, bluetooth, windows", () => {
  same(M.volume(["Volume: 0.63 [MUTED]"]), { percent: 63, muted: true })
  const w = M.wifi({ connections: ["Cafe\\: Guest:802-11-wireless:wlp2s0", "lo:loopback:lo"], wireless: ["wlp2s0: 0000   70.  -35.  -256"] })
  assert.equal(w.name, "Cafe: Guest")
  assert.equal(w.signal, 100)
  same(M.bluetooth({ btpower: ["\tPowered: yes"], bluetooth: ["Device AA:BB Headphones"] }), { powered: true, devices: ["Headphones"] })
  assert.equal(M.windows(["2\t2\tzed\tx", "1\t1\tchromium\ty"])[0].app, "chromium")
  assert.equal(M.brightness(["intel_backlight,backlight,500,52%,960"]), 52)
})

test("docker, browser and zed scans", () => {
  const d = M.dockerScan(M.sections("@df\nImages\t13\t2\t7.9GB\t7.3GB (92%)\n@containers\nweb\tnginx\texited\tExited (0) 2 days ago\n@images\n@volumes"))
  assert.equal(d.usage[0].reclaimable, "7.3GB (92%)")
  assert.equal(d.containers[0].state, "exited")
  assert.equal(M.dockerScan(M.sections("@missing")), null)
  const b = M.browserScan(M.sections("@cache\n300\n@profiles\nDefault\tWork\t2000\t10\t3\t50\t2\nProfile 1\t\t100\t1\t1\t1\t0\n@cookiesites\nexample.com\t7"))
  assert.equal(b.profilesTotal, 2100)
  assert.equal(b.profiles[1].name, "Profile 1")
  assert.equal(b.cookieSites[0].count, 7)
  const z = M.zedScan(M.sections("@data\n10\t/home/u/.local/share/zed/node\n@recent\n2026-12-10 11:48:52\t/home/u/a + /home/u/b"), "/home/u")
  assert.equal(z.recent[0].path, "/home/u/a")
  assert.equal(z.recent[0].label, "~/a + ~/b")
  const long = "/home/u/" + "x".repeat(100)
  assert.equal(M.zedScan(M.sections("@recent\nwhen\t" + long), "/home/u").recent[0].path, long)
})

test("cache list: sorted, odd ids dropped, other folders marked", () => {
  const list = M.cacheList(["npm\t100\t0\t/home/u/.npm/_cacache\t/home/u/.npm/_npx", "bun\t900\t0\t/home/u/.bun", "pacman\t50\t1\t/var/cache/pacman/pkg",
    "dir:electron\t70\t0\t/home/u/.cache/electron", "../etc\t5\t0\t/etc", "dir:a/b\t5\t0\tx", "short"])
  same(list.map(c => c.id), ["bun", "npm", "dir:electron", "pacman"])
  assert.equal(list[3].root, true)
  assert.equal(list[2].other, true)
  assert.equal(list[2].name, "electron")
  assert.equal(M.cacheTotal(list), 1120)
  same(list[1].paths, ["/home/u/.npm/_cacache", "/home/u/.npm/_npx"]) // every folder is shown
})

test("packages: managers, reasons, packagers and grouping", () => {
  const s = M.sections([
    "@pacman",
    "linux\t6.1-1\t150000000\texplicit\tJan Steffens (heftig) <heftig@archlinux.org>\tcore",
    "glibc\t2.4-1\t50000000\tdependency\tSomeone <x@y>\tcore",
    "webstorm\t2026.1\t3000000000\texplicit\tUnknown Packager\taur",
    "@mise",
    "node\t26.1\t800000000\texplicit\t\tmise",
    "@npm",
    "npm\t11.0\t17000000\texplicit\t\tnpm -g",
    "bad-row-without-fields"
  ].join("\n"))
  const pk = M.packageScan(s)
  assert.equal(pk.length, 5)
  assert.equal(pk[0].packager, "Jan Steffens (heftig)")
  assert.equal(pk[2].packager, "")
  assert.equal(pk[1].explicit, false)
  const byManager = M.packageGroups(pk, "manager", "", 25)
  same(byManager.map(g => g.key), ["pacman · aur", "mise", "pacman · core", "npm -g"])
  assert.equal(byManager[2].count, 2)
  assert.equal(byManager[2].explicit, 1)
  same(byManager[2].rows.map(r => r.name), ["linux", "glibc"])
  same(M.packageGroups(pk, "reason", "", 25).map(g => g.key), ["explicit", "dependency"])
  assert.ok(M.packageGroups(pk, "packager", "", 25).some(g => g.key === "Unknown packager"))
  same(M.packageGroups(pk, "manager", "heftig", 25).map(g => g.key), ["pacman · core"])
  assert.equal(M.packageGroups(pk, "manager", "", 1)[2].rows.length, 1)
  same(M.packageTotals(pk), { count: 5, size: 4017000000, managers: 3 })
})

test("bar apps: bar order, names, actions, self and spacers left out", () => {
  const layout = {
    right: [{ id: "omarchy.audio" }, { id: "me.self" }, { id: "omarchy.spacer" }, { id: "x.unknown-widget" }],
    left: [{ id: "omarchy.menu" }, { id: "omarchy.workspaces" }],
    tray: [{ id: "superwhisper.panel" }],
    bogus: "not a list",
    center: [{ id: "bad id; rm -rf" }, { id: "omarchy.menu" }]
  }
  const names = M.pluginNames(["omarchy.audio\tAudio", "omarchy.menu\tOmarchy menu", "superwhisper.panel\tSuperwhisper", ""])
  const apps = M.barApps(layout, names, "me.self")
  same(apps.map(a => a.id), ["omarchy.menu", "omarchy.workspaces", "omarchy.audio", "x.unknown-widget", "superwhisper.panel"])
  assert.equal(apps[0].name, "Omarchy menu")
  assert.equal(apps[3].name, "unknown-widget")
  assert.equal(apps[1].action, "desktop")
  assert.equal(apps[2].action, "summon")
  same(M.barApps(null, [], "x"), [])
})

if (failures) { console.log(`\n${failures} failed`); process.exit(1) }
console.log("\nall passed")
