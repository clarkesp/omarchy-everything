import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "Model.js" as Model

// Omarchy Everything: a bar icon that drops down a screen-sized panel with
// the ten-thousand-foot view of the machine: the time, everything the bar
// shows, CPU, memory, temperatures, power, network, storage, processes,
// Docker, Chromium, Zed and services, every widget on the bar, caches and
// installed packages. Click a card for the detail behind it.
//
// It reads nothing while closed. While open, collect.sh takes a read-only
// snapshot once a second (the slower parts every five), and Model.js turns
// it into numbers. The deeper looks (scan.sh, caches.sh, packages.sh) run
// only when a card is clicked; only the home-folder scan saves anything (its
// result, under ~/.cache/omarchy-everything). A cache is cleared only after
// a second, confirming click. No root, no network.
Panel {
  id: root
  moduleName: "io.github.clarkesp.omarchy-everything"
  ipcTarget: "io.github.clarkesp.omarchy-everything"

  Commons.Translations { id: strings; directory: Qt.resolvedUrl("i18n") }

  function localPath(name) { return decodeURIComponent(String(Qt.resolvedUrl(name)).replace(/^file:\/\//, "")) }
  readonly property string collectScript: localPath("collect.sh")
  readonly property string scanScript: localPath("scan.sh")
  readonly property string cachesScript: localPath("caches.sh")
  readonly property string packagesScript: localPath("packages.sh")
  readonly property string namesScript: localPath("names.sh")
  readonly property string home: Quickshell.env("HOME") || ""

  // ---------- Live readings ----------
  property var cpu: ({ total: -1, cores: [] })
  property var memory: Model.memory([])
  property var freq: ({ average: -1, max: -1 })
  property var load: [-1, -1, -1]
  property real uptime: -1
  property var temps: []
  property real cpuTemp: -1
  property var fans: []
  property var gpus: []
  property var batteries: []
  property string profile: ""
  property var cpuBoss: null
  property var networks: []
  property var disks: []
  property var filesystems: []
  property var processTable: []
  property var volume: ({ percent: -1, muted: false })
  property var mic: ({ percent: -1, muted: false })

  // Every five seconds.
  property var info: ({})
  property var containers: []
  readonly property var dockerUsage: dockerScan ? dockerScan.usage : []
  property var failed: []
  property var windows: []
  property real brightness: -1
  property var wifi: ({ name: "", device: "", signal: -1, wired: "" })
  property var bluetooth: ({ powered: false, devices: [] })
  property int updates: -1
  property bool slowSeen: false

  property date now: new Date()

  // Sparkline history, one value a second.
  property var cpuHistory: []
  property var memHistory: []
  property var tempHistory: []
  property var downHistory: []
  property var upHistory: []

  // The previous snapshot's counters, for rates.
  property var prevCpu: null
  property var prevNet: null
  property var prevDisk: null
  property var prevProcs: null
  property var pss: ({})
  property real prevAt: 0
  property int ticks: 0

  // ---------- Detail views ----------
  // "" shows the cards; otherwise processes, storage, docker, browser, zed
  // or desktop.
  property string detail: ""
  property var storageScan: null
  property bool storageScanning: false
  property string storageStage: ""
  property var dockerScan: null
  property var browserScan: null
  property var zedScan: null
  property bool quickScanning: false

  // Caches: measured when the caches view opens. A clear takes two clicks:
  // the first arms confirmId, the second (within a few seconds) clears.
  property var cacheItems: null
  property bool cachesLoading: false
  property string confirmId: ""
  property real armedAt: 0
  property string clearingId: ""
  property real clearingSize: 0
  property string cacheMessage: ""

  // Packages: read when the packages view opens.
  property var packages: null
  property bool packagesLoading: false
  property string packageMode: "manager"
  property string packageFilter: ""
  readonly property var packageTotalsNow: Model.packageTotals(packages || [])
  readonly property var packageGroupsNow: Model.packageGroups(packages || [], packageMode, packageFilter, packageFilter !== "" ? 200 : 25)

  // The bar's widgets, from the bar's live layout: a widget added to the
  // bar later shows here too. Names come from the shell's plugin list.
  property var shellPlugins: []
  readonly property var barApps: Model.barApps(root.bar ? root.bar.layoutConfig : ({}), shellPlugins, root.moduleName)

  // Derived from the process table.
  readonly property var topCpu: Model.topBy(processTable, "cpu", 8)
  readonly property var topMemory: Model.topBy(processTable, "rss", 6)
  readonly property var zedApp: Model.appTree(processTable, /^zed/)
  readonly property var chromiumApp: Model.appTree(processTable, /^chromium$|^chrome$/)
  readonly property var browserWindows: windows.filter(function(w) { return /chrom/i.test(w.app) })

  function sample() {
    if (collector.running) return
    collector.command = ["sh", root.collectScript].concat(root.ticks % 5 === 0 ? ["slow"] : [])
    root.ticks++
    collector.running = true
  }

  function ingest(text) {
    var s = Model.sections(text)
    var nowMs = Date.now()
    var seconds = root.prevAt > 0 ? (nowMs - root.prevAt) / 1000 : 0

    var cpuTimes = Model.cpuTimes(s.stat)
    root.cpu = Model.cpuUsage(root.prevCpu, cpuTimes)
    root.prevCpu = cpuTimes

    root.memory = Model.memory(s.mem)
    root.freq = Model.frequency(s.freq)
    root.load = Model.loadAverage(s.load)
    root.uptime = Model.uptimeSeconds(s.uptime)
    root.temps = Model.temperatures(s.temp)
    root.cpuTemp = Model.cpuTemperature(root.temps)
    root.fans = Model.fans(s.fan)
    root.gpus = Model.gpus(s.gpu)
    root.batteries = Model.batteries(s.battery)
    root.profile = Model.profile(s.profile)
    root.cpuBoss = Model.cpuBoss(s.cpuboss, nowMs)
    if (s.pss !== undefined) root.pss = Model.pssMap(s.pss)
    var procs = Model.procStats(s.procs)
    root.processTable = Model.processTable(root.prevProcs, procs, seconds, root.pss, Model.num((s.self || [])[0], -1))
    root.prevProcs = procs
    root.volume = Model.volume(s.volume)
    root.mic = Model.volume(s.mic)

    var net = Model.netCounters(s.net)
    root.networks = Model.networks(root.prevNet, net, seconds, Model.addresses(s.ip))
    root.prevNet = net
    var disk = Model.diskCounters(s.disk)
    root.disks = Model.disks(root.prevDisk, disk, seconds)
    root.prevDisk = disk
    root.filesystems = Model.filesystems(s.df)

    if (s.info !== undefined) {
      root.info = Model.keyValues(s.info)
      root.containers = Model.containers(s.docker)
      root.failed = Model.failedUnits(s.failed)
      root.windows = Model.windows(s.windows)
      root.brightness = Model.brightness(s.brightness)
      root.wifi = Model.wifi(s)
      root.bluetooth = Model.bluetooth(s)
      root.updates = Model.num((s.updates || [])[0], -1)
      root.slowSeen = true
    }

    if (root.cpu.total >= 0) {
      root.cpuHistory = Model.pushHistory(root.cpuHistory, root.cpu.total)
      var down = 0, up = 0
      for (var i = 0; i < root.networks.length; i++) { down += root.networks[i].down; up += root.networks[i].up }
      root.downHistory = Model.pushHistory(root.downHistory, down)
      root.upHistory = Model.pushHistory(root.upHistory, up)
    }
    if (root.memory.total > 0) root.memHistory = Model.pushHistory(root.memHistory, root.memory.used * 100 / root.memory.total)
    if (root.cpuTemp >= 0) root.tempHistory = Model.pushHistory(root.tempHistory, root.cpuTemp)
    root.prevAt = nowMs
  }

  function showDetail(name) {
    root.detail = name
    if (name === "storage" && !root.storageScan && !root.storageScanning) loadSavedStorage()
    if (name === "docker" || name === "browser" || name === "zed") runQuickScan(name)
    if (name === "caches" && !root.cacheItems) loadCaches()
    if (name === "packages" && !root.packages) loadPackages()
  }

  function loadCaches() {
    if (cacheLister.running) return
    root.confirmId = ""
    root.cachesLoading = true
    cacheLister.running = true
  }

  // First click arms, second clears. The folders on the card go along with the
  // id: caches.sh clears nothing unless they are still exactly the cache's
  // folders. Measuring disarms, so a card never changes under a confirmation.
  function clearCache(item) {
    if (cacheClearer.running || root.cachesLoading) return
    if (root.confirmId !== item.id) {
      root.confirmId = item.id
      root.armedAt = Date.now()
      confirmTimeout.restart()
      return
    }
    // A double-click is one decision, not two: the confirming click has to
    // come a moment after the first.
    if (Date.now() - root.armedAt < 700) return
    root.confirmId = ""
    root.clearingId = item.id
    root.clearingSize = item.size
    root.cacheMessage = ""
    cacheClearer.command = ["sh", root.cachesScript, "clear", item.id].concat(item.paths)
    cacheClearer.running = true
  }

  function cancelClear() { root.confirmId = "" }

  function loadPackages() {
    if (packageLister.running) return
    root.packagesLoading = true
    packageLister.running = true
  }

  function cacheLabel(item) {
    var key = "cache." + item.id
    var t = strings.t(key)
    return item.other || t === key ? item.name : t
  }
  function cacheHint(item) {
    if (item.other) return strings.t("cacheHint.other")
    var key = "cacheHint." + item.id
    var t = strings.t(key)
    return t === key ? "" : t
  }
  function groupLabel(key) {
    if (root.packageMode === "reason") return key === "explicit" ? strings.t("asked") : strings.t("dependencies")
    return key
  }

  // ---------- The bar's widgets ----------
  function openBarApp(app) {
    if (app.action === "summon") Util.execArgv(["omarchy-shell", "shell", "summon", app.id, "{}"])
    else if (app.action === "update") { root.close(); Util.execArgv(["omarchy-launch-floating-terminal-with-presentation", "omarchy-update"]) }
    else if (app.action === "keyboard") { Util.execArgv(["hyprctl", "switchxkblayout", "all", "next"]); root.refreshSoon() }
    else if (app.action === "desktop") root.showDetail("desktop")
  }

  // A small action some tiles offer without leaving the drop-down.
  function quickActionFor(id) {
    if (id === "omarchy.audio" && root.volume.percent >= 0) return { icon: root.volume.muted ? "󰕾" : "󰝟", tip: root.volume.muted ? strings.t("unmute") : strings.t("mute") }
    if ((id === "omarchy.mv7plus" || id === "omarchy.microphone") && root.mic.percent >= 0) return { icon: root.mic.muted ? "󰍬" : "󰍭", tip: root.mic.muted ? strings.t("unmute") : strings.t("mute") }
    if (id === "omarchy.bluetooth" && root.slowSeen) return { icon: root.bluetooth.powered ? "󰂲" : "󰂯", tip: root.bluetooth.powered ? strings.t("turnOff") : strings.t("turnOn") }
    if (id === "omarchy.power" && root.profile !== "") return { icon: "󰓅", tip: strings.t("nextProfile").arg(root.profileText(root.nextProfile(root.profile))) }
    return null
  }
  function nextProfile(p) {
    var order = ["power-saver", "balanced", "performance"]
    return order[(order.indexOf(p) + 1) % order.length]
  }
  function runQuickAction(id) {
    if (id === "omarchy.audio") Util.execArgv(["wpctl", "set-mute", "@DEFAULT_AUDIO_SINK@", "toggle"])
    else if (id === "omarchy.mv7plus" || id === "omarchy.microphone") Util.execArgv(["wpctl", "set-mute", "@DEFAULT_AUDIO_SOURCE@", "toggle"])
    else if (id === "omarchy.bluetooth") Util.execArgv(["bluetoothctl", "power", root.bluetooth.powered ? "off" : "on"])
    else if (id === "omarchy.power") Util.execArgv(["powerprofilesctl", "set", root.nextProfile(root.profile)])
    root.refreshSoon()
  }
  // The next snapshot reads the slow parts too, so a toggle shows at once.
  function refreshSoon() { root.ticks = 0 }

  function appStatus(app) {
    switch (app.id) {
    case "omarchy.clock": return root.now.toLocaleTimeString(root.formatLocale, Locale.ShortFormat)
    case "omarchy.workspaces": return root.windows.length > 0 ? strings.tn("windowsCount", root.windows.length).arg(root.fmt(root.windows.length)) : ""
    case "omarchy.system-update": return root.updates < 0 ? "" : root.updates === 0 ? strings.t("upToDate") : strings.tn("updatesCount", root.updates).arg(root.fmt(root.updates))
    case "omarchy.bluetooth": return !root.slowSeen ? "" : !root.bluetooth.powered ? strings.t("off") : root.bluetooth.devices.length > 0 ? root.bluetooth.devices.join(", ") : strings.t("on")
    case "omarchy.network": return root.wifi.name !== "" ? root.wifi.name : root.wifi.wired
    case "omarchy.audio": return root.audioText(root.volume)
    case "omarchy.mv7plus":
    case "omarchy.microphone": return root.audioText(root.mic)
    case "omarchy.monitor": return root.brightness >= 0 ? root.percentText(root.brightness) : ""
    case "omarchy.power": return root.profileText(root.profile)
    case "io.github.clarkesp.cpu-boss": return !root.cpuBoss ? "" : !root.cpuBoss.guard ? strings.t("guardOff") : root.cpuBoss.power >= 0 ? root.fmt(root.cpuBoss.power, 1) + " W" : ""
    case "omarchy.keyboard-layout": return strings.t("nextLayout")
    }
    return app.action === "none" ? strings.t("barOnly") : ""
  }

  function back() { root.detail = "" }

  function loadSavedStorage() {
    if (storageScanner.running) return
    storageScanner.command = ["sh", root.scanScript, "storage-saved"]
    storageScanner.running = true
  }

  function scanStorage() {
    if (storageScanner.running) return
    root.storageScanning = true
    root.storageStage = "folders"
    storageScanner.command = ["sh", root.scanScript, "storage"]
    storageScanner.running = true
  }

  function runQuickScan(kind) {
    if (quickScanner.running) return
    root.quickScanning = true
    quickScanner.kind = kind
    quickScanner.command = ["sh", root.scanScript, kind]
    quickScanner.running = true
  }

  // Opening is by argv, never through a shell: paths are data.
  function openFolder(path) {
    if (path) Util.execArgv(["xdg-open", path])
  }
  function parentOf(path) {
    var p = String(path)
    var cut = p.lastIndexOf("/")
    return cut > 0 ? p.slice(0, cut) : p
  }
  function openInZed(path) {
    if (path) Util.execArgv(["zed", path])
  }

  // ---------- Formatting ----------
  readonly property var formatLocale: Qt.locale(Commons.I18n.formatLocale)
  function fmt(value, decimals) { return Commons.I18n.formatNumber(value, decimals || 0) }
  function bytesText(n) {
    if (n < 0) return "—"
    var b = Model.bytes(n)
    return fmt(b[0], b[1] === "B" ? 0 : Model.decimalsFor(b[0])) + " " + b[1]
  }
  function rateText(n) { return strings.t("perSecond").arg(bytesText(n)) }
  function percentText(n) { return n < 0 ? "—" : fmt(Math.round(n)) + "%" }
  function tempText(c) { return c < 0 ? "—" : fmt(Math.round(c)) + " °C" }
  function ghz(mhz) { return mhz < 0 ? "—" : fmt(mhz / 1000, 1) + " GHz" }
  function countText(n) { return n < 0 ? "—" : fmt(n) }
  function uptimeText(seconds) {
    if (seconds < 0) return ""
    var u = Model.uptimeParts(seconds)
    if (u.days > 0) return strings.t("upDays").arg(fmt(u.days)).arg(fmt(u.hours))
    return strings.t("upHours").arg(fmt(u.hours)).arg(fmt(u.minutes))
  }
  function agoText(ms) {
    var a = Model.ago(ms, root.now.getTime())
    return strings.tn("ago." + a.unit, a.n).arg(fmt(a.n))
  }
  function profileText(p) {
    if (p === "power-saver") return Commons.I18n.t("power.profilePowerSaver", "Power-saver")
    if (p === "performance") return Commons.I18n.t("power.profilePerformance", "Performance")
    if (p === "balanced") return Commons.I18n.t("power.profileBalanced", "Balanced")
    return "—"
  }
  function audioText(a) {
    if (a.percent < 0) return "—"
    return a.muted ? strings.t("muted") : percentText(a.percent)
  }
  // Calm until it matters: the accent colour, then warning, then urgent.
  function levelColor(fraction) {
    if (fraction >= 0.9) return root.bar.urgent
    if (fraction >= 0.75) return Commons.Color.warning
    return Commons.Color.accent
  }
  function tempColor(c) { return levelColor(c >= 90 ? 0.95 : c >= 75 ? 0.8 : 0) }

  readonly property string headline: {
    var parts = []
    if (info.host) parts.push(info.host)
    if (info.omarchy) parts.push("Omarchy " + info.omarchy)
    if (info.kernel) parts.push("Linux " + info.kernel)
    var up = uptimeText(uptime)
    if (up !== "") parts.push(up)
    return parts.join("  ·  ")
  }
  readonly property int weekNumber: {
    var d = new Date(Date.UTC(now.getFullYear(), now.getMonth(), now.getDate()))
    var day = d.getUTCDay() || 7
    d.setUTCDate(d.getUTCDate() + 4 - day)
    var yearStart = new Date(Date.UTC(d.getUTCFullYear(), 0, 1))
    return Math.ceil(((d - yearStart) / 86400000 + 1) / 7)
  }
  readonly property string detailTitle: {
    switch (detail) {
    case "processes": return strings.t("processes")
    case "storage": return strings.t("storage")
    case "docker": return "Docker"
    case "browser": return "Chromium"
    case "zed": return "Zed"
    case "desktop": return strings.t("desktop")
    case "caches": return strings.t("cachesTitle")
    case "packages": return strings.t("packages")
    }
    return ""
  }

  onOpenedChanged: {
    if (opened) {
      // Rates need two snapshots; take the first now, not a second late.
      root.prevAt = 0
      root.prevProcs = null
      root.ticks = 0
      // The last home-folder scan, if there is one, for the storage card.
      if (!root.storageScan) root.loadSavedStorage()
      if (!pluginLister.running) pluginLister.running = true
      root.now = new Date()
      root.sample()
    } else {
      root.detail = ""
      root.confirmId = ""
      root.packageFilter = ""
    }
  }

  Process {
    id: collector
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: root.ingest(text)
    }
  }

  Process {
    id: storageScanner
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        var result = Model.storageScan(Model.sections(text), root.home)
        if (result) root.storageScan = result
        root.storageScanning = false
      }
    }
    stderr: SplitParser {
      onRead: function(line) {
        var m = /^progress (\w+)/.exec(String(line))
        if (m) root.storageStage = m[1]
      }
    }
  }

  Process {
    id: quickScanner
    property string kind: ""
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        var s = Model.sections(text)
        if (quickScanner.kind === "docker") root.dockerScan = Model.dockerScan(s)
        else if (quickScanner.kind === "browser") root.browserScan = Model.browserScan(s)
        else if (quickScanner.kind === "zed") root.zedScan = Model.zedScan(s, root.home)
        root.quickScanning = false
      }
    }
  }

  Process {
    id: pluginLister
    command: ["sh", root.namesScript]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: root.shellPlugins = Model.pluginNames(String(text).split("\n"))
    }
  }

  // Opens the drop-down straight on one view, for a hotkey:
  //   omarchy-shell io.github.clarkesp.omarchy-everything.view show caches
  IpcHandler {
    target: "io.github.clarkesp.omarchy-everything.view"
    function show(name: string): string {
      var views = ["", "processes", "storage", "docker", "browser", "zed", "desktop", "caches", "packages"]
      if (views.indexOf(name) < 0) return "unknown view"
      if (!root.opened) root.open()
      root.showDetail(name)
      return "ok"
    }
  }

  Process {
    id: cacheLister
    command: ["sh", root.cachesScript, "list"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        var list = Model.cacheList(String(text).split("\n"))
        if (root.clearingId !== "") {
          var after = 0
          for (var i = 0; i < list.length; i++) if (list[i].id === root.clearingId) after = list[i].size
          root.cacheMessage = strings.t("freed").arg(root.bytesText(Math.max(0, root.clearingSize - after)))
          root.clearingId = ""
        }
        root.cacheItems = list
        root.cachesLoading = false
      }
    }
  }

  Process {
    id: cacheClearer
    // Measure again once it is done, to show what it freed, or, when the
    // folders were not the confirmed ones (3), to show the ones there are now.
    onExited: function(exitCode) {
      if (exitCode !== 0) {
        root.clearingId = ""
        root.cacheMessage = strings.t(exitCode === 3 ? "cacheChanged" : "cacheNotCleared")
      }
      root.loadCaches()
    }
  }

  Timer {
    id: confirmTimeout
    interval: 6000
    onTriggered: root.confirmId = ""
  }

  Process {
    id: packageLister
    command: ["sh", root.packagesScript]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        root.packages = Model.packageScan(Model.sections(text))
        root.packagesLoading = false
      }
    }
  }

  Timer {
    interval: 1000
    running: root.opened
    repeat: true
    triggeredOnStart: false
    onTriggered: {
      root.now = new Date()
      root.sample()
    }
  }

  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  BarIconButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    text: "󰨇"
    tooltipText: strings.t("title")
    onPressed: function(b) { root.toggle() }
  }

  KeyboardPanel {
    id: panel
    anchorItem: button
    owner: root
    bar: root.bar
    open: root.opened
    centerOnBar: true
    focusTarget: panel.loadedContent
    contentWidth: Math.round(panel.availableCardWidth)
    contentHeight: Math.round(panel.availableCardHeight)

    content: PanelKeyCatcher {
      id: keys
      anchors.fill: parent
      implicitHeight: panel.availableCardHeight
      // While the package search has the keyboard, typing goes there.
      blocked: packageSearch.activeFocus
      onMoveRequested: function(dx, dy) { flick.contentY = Model.clamp(flick.contentY + dy * Style.space(80), 0, Math.max(0, flick.contentHeight - flick.height)) }
      onActivateRequested: function(modifiers) {}
      // Esc steps back out of a detail view first, then closes.
      onCloseRequested: root.detail !== "" ? root.back() : root.close()
      onReturnRequested: root.back()
      onTabRequested: function(direction) { root.switchPanel(direction) }

      // Each opening, and each step in or out of a detail, starts at the top.
      Connections {
        target: root
        function onOpenedChanged() { if (root.opened) flick.contentY = 0 }
        function onDetailChanged() { flick.contentY = 0 }
      }

      Flickable {
        id: flick
        anchors.fill: parent
        contentWidth: width
        contentHeight: page.implicitHeight
        clip: true
        boundsBehavior: Flickable.StopAtBounds

        Column {
          id: page
          width: flick.width
          spacing: Style.space(16)

          // ---------- Header: the time, the machine ----------
          Item {
            width: parent.width
            implicitHeight: Math.max(clockColumn.implicitHeight, rightColumn.implicitHeight)

            Row {
              id: clockColumn
              anchors.left: parent.left
              spacing: Style.space(18)

              PlainLabel {
                anchors.verticalCenter: parent.verticalCenter
                text: root.now.toLocaleTimeString(root.formatLocale, Locale.ShortFormat)
                font.pixelSize: Math.round(Style.font.displayLarge * 1.8)
                font.bold: true
              }
              Column {
                anchors.verticalCenter: parent.verticalCenter
                spacing: Style.space(3)
                PlainLabel {
                  text: root.now.toLocaleDateString(root.formatLocale, Locale.LongFormat)
                  font.pixelSize: Style.font.heading
                  font.bold: true
                }
                PlainLabel {
                  text: strings.t("week").arg(root.fmt(root.weekNumber))
                  opacity: 0.65
                }
                PlainLabel {
                  text: root.headline !== "" ? root.headline : strings.t("reading")
                  opacity: 0.65
                }
              }
            }

            Column {
              id: rightColumn
              anchors.right: parent.right
              anchors.verticalCenter: parent.verticalCenter
              spacing: Style.space(6)

              Chip { anchors.right: parent.right; visible: root.profile !== ""; text: "󱐋  " + strings.t("profile").arg(root.profileText(root.profile)) }
              Row {
                anchors.right: parent.right
                spacing: Style.space(6)
                Chip { visible: root.wifi.name !== ""; text: "󰖩  " + root.wifi.name + (root.wifi.signal >= 0 ? "  " + root.percentText(root.wifi.signal) : "") }
                Chip { visible: root.volume.percent >= 0; text: (root.volume.muted ? "󰝟  " : "󰕾  ") + root.audioText(root.volume) }
                Chip { visible: root.bluetooth.powered; text: "󰂯  " + (root.bluetooth.devices.length > 0 ? root.bluetooth.devices.join(", ") : strings.t("on")) }
                Chip { visible: root.updates > 0; text: "󰚰  " + strings.tn("updatesCount", root.updates).arg(root.fmt(root.updates)) }
              }
            }
          }

          // ---------- Detail header ----------
          Row {
            visible: root.detail !== ""
            spacing: Style.space(12)
            Button {
              text: "←  " + strings.t("back")
              bordered: true
              foreground: root.bar.foreground
              fontFamily: root.bar.fontFamily
              onClicked: root.back()
            }
            PlainLabel {
              anchors.verticalCenter: parent.verticalCenter
              text: root.detailTitle
              font.pixelSize: Style.font.display
              font.bold: true
            }
            PlainLabel {
              anchors.verticalCenter: parent.verticalCenter
              text: strings.t("escBack")
              opacity: 0.45
            }
          }

          // ---------- The bar's widgets ----------
          Column {
            visible: root.detail === "" && root.barApps.length > 0
            width: parent.width
            spacing: Style.space(8)

            Caption { text: strings.t("barApps") }
            Flow {
              width: parent.width
              spacing: Style.space(8)
              Repeater {
                model: root.barApps
                AppTile { required property var modelData; app: modelData }
              }
            }
          }

          // ---------- Cards ----------
          // Each card drops into the shortest column, so short cards
          // don't leave holes under them.
          Item {
            id: cards
            visible: root.detail === ""
            width: parent.width
            implicitHeight: 0
            readonly property real spacing: Style.space(12)
            readonly property int columns: Math.max(1, Math.floor((width + spacing) / (Style.space(340) + spacing)))
            readonly property real cardWidth: Math.floor((width - spacing * (columns - 1)) / columns)
            onWidthChanged: Qt.callLater(layout)
            Component.onCompleted: Qt.callLater(layout)

            function layout() {
              var heights = []
              for (var c = 0; c < columns; c++) heights.push(0)
              for (var i = 0; i < children.length; i++) {
                var card = children[i]
                if (!card.visible) continue
                var col = 0
                for (var k = 1; k < columns; k++) if (heights[k] < heights[col] - 1) col = k
                card.x = col * (cardWidth + spacing)
                card.y = heights[col]
                heights[col] += card.implicitHeight + spacing
              }
              implicitHeight = Math.max(0, Math.max.apply(null, heights) - spacing)
            }

            // CPU
            Card {
              icon: "󰻠"
              title: strings.t("cpu")
              value: root.percentText(root.cpu.total)
              valueColor: root.levelColor(root.cpu.total / 100)
              detail: "processes"

              Sparkline { values: root.cpuHistory; maximum: 100; lineColor: Commons.Color.accent }

              // One bar per thread.
              Row {
                width: parent.width
                height: Style.space(36)
                spacing: Style.space(3)
                visible: root.cpu.cores.length > 0
                Repeater {
                  model: root.cpu.cores
                  Item {
                    required property real modelData
                    width: Math.max(2, (parent.width - parent.spacing * (root.cpu.cores.length - 1)) / Math.max(1, root.cpu.cores.length))
                    height: parent.height
                    Rectangle { anchors.fill: parent; radius: Style.space(2); color: root.faint(0.08) }
                    Rectangle {
                      anchors.bottom: parent.bottom
                      width: parent.width
                      height: Math.max(1, parent.height * modelData / 100)
                      radius: Style.space(2)
                      color: root.levelColor(modelData / 100)
                    }
                  }
                }
              }

              Pair { label: strings.t("speed"); value: root.ghz(root.freq.average) + "  ·  " + strings.t("fastest").arg(root.ghz(root.freq.max)) }
              Pair { label: strings.t("load"); value: root.load[0] < 0 ? "—" : root.fmt(root.load[0], 2) + "  " + root.fmt(root.load[1], 2) + "  " + root.fmt(root.load[2], 2) }
              Pair { visible: !!root.info.cpu; label: strings.t("model"); value: String(root.info.cpu || "").replace(/\((R|TM)\)/g, "").replace(/\s+/g, " ") }
              Pair { visible: !!root.info.threads; label: strings.t("threads"); value: String(root.info.threads || "") }
            }

            // Memory
            Card {
              icon: "󰍛"
              title: strings.t("memory")
              value: root.memory.total > 0 ? root.percentText(root.memory.used * 100 / root.memory.total) : "—"
              valueColor: root.levelColor(root.memory.total > 0 ? root.memory.used / root.memory.total : 0)
              detail: "processes"

              Meter { fraction: root.memory.total > 0 ? root.memory.used / root.memory.total : 0 }
              Sparkline { values: root.memHistory; maximum: 100; lineColor: Commons.Color.accent }
              Pair { label: strings.t("used"); value: root.memory.total > 0 ? strings.t("ofTotal").arg(root.bytesText(root.memory.used)).arg(root.bytesText(root.memory.total)) : "—" }
              Pair { label: strings.t("available"); value: root.bytesText(root.memory.available) }
              Pair { label: strings.t("cached"); value: root.bytesText(root.memory.cached) }
              Pair {
                label: strings.t("swap")
                value: root.memory.swapTotal > 0 ? strings.t("ofTotal").arg(root.bytesText(root.memory.swapUsed)).arg(root.bytesText(root.memory.swapTotal)) : strings.t("none")
              }
            }

            // Desktop: everything the bar shows
            Card {
              icon: "󰍹"
              title: strings.t("desktop")
              value: root.windows.length > 0 ? strings.tn("windowsCount", root.windows.length).arg(root.fmt(root.windows.length)) : "—"
              detail: "desktop"

              Pair { label: "󰖩  " + strings.t("wifi"); value: root.wifi.name !== "" ? root.wifi.name + (root.wifi.signal >= 0 ? "  ·  " + root.percentText(root.wifi.signal) : "") : (root.wifi.wired !== "" ? root.wifi.wired : strings.t("notConnected")) }
              Pair { label: "󰂯  " + strings.t("bluetooth"); value: !root.bluetooth.powered ? strings.t("off") : root.bluetooth.devices.length > 0 ? root.bluetooth.devices.join(", ") : strings.t("noDevices") }
              Pair { label: "󰕾  " + strings.t("volume"); value: root.audioText(root.volume) }
              Pair { label: "󰍬  " + strings.t("microphone"); value: root.audioText(root.mic) }
              Pair { visible: root.brightness >= 0; label: "󰃠  " + strings.t("brightness"); value: root.percentText(root.brightness) }
              Pair { label: "󰚰  " + strings.t("updates"); value: root.updates < 0 ? "—" : root.updates === 0 ? strings.t("upToDate") : strings.tn("updatesCount", root.updates).arg(root.fmt(root.updates)) }
            }

            // Temperatures
            Card {
              icon: "󰔏"
              title: strings.t("temperatures")
              value: root.tempText(root.cpuTemp)
              valueColor: root.tempColor(root.cpuTemp)

              Sparkline { values: root.tempHistory; minimum: 30; maximum: 100; lineColor: root.tempColor(root.cpuTemp) }

              Repeater {
                model: Model.temperatureGroups(root.temps)
                Column {
                  required property var modelData
                  width: parent.width
                  spacing: Style.space(2)
                  Caption { text: modelData.chip }
                  Flow {
                    width: parent.width
                    spacing: Style.space(20)
                    Repeater {
                      model: modelData.sensors
                      Pair {
                        required property var modelData
                        width: (parent.width - parent.spacing) / 2
                        label: modelData.label
                        value: root.tempText(modelData.celsius)
                        valueColor: root.tempColor(modelData.celsius)
                      }
                    }
                  }
                }
              }
              Repeater {
                model: root.fans
                Pair { required property var modelData; label: strings.t("fan").arg(modelData.chip); value: root.fmt(modelData.rpm) + " RPM" }
              }
            }

            // Power
            Card {
              icon: "󱐋"
              title: strings.t("power")
              value: root.cpuBoss && root.cpuBoss.power >= 0 ? root.fmt(root.cpuBoss.power, 1) + " W" : root.profileText(root.profile)

              Pair { label: strings.t("powerProfile"); value: root.profileText(root.profile) }
              Pair {
                label: "CPU Boss"
                value: !root.cpuBoss ? strings.t("notInstalled")
                  : !root.cpuBoss.guard ? strings.t("guardOff")
                  : (root.cpuBoss.holding ? strings.t("guardCooling") : strings.t("guardKeeping")).arg(root.fmt(root.cpuBoss.tempLimit))
                valueColor: root.cpuBoss && root.cpuBoss.holding ? Commons.Color.warning : root.bar.foreground
              }
              Pair { visible: !!root.cpuBoss && root.cpuBoss.powerCap > 0; label: strings.t("powerCap"); value: root.cpuBoss ? root.fmt(root.cpuBoss.powerCap, 1) + " W" : "" }
              Pair { visible: !!root.cpuBoss && root.cpuBoss.throttles >= 0; label: strings.t("throttles"); value: root.cpuBoss ? root.fmt(root.cpuBoss.throttles) : "" }
              Repeater {
                model: root.gpus
                Pair {
                  required property var modelData
                  label: strings.t("gpu").arg(modelData.driver)
                  value: (modelData.mhz >= 0 ? root.fmt(modelData.mhz) + " MHz" : "—")
                    + (modelData.maxMhz > 0 ? "  ·  " + strings.t("fastest").arg(root.fmt(modelData.maxMhz) + " MHz") : "")
                    + (modelData.busy >= 0 ? "  ·  " + root.percentText(modelData.busy) : "")
                }
              }
              Repeater {
                model: root.batteries
                Pair {
                  required property var modelData
                  label: strings.t("battery")
                  value: root.percentText(modelData.percent) + (modelData.status !== "" ? "  ·  " + modelData.status : "")
                }
              }
              Note { visible: !root.cpuBoss; text: strings.t("powerNeedsRoot") }
            }

            // Network
            Card {
              icon: "󰛳"
              title: strings.t("network")
              value: root.networks.length > 0 ? "↓ " + root.rateText(root.downHistory.length ? root.downHistory[root.downHistory.length - 1] : 0) : "—"

              Sparkline { values: root.downHistory; lineColor: Commons.Color.accent; secondValues: root.upHistory }
              Repeater {
                model: root.networks
                Column {
                  required property var modelData
                  width: parent.width
                  Pair { label: modelData.name; value: modelData.address }
                  Pair { label: "↓ " + root.rateText(modelData.down); value: "↑ " + root.rateText(modelData.up); dim: true }
                }
              }
              Note { visible: root.networks.length === 0; text: strings.t("noNetwork") }
            }

            // Storage
            Card {
              icon: "󰋊"
              title: strings.t("storage")
              value: root.filesystems.length > 0 ? root.percentText(root.filesystems[0].used * 100 / root.filesystems[0].size) : "—"
              detail: "storage"

              Repeater {
                model: root.filesystems
                Column {
                  required property var modelData
                  width: parent.width
                  spacing: Style.space(3)
                  Pair { label: modelData.mount; value: strings.t("ofTotal").arg(root.bytesText(modelData.used)).arg(root.bytesText(modelData.size)) }
                  Meter { fraction: modelData.used / modelData.size }
                }
              }
              Repeater {
                model: root.disks
                Pair {
                  required property var modelData
                  label: modelData.name
                  value: strings.t("readWrite").arg(root.rateText(modelData.read)).arg(root.rateText(modelData.write))
                  dim: true
                }
              }
              Pair {
                visible: !!root.storageScan
                label: "node_modules"
                value: root.storageScan ? strings.tn("nodeSummary", root.storageScan.nodeCount).arg(root.fmt(root.storageScan.nodeCount)).arg(root.bytesText(root.storageScan.nodeTotal)) : ""
                valueColor: Commons.Color.warning
              }
              Note { text: root.storageScan ? strings.t("openForScan") : strings.t("openToScan") }
            }

            // Processes
            Card {
              icon: "󰓇"
              title: strings.t("processes")
              value: root.processTable.length > 0 ? root.countText(root.processTable.length) : "—"
              detail: "processes"

              Caption { text: strings.t("byCpu") }
              Repeater {
                model: root.topCpu
                Pair { required property var modelData; label: modelData.name; value: root.fmt(modelData.cpu, 1) + "%  ·  " + root.bytesText(modelData.rss) }
              }
              Caption { text: strings.t("byMemory") }
              Repeater {
                model: root.topMemory
                Pair { required property var modelData; label: modelData.name; value: root.bytesText(modelData.rss) }
              }
            }

            // Zed
            Card {
              icon: "󰅩"
              title: "Zed"
              value: root.zedApp.running ? root.bytesText(root.zedApp.rss) : strings.t("notRunning")
              detail: "zed"

              Pair { label: strings.t("processesLabel"); value: root.zedApp.running ? root.countText(root.zedApp.count) : "—" }
              Pair { label: strings.t("cpuLabel"); value: root.zedApp.running ? root.fmt(root.zedApp.cpu, 1) + "%" : "—" }
              Repeater {
                model: root.windows.filter(function(w) { return /zed/i.test(w.app) })
                Pair { required property var modelData; label: strings.t("workspaceN").arg(modelData.workspace); value: modelData.title }
              }
            }

            // Chromium
            Card {
              icon: "󰊯"
              title: "Chromium"
              value: root.chromiumApp.running ? root.bytesText(root.chromiumApp.rss) : strings.t("notRunning")
              detail: "browser"

              Pair { label: strings.t("processesLabel"); value: root.chromiumApp.running ? root.countText(root.chromiumApp.count) : "—" }
              Pair { label: strings.t("cpuLabel"); value: root.chromiumApp.running ? root.fmt(root.chromiumApp.cpu, 1) + "%" : "—" }
              Repeater {
                model: root.browserWindows
                Pair { required property var modelData; label: strings.t("workspaceN").arg(modelData.workspace); value: modelData.title }
              }
            }

            // Docker
            Card {
              icon: "󰡨"
              title: "Docker"
              value: !root.slowSeen ? "—" : strings.tn("runningCount", root.containers.length).arg(root.fmt(root.containers.length))
              detail: "docker"

              Repeater {
                model: root.dockerUsage
                Pair {
                  required property var modelData
                  label: modelData.type
                  value: strings.t("dockerCard").arg(modelData.size).arg(modelData.reclaimable)
                }
              }
              Repeater {
                model: root.containers
                Pair { required property var modelData; label: modelData.name; value: modelData.status }
              }
              Note { visible: !root.dockerScan; text: strings.t("dockerOpen") }
            }

            // Caches
            Card {
              icon: "󰃢"
              title: strings.t("cachesTitle")
              value: root.cacheItems ? root.bytesText(Model.cacheTotal(root.cacheItems)) : "—"
              detail: "caches"

              Repeater {
                model: root.cacheItems ? root.cacheItems.slice(0, 6) : []
                Pair { required property var modelData; label: root.cacheLabel(modelData); value: root.bytesText(modelData.size) }
              }
              Note { text: root.cacheItems ? strings.t("cachesOpen") : strings.t("cachesMeasure") }
            }

            // Packages
            Card {
              icon: "󰏗"
              title: strings.t("packages")
              value: root.packages ? root.countText(root.packageTotalsNow.count) : "—"
              detail: "packages"

              Repeater {
                model: root.packages ? Model.packageGroups(root.packages, "manager", "", 1).slice(0, 6) : []
                Pair { required property var modelData; label: modelData.key; value: strings.tn("packagesCount", modelData.count).arg(root.fmt(modelData.count)) + "  ·  " + root.bytesText(modelData.total) }
              }
              Note { text: root.packages ? strings.t("packagesOpen") : strings.t("packagesRead") }
            }

            // Services
            Card {
              icon: "󰒓"
              title: strings.t("services")
              value: !root.slowSeen ? "—" : root.failed.length > 0 ? strings.tn("failedCount", root.failed.length).arg(root.fmt(root.failed.length)) : strings.t("allRunning")
              valueColor: root.failed.length > 0 ? root.bar.urgent : root.bar.foreground

              Repeater {
                model: root.failed
                Pair { required property var modelData; label: modelData; value: strings.t("failed"); valueColor: root.bar.urgent }
              }
              Note { visible: root.slowSeen && root.failed.length === 0; text: strings.t("noFailed") }
            }
          }

          // ---------- Detail: processes ----------
          DetailGrid {
            visible: root.detail === "processes"

            Section {
              title: strings.t("byApp")
              Repeater {
                model: Model.groupedByName(root.processTable, 25)
                Pair {
                  required property var modelData
                  label: modelData.name + (modelData.count > 1 ? "  ×" + root.fmt(modelData.count) : "")
                  value: root.bytesText(modelData.rss) + "  ·  " + root.fmt(modelData.cpu, 1) + "%"
                }
              }
            }
            Section {
              title: strings.t("byCpu")
              Repeater {
                model: Model.topBy(root.processTable, "cpu", 25)
                Pair { required property var modelData; label: modelData.name + "  " + modelData.pid; value: root.fmt(modelData.cpu, 1) + "%  ·  " + root.bytesText(modelData.rss) }
              }
            }
            Section {
              title: strings.t("byMemory")
              Repeater {
                model: Model.topBy(root.processTable, "rss", 25)
                Pair { required property var modelData; label: modelData.name + "  " + modelData.pid; value: root.bytesText(modelData.rss) + "  ·  " + root.fmt(modelData.cpu, 1) + "%" }
              }
              Note { text: strings.t("cpuAverage") }
            }
          }

          // ---------- Detail: storage ----------
          Column {
            visible: root.detail === "storage"
            width: parent.width
            spacing: Style.space(12)

            Row {
              spacing: Style.space(12)
              Button {
                text: root.storageScanning ? strings.t("scanning") : root.storageScan ? strings.t("rescan") : strings.t("scanHome")
                iconText: "󰍉"
                iconSpinning: root.storageScanning
                bordered: true
                foreground: root.bar.foreground
                fontFamily: root.bar.fontFamily
                onClicked: root.scanStorage()
              }
              PlainLabel {
                anchors.verticalCenter: parent.verticalCenter
                opacity: 0.6
                text: root.storageScanning ? strings.t("stage." + root.storageStage)
                  : root.storageScan ? strings.t("scannedAgo").arg(root.agoText(root.storageScan.scanned)).arg(root.bytesText(root.storageScan.total))
                  : strings.t("scanExplain")
              }
            }

            DetailGrid {
              Section {
                title: strings.t("drives")
                Repeater {
                  model: root.filesystems
                  Column {
                    required property var modelData
                    width: parent.width
                    spacing: Style.space(3)
                    Pair { label: modelData.mount; value: strings.t("freeOf").arg(root.bytesText(modelData.free)).arg(root.bytesText(modelData.size)) }
                    Meter { fraction: modelData.used / modelData.size }
                  }
                }
              }
              Section {
                visible: !!root.storageScan
                title: strings.t("homeFolders")
                Repeater {
                  model: root.storageScan ? root.storageScan.top : []
                  SizeRow { required property var modelData; row: modelData; total: root.storageScan.total; onOpen: root.openFolder(modelData.path) }
                }
              }
              Section {
                visible: !!root.storageScan
                title: strings.t("biggestFolders")
                Repeater {
                  model: root.storageScan ? root.storageScan.inner : []
                  SizeRow { required property var modelData; row: modelData; total: root.storageScan.total; onOpen: root.openFolder(modelData.path) }
                }
              }
              Section {
                visible: !!root.storageScan
                title: "node_modules"
                value: root.storageScan ? strings.tn("nodeSummary", root.storageScan.nodeCount).arg(root.fmt(root.storageScan.nodeCount)).arg(root.bytesText(root.storageScan.nodeTotal)) : ""
                Repeater {
                  model: root.storageScan ? root.storageScan.node : []
                  SizeRow { required property var modelData; row: modelData; total: root.storageScan.nodeTotal; onOpen: root.openFolder(root.parentOf(modelData.path)) }
                }
                Note { text: strings.t("nodeHint") }
              }
              Section {
                visible: !!root.storageScan
                title: strings.t("biggestFiles")
                Repeater {
                  model: root.storageScan ? root.storageScan.files : []
                  SizeRow { required property var modelData; row: modelData; total: root.storageScan.total; onOpen: root.openFolder(root.parentOf(modelData.path)) }
                }
              }
              Section {
                visible: !!root.storageScan
                title: strings.t("caches")
                Repeater {
                  model: root.storageScan ? root.storageScan.caches : []
                  SizeRow { required property var modelData; row: modelData; total: root.storageScan.total; onOpen: root.openFolder(modelData.path) }
                }
                Note { text: strings.t("cachesHint") }
              }
            }
          }

          // ---------- Detail: Docker ----------
          Column {
            visible: root.detail === "docker"
            width: parent.width
            spacing: Style.space(12)

            RefreshRow { kind: "docker" }
            Note { visible: !root.quickScanning && !root.dockerScan; text: strings.t("dockerUnavailable") }

            DetailGrid {
              visible: !!root.dockerScan
              Section {
                title: strings.t("diskUse")
                Repeater {
                  model: root.dockerScan ? root.dockerScan.usage : []
                  Pair { required property var modelData; label: modelData.type; value: strings.t("dockerUsage").arg(modelData.total).arg(modelData.size).arg(modelData.reclaimable) }
                }
                Note { text: strings.t("dockerHint") }
              }
              Section {
                title: strings.t("containers")
                Repeater {
                  model: root.dockerScan ? root.dockerScan.containers : []
                  Pair {
                    required property var modelData
                    label: modelData.name + "  ·  " + modelData.image
                    value: modelData.status
                    valueColor: modelData.state === "running" ? Commons.Color.accent : root.bar.foreground
                  }
                }
                Note { visible: !!root.dockerScan && root.dockerScan.containers.length === 0; text: strings.t("none") }
              }
              Section {
                title: strings.t("images")
                Repeater {
                  model: root.dockerScan ? root.dockerScan.images : []
                  Pair { required property var modelData; label: modelData.name; value: modelData.size + "  ·  " + modelData.created }
                }
              }
              Section {
                title: strings.t("volumes")
                Repeater {
                  model: root.dockerScan ? root.dockerScan.volumes : []
                  Pair { required property var modelData; label: modelData.name; value: modelData.driver; dim: true }
                }
              }
            }
          }

          // ---------- Detail: Chromium ----------
          Column {
            visible: root.detail === "browser"
            width: parent.width
            spacing: Style.space(12)

            RefreshRow { kind: "browser" }
            Note { visible: !root.quickScanning && !root.browserScan; text: strings.t("browserMissing") }

            DetailGrid {
              Section {
                title: strings.t("running")
                value: root.chromiumApp.running ? root.bytesText(root.chromiumApp.rss) : strings.t("notRunning")
                Pair { label: strings.t("processesLabel"); value: root.countText(root.chromiumApp.count) }
                Pair { label: strings.t("cpuLabel"); value: root.fmt(root.chromiumApp.cpu, 1) + "%" }
                Caption { text: strings.t("windows") }
                Repeater {
                  model: root.browserWindows
                  Pair { required property var modelData; label: strings.t("workspaceN").arg(modelData.workspace); value: modelData.title }
                }
                Caption { text: strings.t("biggestProcesses") }
                Repeater {
                  model: Model.topBy(root.chromiumApp.members, "rss", 10)
                  Pair { required property var modelData; label: modelData.name + "  " + modelData.pid; value: root.bytesText(modelData.rss) + "  ·  " + root.fmt(modelData.cpu, 1) + "%" }
                }
                Note { text: strings.t("tabsHint") }
              }
              Section {
                visible: !!root.browserScan
                title: strings.t("profiles")
                value: root.browserScan ? root.bytesText(root.browserScan.profilesTotal) : ""
                Repeater {
                  model: root.browserScan ? root.browserScan.profiles : []
                  Column {
                    required property var modelData
                    width: parent.width
                    Pair { label: modelData.name; value: root.bytesText(modelData.size) }
                    Pair {
                      dim: true
                      label: strings.t("profileCounts").arg(root.countText(modelData.cookies)).arg(root.countText(modelData.sites))
                      value: strings.t("profileMore").arg(root.countText(modelData.history)).arg(root.countText(modelData.extensions))
                    }
                  }
                }
                Pair { visible: !!root.browserScan; label: strings.t("browserCache"); value: root.browserScan ? root.bytesText(root.browserScan.cache) : "" }
              }
              Section {
                visible: !!root.browserScan
                title: strings.t("cookieSites")
                Repeater {
                  model: root.browserScan ? root.browserScan.cookieSites : []
                  Pair { required property var modelData; label: modelData.site; value: strings.tn("cookiesCount", modelData.count).arg(root.fmt(modelData.count)) }
                }
                Note { text: strings.t("cookiesHint") }
              }
            }
          }

          // ---------- Detail: Zed ----------
          Column {
            visible: root.detail === "zed"
            width: parent.width
            spacing: Style.space(12)

            RefreshRow { kind: "zed" }

            DetailGrid {
              Section {
                title: strings.t("running")
                value: root.zedApp.running ? root.bytesText(root.zedApp.rss) : strings.t("notRunning")
                Repeater {
                  model: root.zedApp.members.slice(0, 40)
                  Pair {
                    required property var modelData
                    label: "    ".repeat(Math.min(4, modelData.depth)) + modelData.name
                    value: root.bytesText(modelData.rss) + "  ·  " + root.fmt(modelData.cpu, 1) + "%"
                  }
                }
                Note { text: strings.t("zedHint") }
              }
              Section {
                visible: !!root.zedScan
                title: strings.t("recentProjects")
                Repeater {
                  model: root.zedScan ? root.zedScan.recent : []
                  ClickRow {
                    required property var modelData
                    label: modelData.label
                    value: modelData.when
                    onOpen: root.openInZed(modelData.path)
                  }
                }
                Note { text: strings.t("recentHint") }
              }
              Section {
                visible: !!root.zedScan
                title: strings.t("zedData")
                Repeater {
                  model: root.zedScan ? root.zedScan.data : []
                  ClickRow { required property var modelData; label: modelData.label; value: root.bytesText(modelData.size); onOpen: root.openFolder(modelData.path) }
                }
              }
            }
          }

          // ---------- Detail: caches ----------
          Column {
            visible: root.detail === "caches"
            width: parent.width
            spacing: Style.space(12)

            Row {
              spacing: Style.space(12)
              Button {
                text: root.cachesLoading ? strings.t("measuring") : strings.t("measureAgain")
                iconText: "󰑐"
                iconSpinning: root.cachesLoading
                bordered: true
                foreground: root.bar.foreground
                fontFamily: root.bar.fontFamily
                enabled: !root.cachesLoading && root.clearingId === ""
                onClicked: root.loadCaches()
              }
              PlainLabel {
                anchors.verticalCenter: parent.verticalCenter
                text: root.clearingId !== "" ? strings.t("clearing")
                  : root.cacheMessage !== "" ? root.cacheMessage
                  : root.cacheItems ? strings.t("cachesSummary").arg(root.bytesText(Model.cacheTotal(root.cacheItems))) : strings.t("measuringExplain")
                opacity: 0.7
              }
            }

            DetailGrid {
              Repeater {
                model: root.cacheItems || []
                CacheCard { required property var modelData; item: modelData }
              }
            }
            Note { text: strings.t("cachesFooter") }
          }

          // ---------- Detail: packages ----------
          Column {
            visible: root.detail === "packages"
            width: parent.width
            spacing: Style.space(12)

            Flow {
              width: parent.width
              spacing: Style.space(8)
              Button {
                text: strings.t("byManager"); bordered: true; selected: root.packageMode === "manager"
                foreground: root.bar.foreground; fontFamily: root.bar.fontFamily
                onClicked: root.packageMode = "manager"
              }
              Button {
                text: strings.t("byPackager"); bordered: true; selected: root.packageMode === "packager"
                foreground: root.bar.foreground; fontFamily: root.bar.fontFamily
                onClicked: root.packageMode = "packager"
              }
              Button {
                text: strings.t("byReason"); bordered: true; selected: root.packageMode === "reason"
                foreground: root.bar.foreground; fontFamily: root.bar.fontFamily
                onClicked: root.packageMode = "reason"
              }
              TextField {
                id: packageSearch
                width: Style.space(260)
                placeholderText: strings.t("searchPackages")
                foreground: root.bar.foreground
                font.family: root.bar.fontFamily
                font.pixelSize: Style.font.bodySmall
                text: root.packageFilter
                onTextChanged: if (text !== root.packageFilter) root.packageFilter = text
                Keys.onEscapePressed: function(event) { if (text !== "") text = ""; else packageSearch.focus = false; event.accepted = true }
              }
              Button {
                text: root.packagesLoading ? strings.t("reading") : strings.t("refresh")
                iconText: "󰑐"
                iconSpinning: root.packagesLoading
                bordered: true
                foreground: root.bar.foreground
                fontFamily: root.bar.fontFamily
                onClicked: root.loadPackages()
              }
              PlainLabel {
                height: packageSearch.height
                verticalAlignment: Text.AlignVCenter
                visible: !!root.packages
                text: strings.t("packagesSummary").arg(root.countText(root.packageTotalsNow.count)).arg(root.bytesText(root.packageTotalsNow.size)).arg(root.countText(root.packageTotalsNow.managers))
                opacity: 0.7
              }
            }

            DetailGrid {
              Repeater {
                model: root.packageGroupsNow
                Section {
                  required property var modelData
                  title: root.groupLabel(modelData.key)
                  value: root.bytesText(modelData.total)
                  Caption {
                    text: strings.tn("packagesCount", modelData.count).arg(root.fmt(modelData.count))
                      + (root.packageMode !== "reason" && modelData.explicit < modelData.count ? "  ·  " + strings.t("askedCount").arg(root.fmt(modelData.explicit)) : "")
                  }
                  Repeater {
                    model: modelData.rows
                    Column {
                      required property var modelData
                      width: parent.width
                      Pair {
                        label: modelData.name + (modelData.version !== "" ? "  " + modelData.version : "")
                        value: modelData.size >= 0 ? root.bytesText(modelData.size) : "—"
                        valueColor: modelData.explicit ? root.bar.foreground : root.faint(0.6)
                      }
                      PlainLabel {
                        visible: modelData.manager === "pacman" && root.packageMode !== "packager" && modelData.packager !== ""
                        width: parent.width
                        elide: Text.ElideRight
                        text: strings.t("builtBy").arg(modelData.packager) + (modelData.explicit ? "" : "  ·  " + strings.t("dependency"))
                        opacity: 0.4
                        font.pixelSize: Style.font.caption
                      }
                    }
                  }
                  Note { visible: modelData.rows.length < modelData.count; text: strings.t("biggestShown").arg(root.fmt(modelData.rows.length)) }
                }
              }
            }
            Note { visible: !!root.packages && root.packageGroupsNow.length === 0; text: strings.t("noMatch") }
            Note { text: strings.t("packagesFooter") }
          }

          // ---------- Detail: desktop ----------
          DetailGrid {
            visible: root.detail === "desktop"

            Section {
              title: strings.t("windows")
              value: root.countText(root.windows.length)
              Repeater {
                model: root.windows
                Pair { required property var modelData; label: strings.t("workspaceN").arg(modelData.workspace) + "  ·  " + modelData.app; value: modelData.title }
              }
            }
            Section {
              title: strings.t("connections")
              Pair { label: strings.t("wifi"); value: root.wifi.name !== "" ? root.wifi.name : strings.t("notConnected") }
              Pair { visible: root.wifi.signal >= 0; label: strings.t("signal"); value: root.percentText(root.wifi.signal) }
              Pair { visible: root.wifi.wired !== ""; label: strings.t("wired"); value: root.wifi.wired }
              Repeater {
                model: root.networks
                Pair { required property var modelData; label: modelData.name; value: modelData.address }
              }
              Pair { label: strings.t("bluetooth"); value: root.bluetooth.powered ? strings.t("on") : strings.t("off") }
              Repeater {
                model: root.bluetooth.devices
                Pair { required property var modelData; label: "  " + modelData; value: strings.t("connected") }
              }
            }
            Section {
              title: strings.t("soundAndScreen")
              Pair { label: strings.t("volume"); value: root.audioText(root.volume) }
              Pair { label: strings.t("microphone"); value: root.audioText(root.mic) }
              Pair { label: strings.t("brightness"); value: root.brightness >= 0 ? root.percentText(root.brightness) : strings.t("notReported") }
              Pair { label: strings.t("updates"); value: root.updates < 0 ? "—" : root.updates === 0 ? strings.t("upToDate") : strings.tn("updatesCount", root.updates).arg(root.fmt(root.updates)) }
              Note { text: strings.t("updatesHint") }
            }
          }

          PlainLabel {
            text: strings.t("footer")
            opacity: 0.4
            font.pixelSize: Style.font.caption
          }
        }
      }
    }
  }

  // ---------- Pieces ----------

  function faint(alpha) { return Qt.rgba(root.bar.foreground.r, root.bar.foreground.g, root.bar.foreground.b, alpha) }

  // Every text here is plain: process names, paths, window titles, sensor
  // labels and container names come from the system and must never be read
  // as markup.
  component PlainLabel: Text {
    textFormat: Text.PlainText
    color: root.bar.foreground
    font.family: root.bar.fontFamily
    font.pixelSize: Style.font.bodySmall
  }

  component Caption: PlainLabel {
    opacity: 0.5
    font.pixelSize: Style.font.caption
    font.bold: true
    font.capitalization: Font.AllUppercase
  }

  component Note: PlainLabel {
    width: parent ? parent.width : 0
    wrapMode: Text.WordWrap
    opacity: 0.5
    font.pixelSize: Style.font.caption
  }

  component Chip: Rectangle {
    property alias text: chipLabel.text
    radius: height / 2
    color: root.faint(0.08)
    implicitWidth: Math.min(chipLabel.implicitWidth, Style.space(320)) + Style.space(24)
    implicitHeight: chipLabel.implicitHeight + Style.space(10)
    PlainLabel {
      id: chipLabel
      anchors.centerIn: parent
      width: Math.min(implicitWidth, Style.space(320))
      elide: Text.ElideRight
    }
  }

  component Card: Rectangle {
    id: card
    property string icon: ""
    property string title: ""
    property string value: ""
    property color valueColor: root.bar.foreground
    // The detail view a click opens; "" for none.
    property string detail: ""
    default property alias body: bodyColumn.children

    // The parent is the cards grid; ids inside the panel's content are out
    // of reach from here.
    width: parent && parent.cardWidth !== undefined ? parent.cardWidth : 0
    onImplicitHeightChanged: if (parent && parent.layout) Qt.callLater(parent.layout)
    onVisibleChanged: if (parent && parent.layout) Qt.callLater(parent.layout)
    implicitHeight: cardColumn.implicitHeight + Style.space(28)
    radius: Style.cornerRadius
    color: root.faint(cardMouse.containsMouse && detail !== "" ? 0.08 : 0.04)
    border.width: Math.max(1, Style.space(1))
    border.color: cardMouse.containsMouse && detail !== "" ? Qt.rgba(Commons.Color.accent.r, Commons.Color.accent.g, Commons.Color.accent.b, 0.6) : root.faint(0.08)
    Behavior on color { ColorAnimation { duration: Style.duration(120) } }

    MouseArea {
      id: cardMouse
      anchors.fill: parent
      hoverEnabled: true
      enabled: card.detail !== ""
      cursorShape: Qt.PointingHandCursor
      onClicked: root.showDetail(card.detail)
    }

    Column {
      id: cardColumn
      anchors.left: parent.left
      anchors.right: parent.right
      anchors.top: parent.top
      anchors.margins: Style.space(14)
      spacing: Style.space(10)

      Item {
        width: parent.width
        implicitHeight: Math.max(cardTitle.implicitHeight, cardValue.implicitHeight)
        PlainLabel {
          id: cardTitle
          anchors.left: parent.left
          anchors.verticalCenter: parent.verticalCenter
          text: card.icon + "  " + card.title + (card.detail !== "" ? "  ›" : "")
          font.pixelSize: Style.font.title
          font.bold: true
          opacity: 0.85
        }
        PlainLabel {
          id: cardValue
          anchors.right: parent.right
          anchors.left: cardTitle.right
          anchors.leftMargin: Style.space(12)
          anchors.verticalCenter: parent.verticalCenter
          horizontalAlignment: Text.AlignRight
          elide: Text.ElideRight
          text: card.value
          color: card.valueColor
          font.pixelSize: Style.font.display
          font.bold: true
          Behavior on color { ColorAnimation { duration: Style.duration(200) } }
        }
      }

      Column {
        id: bodyColumn
        width: parent.width
        spacing: Style.space(6)
      }
    }
  }

  // One widget from the bar: a click opens its own panel, and a few offer a
  // quick action (mute, Bluetooth, power profile) right here.
  component AppTile: Rectangle {
    id: tile
    property var app: ({})
    readonly property bool live: app.action !== "none"
    readonly property var quick: root.quickActionFor(app.id)
    readonly property string status: root.appStatus(app)

    width: Style.space(176)
    height: Style.space(64)
    radius: Style.cornerRadius
    color: root.faint(tileMouse.containsMouse && live ? 0.1 : 0.04)
    border.width: Math.max(1, Style.space(1))
    border.color: tileMouse.containsMouse && live ? Qt.rgba(Commons.Color.accent.r, Commons.Color.accent.g, Commons.Color.accent.b, 0.6) : root.faint(0.08)
    opacity: live ? 1 : 0.6
    Behavior on color { ColorAnimation { duration: Style.duration(120) } }

    MouseArea {
      id: tileMouse
      anchors.fill: parent
      hoverEnabled: true
      enabled: tile.live
      cursorShape: Qt.PointingHandCursor
      onClicked: root.openBarApp(tile.app)
    }

    PlainLabel {
      id: tileIcon
      anchors.left: parent.left
      anchors.leftMargin: Style.space(12)
      anchors.verticalCenter: parent.verticalCenter
      text: tile.app.icon || ""
      font.pixelSize: Style.font.display
      color: Commons.Color.accent
    }
    Column {
      anchors.left: tileIcon.right
      anchors.leftMargin: Style.space(10)
      anchors.right: quickButton.visible ? quickButton.left : parent.right
      anchors.rightMargin: Style.space(8)
      anchors.verticalCenter: parent.verticalCenter
      spacing: Style.space(2)
      PlainLabel { width: parent.width; elide: Text.ElideRight; text: tile.app.name || ""; font.bold: true }
      PlainLabel { width: parent.width; elide: Text.ElideRight; visible: text !== ""; text: tile.status; opacity: 0.6; font.pixelSize: Style.font.caption }
    }
    Button {
      id: quickButton
      visible: !!tile.quick
      anchors.right: parent.right
      anchors.rightMargin: Style.space(8)
      anchors.verticalCenter: parent.verticalCenter
      iconText: tile.quick ? tile.quick.icon : ""
      tooltipText: tile.quick ? tile.quick.tip : ""
      bordered: true
      foreground: root.bar.foreground
      fontFamily: root.bar.fontFamily
      onClicked: root.runQuickAction(tile.app.id)
    }
  }

  // One cache: its size, what it is, and Clear, which asks to be confirmed.
  component CacheCard: Section {
    id: cacheCard
    property var item: ({})
    readonly property bool armed: root.confirmId === item.id
    readonly property bool busy: root.clearingId === item.id
    title: root.cacheLabel(item)
    value: root.bytesText(item.size)

    Note { visible: text !== ""; text: root.cacheHint(cacheCard.item) }
    // Every folder Clear would empty, so nothing is cleared unseen.
    Repeater {
      model: (cacheCard.item.paths || []).filter(p => p !== "docker")
      ClickRow { required property string modelData; wrap: true; label: Model.tidyPath(modelData, root.home, 4096); value: ""; onOpen: root.openFolder(modelData) }
    }
    Row {
      spacing: Style.space(8)
      Button {
        text: cacheCard.busy ? strings.t("clearing")
          : cacheCard.armed ? strings.t("confirmClear").arg(root.bytesText(cacheCard.item.size))
          : cacheCard.item.root ? strings.t("clearRoot") : strings.t("clear")
        iconText: cacheCard.armed ? "󰀦" : "󰃢"
        iconSpinning: cacheCard.busy
        bordered: true
        selected: cacheCard.armed
        foreground: cacheCard.armed ? root.bar.urgent : root.bar.foreground
        fontFamily: root.bar.fontFamily
        enabled: cacheCard.item.size > 0 && root.clearingId === "" && !root.cachesLoading
        opacity: enabled ? 1 : 0.45
        onClicked: root.clearCache(cacheCard.item)
      }
      Button {
        visible: cacheCard.armed
        text: strings.t("cancel")
        bordered: true
        foreground: root.bar.foreground
        fontFamily: root.bar.fontFamily
        onClicked: root.cancelClear()
      }
    }
  }

  // A detail view's columns: sections side by side, as many as fit.
  component DetailGrid: Flow {
    width: parent ? parent.width : 0
    spacing: Style.space(12)
    readonly property int columns: Math.max(1, Math.floor((width + spacing) / (Style.space(420) + spacing)))
    readonly property real sectionWidth: Math.floor((width - spacing * (columns - 1)) / columns)
  }

  component Section: Rectangle {
    id: section
    property string title: ""
    property string value: ""
    default property alias body: sectionBody.children

    width: parent && parent.sectionWidth !== undefined ? parent.sectionWidth : (parent ? parent.width : 0)
    implicitHeight: sectionColumn.implicitHeight + Style.space(28)
    height: implicitHeight
    radius: Style.cornerRadius
    color: root.faint(0.04)
    border.width: Math.max(1, Style.space(1))
    border.color: root.faint(0.08)

    Column {
      id: sectionColumn
      anchors.left: parent.left
      anchors.right: parent.right
      anchors.top: parent.top
      anchors.margins: Style.space(14)
      spacing: Style.space(10)

      Item {
        width: parent.width
        implicitHeight: sectionTitle.implicitHeight
        PlainLabel {
          id: sectionTitle
          text: section.title
          font.pixelSize: Style.font.title
          font.bold: true
          opacity: 0.85
        }
        PlainLabel {
          anchors.right: parent.right
          anchors.left: sectionTitle.right
          anchors.leftMargin: Style.space(12)
          anchors.verticalCenter: sectionTitle.verticalCenter
          horizontalAlignment: Text.AlignRight
          elide: Text.ElideRight
          text: section.value
          font.pixelSize: Style.font.title
          font.bold: true
          color: Commons.Color.accent
        }
      }
      Column {
        id: sectionBody
        width: parent.width
        spacing: Style.space(6)
      }
    }
  }

  component RefreshRow: Row {
    property string kind: ""
    spacing: Style.space(12)
    Button {
      text: root.quickScanning ? strings.t("reading") : strings.t("refresh")
      iconText: "󰑐"
      iconSpinning: root.quickScanning
      bordered: true
      foreground: root.bar.foreground
      fontFamily: root.bar.fontFamily
      onClicked: root.runQuickScan(parent.kind)
    }
  }

  component Pair: Item {
    property string label: ""
    property string value: ""
    property color valueColor: root.bar.foreground
    property bool dim: false
    property bool wrap: false // show a long label in full, on more lines

    width: parent ? parent.width : 0
    implicitHeight: Math.max(pairLabel.implicitHeight, pairValue.implicitHeight)
    opacity: dim ? 0.7 : 1

    PlainLabel {
      id: pairLabel
      anchors.left: parent.left
      anchors.right: pairValue.left
      anchors.rightMargin: Style.space(8)
      text: parent.label
      opacity: 0.6
      elide: parent.wrap ? Text.ElideNone : Text.ElideRight
      wrapMode: parent.wrap ? Text.WrapAnywhere : Text.NoWrap
    }
    PlainLabel {
      id: pairValue
      anchors.right: parent.right
      width: Math.min(implicitWidth, Math.max(parent.width * 0.4, parent.width - pairLabel.implicitWidth - Style.space(12)))
      horizontalAlignment: Text.AlignRight
      elide: Text.ElideLeft
      text: parent.value
      color: parent.valueColor
    }
  }

  // A row that opens something: a folder, a project.
  component ClickRow: Item {
    id: clickRow
    property string label: ""
    property string value: ""
    property bool wrap: false
    signal open()

    width: parent ? parent.width : 0
    implicitHeight: clickPair.implicitHeight + Style.space(4)

    Rectangle {
      anchors.fill: parent
      anchors.margins: -Style.space(4)
      radius: Style.space(4)
      color: clickMouse.containsMouse ? root.faint(0.08) : "transparent"
    }
    Pair {
      id: clickPair
      anchors.verticalCenter: parent.verticalCenter
      label: clickRow.label
      value: clickRow.value
      wrap: clickRow.wrap
    }
    MouseArea {
      id: clickMouse
      anchors.fill: parent
      hoverEnabled: true
      cursorShape: Qt.PointingHandCursor
      onClicked: clickRow.open()
    }
  }

  // A path with its size, a bar for its share, and a click to open it.
  component SizeRow: Column {
    id: sizeRow
    property var row: ({ size: 0, label: "" })
    property real total: 1
    signal open()

    width: parent ? parent.width : 0
    spacing: Style.space(3)
    ClickRow {
      label: sizeRow.row.label
      value: root.bytesText(sizeRow.row.size)
      onOpen: sizeRow.open()
    }
    Meter { fraction: sizeRow.total > 0 ? sizeRow.row.size / sizeRow.total : 0; height: Style.space(3); calm: true }
  }

  component Meter: Item {
    property real fraction: 0
    // A share of a whole, not a level to worry about: always the accent.
    property bool calm: false
    width: parent ? parent.width : 0
    height: Style.space(6)
    Rectangle { anchors.fill: parent; radius: height / 2; color: root.faint(0.08) }
    Rectangle {
      height: parent.height
      radius: height / 2
      width: Math.max(height, parent.width * Model.clamp(parent.fraction, 0, 1))
      color: parent.calm ? Commons.Color.accent : root.levelColor(parent.fraction)
      Behavior on width { NumberAnimation { duration: Style.duration(250); easing.type: Easing.OutCubic } }
    }
  }

  // The last minute, one bar a second, newest on the right. With
  // secondValues, a thinner, fainter bar inside each (upload under download).
  component Sparkline: Item {
    id: spark
    property var values: []
    property var secondValues: []
    property real minimum: 0
    property real maximum: -1   // -1: scale to the largest value shown
    property color lineColor: Commons.Color.accent

    readonly property real ceiling: {
      if (maximum > 0) return maximum
      var m = 1
      for (var i = 0; i < values.length; i++) m = Math.max(m, values[i])
      for (var j = 0; j < secondValues.length; j++) m = Math.max(m, secondValues[j])
      return m * 1.15
    }
    readonly property real step: width / Model.historyLength

    width: parent ? parent.width : 0
    height: Style.space(40)
    visible: values.length > 1

    function scaled(v) {
      return Math.max(1, (Model.clamp(v, minimum, ceiling) - minimum) / Math.max(1, ceiling - minimum) * height)
    }

    Repeater {
      model: spark.values
      Rectangle {
        required property int index
        required property real modelData
        x: spark.width - (spark.values.length - index) * spark.step
        width: Math.max(1, spark.step - Style.space(1))
        height: spark.scaled(modelData)
        anchors.bottom: parent.bottom
        color: Qt.rgba(spark.lineColor.r, spark.lineColor.g, spark.lineColor.b, 0.55)
      }
    }
    Repeater {
      model: spark.secondValues
      Rectangle {
        required property int index
        required property real modelData
        x: spark.width - (spark.secondValues.length - index) * spark.step + spark.step * 0.3
        width: Math.max(1, spark.step * 0.4)
        height: spark.scaled(modelData)
        anchors.bottom: parent.bottom
        color: root.bar.foreground
        opacity: 0.45
      }
    }
  }
}
