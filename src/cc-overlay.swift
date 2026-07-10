// cc-overlay.swift — Claude Code 停下时在 Terminal 窗口上覆盖浅绿色透明遮罩
//
// 行为：
//   • 找到 Terminal.app 最前面的窗口，用浅绿色半透明无边框窗口覆盖它
//   • 跟随 Terminal 窗口移动 / 缩放（0.3s 轮询）
//   • 点击遮罩任意位置 → 立即关闭退出（用户「点击窗口恢复正常」）
//   • PID 文件 ~/.claude/cc-overlay.pid：去重 + 供外部 hook 关闭
//   • 收到 SIGTERM/SIGHUP/SIGINT → 优雅退出并清理 PID 文件
//
// 用法：
//   cc-overlay [--alpha 0.22] [--rgb 0.30,0.95,0.40] [--label "…"] [--sound Ping] [--no-sound]
//
// 编译：
//   swiftc -O cc-overlay.swift -o cc-overlay -framework Cocoa

import Cocoa
import Foundation

// MARK: - 全局配置 / 常量

let home = NSHomeDirectory()
let pidFile = (home as NSString).appendingPathComponent(".claude/cc-overlay.pid")

struct Config {
    var alpha: Double = 0.22
    var r: Double = 0.30
    var g: Double = 0.95
    var b: Double = 0.40
    var label: String = "Claude Code 已停下 · 点击任意处恢复"
    var sound: String = "Ping"   // 遮罩首次弹出时播放的系统音效；空字符串=静音
    var bindBounds: NSRect? = nil // --bind-bounds "l,t,r,b"：按 bounds 精确匹配触发的窗口（由 cc-focus.sh 传入）
}

func parseArgs() -> Config {
    var c = Config()
    let args = CommandLine.arguments
    var i = 1
    while i < args.count {
        let a = args[i]
        switch a {
        case "--alpha":
            if i + 1 < args.count, let v = Double(args[i+1]) { c.alpha = v; i += 1 }
        case "--rgb":
            if i + 1 < args.count {
                let parts = args[i+1].split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
                if parts.count == 3 { c.r = parts[0]; c.g = parts[1]; c.b = parts[2]; i += 1 }
            }
        case "--label":
            if i + 1 < args.count { c.label = args[i+1]; i += 1 }
        case "--no-label":
            c.label = ""
        case "--sound":
            if i + 1 < args.count { c.sound = args[i+1]; i += 1 }
        case "--no-sound":
            c.sound = ""
        case "--bind-bounds":
            if i + 1 < args.count {
                let parts = args[i+1].split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
                if parts.count == 4 {
                    // AppleScript bounds {left, top, right, bottom}（屏幕坐标，左上原点）→ 存成 X,Y,W,H 用于和 CGWindowBounds 比对
                    c.bindBounds = NSRect(x: parts[0], y: parts[1], width: parts[2] - parts[0], height: parts[3] - parts[1])
                    i += 1
                }
            }
        default:
            break
        }
        i += 1
    }
    return c
}

let config = parseArgs()

// MARK: - PID 管理 / 信号

func writePid() {
    try? String(ProcessInfo.processInfo.processIdentifier).write(toFile: pidFile, atomically: true, encoding: .utf8)
}

func cleanup() {
    // 仅当 PID 文件里写的是自己才删，避免误删后启动的实例
    if let s = try? String(contentsOfFile: pidFile, encoding: .utf8),
       let p = Int(s.trimmingCharacters(in: .whitespacesAndNewlines)),
       p == ProcessInfo.processInfo.processIdentifier {
        try? FileManager.default.removeItem(atPath: pidFile)
    }
}

// 去重：若已有实例在跑，先 SIGTERM 让它退出
func killExisting() {
    guard let s = try? String(contentsOfFile: pidFile, encoding: .utf8),
          let oldPid = Int32(s.trimmingCharacters(in: .whitespacesAndNewlines)),
          kill(oldPid, 0) == 0 else { return }
    kill(oldPid, SIGTERM)
    for _ in 0..<30 {                       // 最多等 1.5s
        if kill(oldPid, 0) != 0 { break }
        usleep(50_000)
    }
    if kill(oldPid, 0) == 0 {               // 还不死，强杀
        kill(oldPid, SIGKILL)
        usleep(100_000)
    }
}

// 信号 → 优雅退出（exit 是 async-signal-safe，atexit 会跑 cleanup）
signal(SIGTERM) { _ in exit(0) }
signal(SIGHUP)  { _ in exit(0) }
signal(SIGINT)  { _ in exit(0) }
atexit(cleanup)

// MARK: - 找 Terminal 最前面窗口的 frame（NS 坐标系，左下原点）

func dbg(_ s: String) {
    guard ProcessInfo.processInfo.environment["CC_OVERLAY_DEBUG"] != nil else { return }
    let line = "\(s)\n"
    if let h = FileHandle(forWritingAtPath: "/tmp/cc-overlay.debug") {
        h.seekToEndOfFile(); h.write(Data(line.utf8)); h.closeFile()
    } else {
        try? line.write(toFile: "/tmp/cc-overlay.debug", atomically: false, encoding: .utf8)
    }
}

// Terminal.app 在中文系统下 owner 名是「终端」，英文系统是「Terminal」；iTerm 另算
let terminalNames: Set<String> = ["Terminal", "终端", "iTerm2", "iTerm"]

// 绑定的目标窗口 ID：首次显示时锁定「当时最前的 Terminal 窗口」，之后只跟随它
// 这样遮罩钉在触发的那个窗口上，不会因用户切到别的 Terminal 窗口而跟过去
var boundWindowID: CGWindowID? = nil

func terminalWindowFrame() -> NSRect? {
    guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] else {
        dbg("terminalWindowFrame: CGWindowList 返回 nil（可能无屏幕录制权限）")
        return nil
    }
    // 找最前的普通窗口（layer==0，z-order 第一个）；同时检查绑定窗口是否还活着
    var frontID: CGWindowID? = nil
    var frontOwner: String? = nil
    var frontDict: [String: Any]? = nil
    var boundAlive = false
    for w in list {
        guard let layer = w[kCGWindowLayer as String] as? Int, layer == 0 else { continue }
        guard let wid = w[kCGWindowNumber as String] as? CGWindowID else { continue }
        if frontID == nil {
            frontID = wid
            frontOwner = w[kCGWindowOwnerName as String] as? String
            frontDict = w
        }
        if let bound = boundWindowID, wid == bound { boundAlive = true }
    }
    dbg("terminalWindowFrame: 窗口总数=\(list.count) bound=\(boundWindowID.map { "\($0)" } ?? "nil") front=\(frontOwner ?? "无")")

    // 绑定窗口已关闭/最小化 → 解绑，允许重新绑定
    if boundWindowID != nil && !boundAlive {
        dbg("terminalWindowFrame: 绑定窗口已消失，解绑")
        boundWindowID = nil
    }

    // 未绑定 → 确定目标窗口：优先按 --bind-bounds 精确匹配「触发窗口」，匹配不到再回退到最前 Terminal 窗口
    if boundWindowID == nil {
        var targetID: CGWindowID? = nil
        if let bb = config.bindBounds {
            for w in list {
                guard let owner = w[kCGWindowOwnerName as String] as? String, terminalNames.contains(owner) else { continue }
                guard let layer = w[kCGWindowLayer as String] as? Int, layer == 0 else { continue }
                guard let b = w[kCGWindowBounds as String] as? [String: CGFloat],
                      let cgX = b["X"], let cgY = b["Y"], let cgW = b["Width"], let cgH = b["Height"] else { continue }
                if abs(cgX - bb.minX) < 5 && abs(cgY - bb.minY) < 5 &&
                   abs(cgW - bb.width) < 5 && abs(cgH - bb.height) < 5 {
                    targetID = w[kCGWindowNumber as String] as? CGWindowID
                    break
                }
            }
            dbg("terminalWindowFrame: 按 bounds 匹配 → \(targetID.map { "\($0)" } ?? "未匹配")")
        }
        if targetID == nil, let owner = frontOwner, terminalNames.contains(owner), let id = frontID {
            targetID = id
            dbg("terminalWindowFrame: 回退绑定最前 \(owner) 窗口 id=\(id)")
        }
        if let id = targetID {
            boundWindowID = id
        } else {
            return nil
        }
    }

    // 只有「绑定窗口恰好是最前窗口」时才显示：既钉住目标，又不穿透到别的窗口之上
    guard let bound = boundWindowID, let fid = frontID, bound == fid, let dict = frontDict else {
        dbg("terminalWindowFrame: 绑定窗口不在最前 → 隐藏（不跟别的窗口跑）")
        return nil
    }

    guard let b = dict[kCGWindowBounds as String] as? [String: CGFloat],
          let cgX = b["X"], let cgY = b["Y"], let cgW = b["Width"], let cgH = b["Height"] else { return nil }
    let mainH = NSScreen.screens.first?.frame.height ?? NSScreen.main?.frame.height ?? 0
    // CGWindowList：左上原点；NSWindow：左下原点 → nsY = mainH - cgY - cgH
    let rect = NSRect(x: cgX, y: mainH - cgY - cgH, width: cgW, height: cgH)
    if rect.width > 50 && rect.height > 50 {
        dbg("terminalWindowFrame: 显示在绑定窗口 \(bound) frame=\(rect) (mainH=\(mainH))")
        return rect
    }
    return nil
}

// MARK: - 遮罩视图（点击即退出）

class OverlayView: NSView {
    override var acceptsFirstResponder: Bool { false }
    override func mouseDown(with event: NSEvent) {
        NSApp.terminate(nil)
    }
    override func mouseDragged(with event: NSEvent) { /* 不响应拖拽 */ }
}

// MARK: - 窗口

class OverlayWindow: NSWindow {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    override var acceptsFirstResponder: Bool { false }
}

func makeOverlayWindow() -> OverlayWindow {
    let w = OverlayWindow(
        contentRect: NSRect(x: 0, y: 0, width: 400, height: 300),
        styleMask: .borderless,
        backing: .buffered,
        defer: false)
    w.isOpaque = false
    w.hasShadow = false
    w.backgroundColor = .clear
    w.level = .floating
    w.isMovable = false
    w.isMovableByWindowBackground = false
    w.ignoresMouseEvents = false
    w.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
    w.hidesOnDeactivate = false

    let view = OverlayView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
    view.wantsLayer = true
    let layer = CALayer()
    layer.backgroundColor = NSColor(srgbRed: CGFloat(config.r), green: CGFloat(config.g),
                                    blue: CGFloat(config.b), alpha: CGFloat(config.alpha)).cgColor
    view.layer = layer

    if !config.label.isEmpty {
        let label = NSTextField(labelWithString: config.label)
        label.isEditable = false
        label.isBordered = false
        label.drawsBackground = false
        label.alignment = .center
        label.textColor = NSColor(calibratedWhite: 0.06, alpha: 0.85)
        label.font = NSFont.systemFont(ofSize: 16, weight: .semibold)
        label.sizeToFit()
        let lw = label.fittingSize.width + 28
        let lh = label.fittingSize.height + 12
        label.frame = NSRect(x: (400 - lw) / 2, y: 300 - lh - 18, width: lw, height: lh)
        // 给文字加一个更深的绿色底色块，提升可读性
        let badge = NSView(frame: label.frame)
        badge.wantsLayer = true
        badge.layer?.backgroundColor = NSColor(srgbRed: CGFloat(config.r), green: CGFloat(config.g),
                                               blue: CGFloat(config.b), alpha: CGFloat(min(config.alpha + 0.25, 0.85))).cgColor
        badge.layer?.cornerRadius = 8
        view.addSubview(badge)
        view.addSubview(label)
    }

    w.contentView = view
    return w
}

// MARK: - main

killExisting()
writePid()

let app = NSApplication.shared
app.setActivationPolicy(.accessory)        // 不在 Dock 显示图标

let window = makeOverlayWindow()

var hasPlayedSound = false

func syncFrame() {
    if let f = terminalWindowFrame() {
        if window.isVisible == false {
            window.orderFrontRegardless()
            // 首次弹出时播放一声「叮」（系统音效，默认 Ping）
            if !hasPlayedSound && !config.sound.isEmpty {
                NSSound(named: NSSound.Name(config.sound))?.play()
                hasPlayedSound = true
            }
        }
        window.setFrame(f, display: true)
    } else {
        // 找不到 Terminal 窗口（被关闭/最小化）→ 暂时隐藏，等它回来
        if window.isVisible { window.orderOut(nil) }
    }
}

syncFrame()

// 跟随 Terminal 窗口移动 / 缩放
Timer.scheduledTimer(withTimeInterval: 0.3, repeats: true) { _ in syncFrame() }

NSApp.run()
