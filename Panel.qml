import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "Model.js" as Model

// Omarchy Everything: a bar icon that drops down a screen-sized panel with
// every vital the machine will tell a normal user: CPU, memory,
// temperatures, power, network, storage, processes, containers and
// services.
//
// It reads nothing while closed. While open, collect.sh takes a read-only
// snapshot once a second (and the slower parts every five), and Model.js
// turns it into numbers. No root, no network, no writes.
Panel {
  id: root
  moduleName: "io.github.clarkesp.omarchy-everything"
  ipcTarget: "io.github.clarkesp.omarchy-everything"

  Commons.Translations { id: strings; directory: Qt.resolvedUrl("i18n") }

  readonly property string script: decodeURIComponent(String(Qt.resolvedUrl("collect.sh")).replace(/^file:\/\//, ""))

  // The latest readings.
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
  property var topCpu: []
  property var topMemory: []
  property var info: ({})
  property var containers: []
  property var failed: []
  property bool slowSeen: false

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
  property real prevAt: 0
  property int ticks: 0

  function sample() {
    if (collector.running) return
    collector.command = ["sh", root.script].concat(root.ticks % 5 === 0 ? ["slow"] : [])
    root.ticks++
    collector.running = true
  }

  function ingest(text) {
    var s = Model.sections(text)
    var now = Date.now()
    var seconds = root.prevAt > 0 ? (now - root.prevAt) / 1000 : 0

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
    root.cpuBoss = Model.cpuBoss(s.cpuboss, now)

    var net = Model.netCounters(s.net)
    root.networks = Model.networks(root.prevNet, net, seconds, Model.addresses(s.ip))
    root.prevNet = net
    var disk = Model.diskCounters(s.disk)
    root.disks = Model.disks(root.prevDisk, disk, seconds)
    root.prevDisk = disk
    root.filesystems = Model.filesystems(s.df)
    root.topCpu = Model.processes(s.pscpu)
    root.topMemory = Model.processes(s.psmem)

    if (s.info !== undefined) {
      root.info = Model.keyValues(s.info)
      root.containers = Model.containers(s.docker)
      root.failed = Model.failedUnits(s.failed)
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
    root.prevAt = now
  }

  // ---------- Formatting ----------
  function fmt(value, decimals) { return Commons.I18n.formatNumber(value, decimals || 0) }
  function bytesText(n) {
    var b = Model.bytes(n)
    return fmt(b[0], b[1] === "B" ? 0 : Model.decimalsFor(b[0])) + " " + b[1]
  }
  function rateText(n) { return strings.t("perSecond").arg(bytesText(n)) }
  function percentText(n) { return n < 0 ? "—" : fmt(Math.round(n)) + "%" }
  function tempText(c) { return c < 0 ? "—" : fmt(Math.round(c)) + " °C" }
  function ghz(mhz) { return mhz < 0 ? "—" : fmt(mhz / 1000, 1) + " GHz" }
  function uptimeText(seconds) {
    if (seconds < 0) return ""
    var u = Model.uptimeParts(seconds)
    if (u.days > 0) return strings.t("upDays").arg(fmt(u.days)).arg(fmt(u.hours))
    return strings.t("upHours").arg(fmt(u.hours)).arg(fmt(u.minutes))
  }
  function profileText(p) {
    if (p === "power-saver") return Commons.I18n.t("power.profilePowerSaver", "Power-saver")
    if (p === "performance") return Commons.I18n.t("power.profilePerformance", "Performance")
    if (p === "balanced") return Commons.I18n.t("power.profileBalanced", "Balanced")
    return "—"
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

  onOpenedChanged: {
    if (opened) {
      // Rates need two snapshots; take the first now, not a second late.
      root.prevAt = 0
      root.ticks = 0
      root.sample()
    }
  }

  Process {
    id: collector
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: root.ingest(text)
    }
  }

  Timer {
    interval: 1000
    running: root.opened
    repeat: true
    onTriggered: root.sample()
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
      onMoveRequested: function(dx, dy) { flick.contentY = Model.clamp(flick.contentY + dy * Style.space(80), 0, Math.max(0, flick.contentHeight - flick.height)) }
      onActivateRequested: root.close()
      onCloseRequested: root.close()
      onTabRequested: function(direction) { root.switchPanel(direction) }
      // Each opening starts at the top.
      Connections {
        target: root
        function onOpenedChanged() { if (root.opened) flick.contentY = 0 }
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

          // ---------- Header ----------
          Item {
            width: parent.width
            implicitHeight: Math.max(titleColumn.implicitHeight, profileChip.implicitHeight)

            Column {
              id: titleColumn
              anchors.left: parent.left
              anchors.right: profileChip.left
              anchors.rightMargin: Style.space(12)
              spacing: Style.space(2)

              PlainLabel {
                text: "󰨇  " + strings.t("title")
                font.pixelSize: Style.font.display
                font.bold: true
              }
              PlainLabel {
                width: parent.width
                text: root.headline !== "" ? root.headline : strings.t("reading")
                opacity: 0.65
                elide: Text.ElideRight
              }
            }

            Rectangle {
              id: profileChip
              anchors.right: parent.right
              anchors.verticalCenter: parent.verticalCenter
              visible: root.profile !== ""
              radius: height / 2
              color: Qt.rgba(root.bar.foreground.r, root.bar.foreground.g, root.bar.foreground.b, 0.08)
              implicitWidth: chipText.implicitWidth + Style.space(24)
              implicitHeight: chipText.implicitHeight + Style.space(10)
              PlainLabel {
                id: chipText
                anchors.centerIn: parent
                text: strings.t("profile").arg(root.profileText(root.profile))
                font.pixelSize: Style.font.bodySmall
              }
            }
          }

          // ---------- Cards ----------
          // Each card drops into the shortest column, so short cards
          // don't leave holes under them.
          Item {
            id: cards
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
                    Rectangle { anchors.fill: parent; radius: Style.space(2); color: Qt.rgba(root.bar.foreground.r, root.bar.foreground.g, root.bar.foreground.b, 0.08) }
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
                  PlainLabel { text: modelData.chip; opacity: 0.5; font.pixelSize: Style.font.caption; font.bold: true }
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
                Pair {
                  required property var modelData
                  label: strings.t("fan").arg(modelData.chip)
                  value: root.fmt(modelData.rpm) + " RPM"
                }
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
              PlainLabel {
                visible: !root.cpuBoss
                width: parent.width
                wrapMode: Text.WordWrap
                text: strings.t("powerNeedsRoot")
                opacity: 0.5
                font.pixelSize: Style.font.caption
              }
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
              PlainLabel { visible: root.networks.length === 0; text: strings.t("noNetwork"); opacity: 0.5 }
            }

            // Storage
            Card {
              icon: "󰋊"
              title: strings.t("storage")
              value: root.filesystems.length > 0 ? root.percentText(root.filesystems[0].used * 100 / root.filesystems[0].size) : "—"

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
            }

            // Processes
            Card {
              icon: "󰓇"
              title: strings.t("processes")
              value: root.topCpu.length > 0 ? root.topCpu[0].name : "—"

              PlainLabel { text: strings.t("byCpu"); opacity: 0.5; font.pixelSize: Style.font.caption; font.bold: true }
              Repeater {
                model: root.topCpu
                Pair {
                  required property var modelData
                  label: modelData.name
                  value: root.fmt(modelData.cpu, 1) + "%  ·  " + root.bytesText(modelData.rss)
                }
              }
              PlainLabel { text: strings.t("byMemory"); opacity: 0.5; font.pixelSize: Style.font.caption; font.bold: true }
              Repeater {
                model: root.topMemory
                Pair {
                  required property var modelData
                  label: modelData.name
                  value: root.bytesText(modelData.rss)
                }
              }
            }

            // Containers and services
            Card {
              icon: "󰡨"
              title: strings.t("services")
              value: !root.slowSeen ? "—" : root.failed.length > 0 ? strings.tn("failedCount", root.failed.length).arg(root.fmt(root.failed.length)) : strings.t("allRunning")
              valueColor: root.failed.length > 0 ? root.bar.urgent : root.bar.foreground

              Repeater {
                model: root.failed
                Pair { required property var modelData; label: modelData; value: strings.t("failed"); valueColor: root.bar.urgent }
              }
              PlainLabel { text: strings.t("containers"); opacity: 0.5; font.pixelSize: Style.font.caption; font.bold: true }
              Repeater {
                model: root.containers
                Pair { required property var modelData; label: modelData.name; value: modelData.status }
              }
              PlainLabel { visible: root.slowSeen && root.containers.length === 0; text: strings.t("noContainers"); opacity: 0.5 }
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

  // Every text here is plain: process names, sensor labels and container
  // names come from the system and must never be read as markup.
  component PlainLabel: Text {
    textFormat: Text.PlainText
    color: root.bar.foreground
    font.family: root.bar.fontFamily
    font.pixelSize: Style.font.bodySmall
  }

  component Card: Rectangle {
    id: card
    property string icon: ""
    property string title: ""
    property string value: ""
    property color valueColor: root.bar.foreground
    default property alias body: bodyColumn.children

    width: cards.cardWidth
    onImplicitHeightChanged: Qt.callLater(cards.layout)
    implicitHeight: cardColumn.implicitHeight + Style.space(28)
    radius: Style.cornerRadius
    color: Qt.rgba(root.bar.foreground.r, root.bar.foreground.g, root.bar.foreground.b, 0.04)
    border.width: Math.max(1, Style.space(1))
    border.color: Qt.rgba(root.bar.foreground.r, root.bar.foreground.g, root.bar.foreground.b, 0.08)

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
          text: card.icon + "  " + card.title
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
          elide: Text.ElideLeft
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

  component Pair: Item {
    property string label: ""
    property string value: ""
    property color valueColor: root.bar.foreground
    property bool dim: false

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
      elide: Text.ElideRight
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

  component Meter: Item {
    property real fraction: 0
    width: parent ? parent.width : 0
    height: Style.space(6)
    Rectangle { anchors.fill: parent; radius: height / 2; color: Qt.rgba(root.bar.foreground.r, root.bar.foreground.g, root.bar.foreground.b, 0.08) }
    Rectangle {
      height: parent.height
      radius: height / 2
      width: Math.max(height, parent.width * Model.clamp(parent.fraction, 0, 1))
      color: root.levelColor(parent.fraction)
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
