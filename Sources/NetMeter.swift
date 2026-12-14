import Cocoa

// MARK: - 速度格式化

private let kUnits = ["B", "K", "M", "G", "T"]

/// 拆分为「数值 + 单位字母」，数值保持 3~4 字符宽度，避免状态栏文字宽度剧烈跳动
private func splitSpeed(_ bytesPerSec: Double) -> (value: String, unit: String) {
    var v = max(0, bytesPerSec)
    var idx = 0
    while v >= 1024, idx < kUnits.count - 1 {
        v /= 1024
        idx += 1
    }
    let num: String
    if idx == 0 {
        num = String(format: "%.0f", v)
    } else if v < 10 {
        num = String(format: "%.2f", v)
    } else if v < 100 {
        num = String(format: "%.1f", v)
    } else {
        num = String(format: "%.0f", v)
    }
    return (num, kUnits[idx])
}

/// 状态栏紧凑形式：1.24M
private func compactSpeed(_ bps: Double) -> String {
    let (v, u) = splitSpeed(bps)
    return "\(v)\(u)"
}

/// 菜单内完整形式：1.24 MB/s
private func fullSpeed(_ bps: Double) -> String {
    let (v, u) = splitSpeed(bps)
    return "\(v) \(u)B/s"
}

// MARK: - 网卡字节计数

/// 汇总所有物理网卡（en*）的收发字节数。loopback、awdl、utun 等虚拟接口不计入。
private func readCounters() -> (rx: UInt64, tx: UInt64) {
    var ifap: UnsafeMutablePointer<ifaddrs>?
    guard getifaddrs(&ifap) == 0, let base = ifap else { return (0, 0) }
    defer { freeifaddrs(ifap) }

    var rx: UInt64 = 0
    var tx: UInt64 = 0
    var cur: UnsafeMutablePointer<ifaddrs>? = base

    while let p = cur {
        let ifa = p.pointee
        cur = ifa.ifa_next
        guard let sa = ifa.ifa_addr,
              sa.pointee.sa_family == UInt8(AF_LINK),
              let raw = ifa.ifa_data else { continue }
        let name = String(cString: ifa.ifa_name)
        guard name.hasPrefix("en") else { continue }
        let d = raw.assumingMemoryBound(to: if_data.self).pointee
        rx &+= UInt64(d.ifi_ibytes)
        tx &+= UInt64(d.ifi_obytes)
    }
    return (rx, tx)
}

// MARK: - 历史曲线视图

final class SparkView: NSView {
    var downSamples: [Double] = []
    var upSamples: [Double] = []
    var peak: Double = 1024

    override var isFlipped: Bool { true }

    private let slotCount = 60

    override func draw(_ dirtyRect: NSRect) {
        let area = bounds.insetBy(dx: 12, dy: 10)

        NSColor.textColor.withAlphaComponent(0.055).setFill()
        NSBezierPath(roundedRect: area, xRadius: 7, yRadius: 7).fill()

        NSColor.textColor.withAlphaComponent(0.09).setStroke()
        for i in 1...3 {
            let y = area.minY + area.height * CGFloat(i) / 4
            let line = NSBezierPath()
            line.move(to: NSPoint(x: area.minX, y: y))
            line.line(to: NSPoint(x: area.maxX, y: y))
            line.lineWidth = 0.5
            line.stroke()
        }

        let top = max(peak, 1024)

        func makePath(_ samples: [Double]) -> NSBezierPath {
            let path = NSBezierPath()
            path.lineWidth = 1.6
            path.lineJoinStyle = .round
            path.lineCapStyle = .round
            guard !samples.isEmpty else { return path }
            let stepX = area.width / CGFloat(max(slotCount - 1, 1))
            for (i, value) in samples.enumerated() {
                let x = area.maxX - CGFloat(samples.count - 1 - i) * stepX
                let ratio = min(1.0, value / top)
                let y = area.maxY - 3 - CGFloat(ratio) * (area.height - 6)
                if i == 0 {
                    path.move(to: NSPoint(x: x, y: y))
                } else {
                    path.line(to: NSPoint(x: x, y: y))
                }
            }
            return path
        }

        NSColor.systemBlue.setStroke()
        makePath(downSamples).stroke()
        NSColor.systemOrange.setStroke()
        makePath(upSamples).stroke()

        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 9, weight: .medium),
            .foregroundColor: NSColor.secondaryLabelColor
        ]
        ("峰值 " + fullSpeed(peak) as NSString).draw(
            at: NSPoint(x: area.minX + 7, y: area.minY + 5),
            withAttributes: attrs
        )
    }
}

// MARK: - 状态栏两行文字

/// NSStatusBarButton 对多行 attributedTitle 的布局不可控：行高压到字体自然高度以下会裁掉
/// 字形顶部，放松又会整体下沉。这里改用自绘视图，垂直居中位置自己算。
final class StatusTextView: NSView {
    var lines: [String] = [] {
        didSet { needsDisplay = true }
    }

    private let font = NSFont.monospacedDigitSystemFont(ofSize: 9, weight: .regular)
    private let lineHeight: CGFloat = 10.6

    override var isFlipped: Bool { true }

    /// 返回 nil 让鼠标事件穿透到按钮，点击仍能弹出菜单
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        guard !lines.isEmpty else { return }

        let highlighted = (superview as? NSStatusBarButton)?.isHighlighted ?? false
        let color: NSColor = highlighted ? .selectedMenuItemTextColor : .labelColor

        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: color,
            .paragraphStyle: paragraph
        ]

        let total = CGFloat(lines.count) * lineHeight
        var y = (bounds.height - total) / 2

        for line in lines {
            let text = NSAttributedString(string: line, attributes: attrs)
            text.draw(in: NSRect(x: 0, y: y, width: bounds.width, height: lineHeight))
            y += lineHeight
        }
    }
}

// MARK: - 显示模式

enum DisplayMode: Int {
    case both = 0
    case downloadOnly = 1
    case uploadOnly = 2
}

// MARK: - 主逻辑

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem!
    private var statusView: StatusTextView!
    private let menu = NSMenu()

    private var chartView: SparkView!
    private var downItem: NSMenuItem!
    private var upItem: NSMenuItem!
    private var modeItems: [NSMenuItem] = []
    private var intervalItems: [NSMenuItem] = []
    private var loginItem: NSMenuItem!

    private var timer: Timer?
    private var prevRx: UInt64 = 0
    private var prevTx: UInt64 = 0
    private var prevTime: CFAbsoluteTime = 0

    private var downBps: Double = 0
    private var upBps: Double = 0
    private var peak: Double = 1024
    private var downHistory: [Double] = []
    private var upHistory: [Double] = []

    private var mode: DisplayMode = .both
    private var interval: Double = 1.0

    /// 菜单是否正展开，决定面板和曲线要不要重绘
    private var menuOpen = false
    /// 上一次真正写到状态栏的文字，用于跳过无变化的合成
    private var lastRenderedSignature = ""

    private let agentLabel = "com.cy27.netmeter"

    /// 所有可选的刷新间隔（秒）。省电靠选大间隔实现，不额外设总开关。
    private let intervalOptions: [(String, Double)] = [
        ("0.5 秒", 0.5), ("1 秒", 1.0), ("2 秒", 2.0), ("5 秒", 5.0), ("10 秒", 10.0)
    ]

    // MARK: 生命周期

    func applicationDidFinishLaunching(_ notification: Notification) {
        loadPreferences()
        buildStatusItem()
        buildMenu()
        primeCounters()
        scheduleTimer()
        render()
    }

    func applicationWillTerminate(_ notification: Notification) {
        timer?.invalidate()
    }

    private func loadPreferences() {
        let defaults = UserDefaults.standard
        if defaults.object(forKey: "mode") != nil {
            mode = DisplayMode(rawValue: defaults.integer(forKey: "mode")) ?? .both
        }
        if defaults.object(forKey: "interval") != nil {
            let saved = defaults.double(forKey: "interval")
            if intervalOptions.contains(where: { $0.1 == saved }) { interval = saved }
        }
    }

    // MARK: 状态栏

    private func buildStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: statusWidth)
        if let button = statusItem.button {
            button.toolTip = "网速监控"
            statusView = StatusTextView(frame: button.bounds)
            statusView.autoresizingMask = [.width, .height]
            button.addSubview(statusView)
        }
        statusItem.menu = menu
    }

    /// 两行堆叠布局，宽度固定，避免数字位数变化时挤动相邻图标
    private var statusWidth: CGFloat {
        46
    }

    private func applyStatusWidth() {
        statusItem.length = statusWidth
        if let button = statusItem.button {
            statusView?.frame = button.bounds
        }
    }

    /// 每行形如 "1.16M/s"
    private var statusLines: [String] {
        let down = compactSpeed(downBps) + "/s"
        let up = compactSpeed(upBps) + "/s"
        switch mode {
        case .both:         return [down, up]
        case .downloadOnly: return [down]
        case .uploadOnly:   return [up]
        }
    }

    // MARK: 菜单

    private func buildMenu() {
        menu.removeAllItems()
        menu.autoenablesItems = false
        menu.delegate = self

        let chartItem = NSMenuItem()
        chartView = SparkView(frame: NSRect(x: 0, y: 0, width: 256, height: 86))
        chartItem.view = chartView
        menu.addItem(chartItem)
        menu.addItem(.separator())

        downItem = NSMenuItem(title: "下载  --", action: nil, keyEquivalent: "")
        upItem = NSMenuItem(title: "上传  --", action: nil, keyEquivalent: "")
        for item in [downItem!, upItem!] {
            item.isEnabled = false
            item.attributedTitle = detailTitle("", value: "--")
            menu.addItem(item)
        }
        menu.addItem(.separator())

        // 显示内容
        let modeParent = NSMenuItem(title: "显示内容", action: nil, keyEquivalent: "")
        let modeMenu = NSMenu()
        let modeTitles = ["上传 + 下载", "仅下载", "仅上传"]
        for (i, title) in modeTitles.enumerated() {
            let item = NSMenuItem(title: title, action: #selector(chooseMode(_:)), keyEquivalent: "")
            item.target = self
            item.tag = i
            item.state = (mode.rawValue == i) ? .on : .off
            modeMenu.addItem(item)
            modeItems.append(item)
        }
        modeParent.submenu = modeMenu
        menu.addItem(modeParent)

        // 刷新频率
        let intervalParent = NSMenuItem(title: "刷新频率", action: nil, keyEquivalent: "")
        let intervalMenu = NSMenu()
        for (title, value) in intervalOptions {
            let item = NSMenuItem(title: title, action: #selector(chooseInterval(_:)), keyEquivalent: "")
            item.target = self
            item.tag = Int(value * 100)
            item.state = (interval == value) ? .on : .off
            intervalMenu.addItem(item)
            intervalItems.append(item)
        }
        intervalParent.submenu = intervalMenu
        menu.addItem(intervalParent)

        menu.addItem(.separator())

        loginItem = NSMenuItem(title: "开机自动启动", action: #selector(toggleLogin(_:)), keyEquivalent: "")
        loginItem.target = self
        loginItem.state = isLoginEnabled() ? .on : .off
        menu.addItem(loginItem)

        menu.addItem(.separator())

        let aboutItem = NSMenuItem(title: "关于 网速监控", action: #selector(showAbout), keyEquivalent: "")
        aboutItem.target = self
        menu.addItem(aboutItem)

        let quitItem = NSMenuItem(title: "退出", action: #selector(quit), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)
    }

    private func detailTitle(_ name: String, value: String) -> NSAttributedString {
        let result = NSMutableAttributedString()
        result.append(NSAttributedString(
            string: name + "  ",
            attributes: [
                .font: NSFont.systemFont(ofSize: 13),
                .foregroundColor: NSColor.secondaryLabelColor
            ]
        ))
        result.append(NSAttributedString(
            string: value,
            attributes: [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .medium),
                .foregroundColor: NSColor.labelColor
            ]
        ))
        return result
    }

    // MARK: 采样

    private func primeCounters() {
        let (rx, tx) = readCounters()
        prevRx = rx
        prevTx = tx
        prevTime = CFAbsoluteTimeGetCurrent()
    }

    /// menuActive 为真时把间隔压到最多 1 秒，菜单展开期间读数才跟手
    private func scheduleTimer(menuActive: Bool = false) {
        timer?.invalidate()
        let iv = menuActive ? min(interval, 1.0) : interval
        let t = Timer(timeInterval: iv, target: self, selector: #selector(tick), userInfo: nil, repeats: true)
        // 容差让系统把这次唤醒与其他定时器合并；间隔越长放得越宽，上限 2 秒
        t.tolerance = min(iv * 0.2, 2.0)
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    @objc private func tick() {
        let now = CFAbsoluteTimeGetCurrent()
        let (rx, tx) = readCounters()

        let dt = now - prevTime
        if dt > 0.05 {
            // 32 位计数器回绕或接口重置时，new < old，此时按 0 处理
            let deltaRx = rx >= prevRx ? rx - prevRx : 0
            let deltaTx = tx >= prevTx ? tx - prevTx : 0
            let instDown = Double(deltaRx) / dt
            let instUp = Double(deltaTx) / dt
            downBps = downBps * 0.25 + instDown * 0.75
            upBps = upBps * 0.25 + instUp * 0.75
        }

        prevRx = rx
        prevTx = tx
        prevTime = now

        downHistory.append(downBps)
        upHistory.append(upBps)
        if downHistory.count > 60 { downHistory.removeFirst(downHistory.count - 60) }
        if upHistory.count > 60 { upHistory.removeFirst(upHistory.count - 60) }

        let currentMax = max(downBps, upBps)
        peak = max(currentMax, peak * 0.97)
        if peak < 1024 { peak = 1024 }

        render()
    }

    private func render() {
        guard statusItem != nil else { return }

        // 状态栏文字内容没变就不重绘：省掉每秒一次的图层合成
        let signature = statusLines.joined(separator: "|")
        if signature != lastRenderedSignature {
            lastRenderedSignature = signature
            statusView?.lines = statusLines
        }

        // 菜单没展开时，面板文字和曲线都不可见，不做任何更新
        guard menuOpen else { return }

        downItem.attributedTitle = detailTitle("下载", value: fullSpeed(downBps))
        upItem.attributedTitle = detailTitle("上传", value: fullSpeed(upBps))

        chartView.downSamples = downHistory
        chartView.upSamples = upHistory
        chartView.peak = peak
        chartView.needsDisplay = true
    }

    // MARK: 菜单展开/收起

    func menuWillOpen(_ menu: NSMenu) {
        menuOpen = true
        scheduleTimer(menuActive: true)
        render()
    }

    func menuDidClose(_ menu: NSMenu) {
        menuOpen = false
        scheduleTimer()
    }

    // MARK: 交互

    @objc private func chooseMode(_ sender: NSMenuItem) {
        guard let m = DisplayMode(rawValue: sender.tag) else { return }
        mode = m
        UserDefaults.standard.set(m.rawValue, forKey: "mode")
        for item in modeItems {
            item.state = (item.tag == m.rawValue) ? .on : .off
        }
        applyStatusWidth()
        render()
    }

    @objc private func chooseInterval(_ sender: NSMenuItem) {
        let value = Double(sender.tag) / 100.0
        interval = value
        UserDefaults.standard.set(value, forKey: "interval")
        for item in intervalItems {
            item.state = (item.tag == sender.tag) ? .on : .off
        }
        scheduleTimer(menuActive: menuOpen)
    }

    @objc private func toggleLogin(_ sender: NSMenuItem) {
        setLogin(!isLoginEnabled())
        sender.state = isLoginEnabled() ? .on : .off
    }

    /// 把秒数格式化成 "1 秒" / "0.5 秒"
    private func intervalText(_ value: Double) -> String {
        value == value.rounded() ? "\(Int(value)) 秒" : "\(value) 秒"
    }

    @objc private func showAbout() {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "网速监控"
        alert.informativeText = """
        菜单栏实时网速监控 · 1.0

        采样间隔 \(intervalText(interval))，
        统计所有物理网卡（Wi-Fi、以太网、USB 网卡）的收发字节数。

        点击菜单栏数字可查看实时详情与最近 60 次采样的流量曲线。

        关于耗电：想省电就把刷新频率调大（5 秒或 10 秒）。另外程序本身
        已经做了三件事——数字没变化时不重绘状态栏、菜单关闭时不绘制曲线、
        放宽定时器容差让系统合并唤醒；菜单展开期间会自动临时提速，保证读数跟手。
        """
        alert.alertStyle = .informational
        alert.addButton(withTitle: "好")
        alert.runModal()
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }

    // MARK: 开机自启（LaunchAgent）

    private var agentURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents/\(agentLabel).plist")
    }

    private func isLoginEnabled() -> Bool {
        FileManager.default.fileExists(atPath: agentURL.path)
    }

    private func setLogin(_ enabled: Bool) {
        if enabled {
            let exe = Bundle.main.executablePath ?? ""
            let plist = """
            <?xml version="1.0" encoding="UTF-8"?>
            <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
            <plist version="1.0">
            <dict>
                <key>Label</key>
                <string>\(agentLabel)</string>
                <key>ProgramArguments</key>
                <array>
                    <string>\(exe)</string>
                </array>
                <key>RunAtLoad</key>
                <true/>
                <key>KeepAlive</key>
                <false/>
                <key>LimitLoadToSessionType</key>
                <string>Aqua</string>
                <key>ProcessType</key>
                <string>Interactive</string>
            </dict>
            </plist>
            """
            let dir = agentURL.deletingLastPathComponent()
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try? plist.write(to: agentURL, atomically: true, encoding: .utf8)
        } else {
            try? FileManager.default.removeItem(at: agentURL)
        }
    }
}

// MARK: - 入口

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
