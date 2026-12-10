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
  "@pscpu", "   4315 16.0  2.1 711580 chromium", "  47311 10.9  4.8 1578496 zed-editor",
  "@psmem", "  47311 10.9  4.8 1578496 zed-editor",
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
  assert.equal(M.processes(a.pscpu)[1].name, "zed-editor")
  same(M.loadAverage(a.load), [0.52, 0.4, 0.3])
  same(M.uptimeParts(M.uptimeSeconds(a.uptime)), { days: 1, hours: 2, minutes: 3 })
})

test("untrusted text is cut short and stripped of control characters", () => {
  const p = M.processes(["1 0 0 0 " + "<img src=x>\u0007" + "a".repeat(200)])
  assert.ok(p[0].name.length <= M.maxLabel)
  assert.ok(!/\u0007/.test(p[0].name))
  assert.equal(M.processes(Array(50).fill("1 1 1 1 x")).length, 10)
})

test("helpers: bytes, history window", () => {
  same(M.bytes(1536), [1.5, "KB"])
  let h = []
  for (let i = 0; i < 100; i++) h = M.pushHistory(h, i)
  assert.equal(h.length, M.historyLength)
  assert.equal(h[h.length - 1], 99)
})

if (failures) { console.log(`\n${failures} failed`); process.exit(1) }
console.log("\nall passed")
