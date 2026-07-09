// CCOverlayInstaller.swift — CC Overlay GUI 安装/卸载器
//
// 双击 .app → 弹窗 → 点「安装」自动部署 hook 脚本 + 幂等合并 settings.json
// 点「卸载」还原。安装包 Resources 内含 cc-overlay / cc-focus.sh / cc-overlay-stop.sh
//
// 编译：swiftc -O CCOverlayInstaller.swift -o CCOverlayInstaller -framework Cocoa

import Cocoa
import Foundation

// MARK: - 路径常量
let home = NSHomeDirectory()
let claudeDir = (home as NSString).appendingPathComponent(".claude")
let hooksDir = (claudeDir as NSString).appendingPathComponent("hooks")
let settingsPath = (claudeDir as NSString).appendingPathComponent("settings.json")
let pidFile = (claudeDir as NSString).appendingPathComponent("cc-overlay.pid")
let resourcesDir = (Bundle.main.bundlePath as NSString).appendingPathComponent("/Contents/Resources")

let installFiles = ["cc-overlay", "cc-focus.sh", "cc-overlay-stop.sh"]

// 我们的 hooks 配置（command 里 $HOME 由 Claude Code 的 shell 展开）
let ourHooks: [(event: String, command: String, marker: String)] = [
    ("Stop",            "$HOME/.claude/hooks/cc-focus.sh stop",          "cc-focus.sh"),
    ("Notification",    "$HOME/.claude/hooks/cc-focus.sh notification",   "cc-focus.sh"),
    ("UserPromptSubmit","$HOME/.claude/hooks/cc-overlay-stop.sh",         "cc-overlay-stop.sh"),
]

let repoURL = "https://github.com/CGIFM/cc-overlay"

// MARK: - 工具
func timestamp() -> String {
    let f = DateFormatter(); f.dateFormat = "yyyyMMdd-HHmmss"; return f.string(from: Date())
}

func isInstalled() -> Bool {
    FileManager.default.fileExists(atPath: hooksDir + "/cc-overlay")
}

func killRunningOverlay() {
    if let s = try? String(contentsOfFile: pidFile, encoding: .utf8),
       let p = Int32(s.trimmingCharacters(in: .whitespacesAndNewlines)),
       kill(p, 0) == 0 {
        kill(p, SIGTERM)
    }
}

// MARK: - settings.json 合并 / 移除（幂等）
func readSettings() -> [String: Any] {
    guard let data = FileManager.default.contents(atPath: settingsPath),
          let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [:] }
    return obj
}

func backupSettings(_ settings: [String: Any]) {
    guard let data = try? JSONSerialization.data(withJSONObject: settings, options: [.prettyPrinted]) else { return }
    try? data.write(to: URL(fileURLWithPath: settingsPath + ".bak." + timestamp()))
}

func writeSettings(_ settings: [String: Any]) {
    guard let data = try? JSONSerialization.data(withJSONObject: settings, options: [.prettyPrinted, .sortedKeys]) else { return }
    try? data.write(to: URL(fileURLWithPath: settingsPath))
}

/// 移除数组里 command 含 marker 的 entry
func filteredHooks(_ arr: [[String: Any]], withoutMarker marker: String) -> [[String: Any]] {
    return arr.filter { entry in
        let cmds = (entry["hooks"] as? [[String: Any]]) ?? []
        return !cmds.contains { ($0["command"] as? String)?.contains(marker) ?? false }
    }
}

func mergeSettings() {
    var settings = readSettings()
    backupSettings(settings)
    var hooks = (settings["hooks"] as? [String: Any]) ?? [:]
    for h in ourHooks {
        var arr = (hooks[h.event] as? [[String: Any]]) ?? []
        arr = filteredHooks(arr, withoutMarker: h.marker)   // 去重
        let entry: [String: Any] = ["matcher": "", "hooks": [["type": "command", "command": h.command] as [String: Any]] as [[String: Any]]]
        arr.append(entry)
        hooks[h.event] = arr
    }
    settings["hooks"] = hooks
    writeSettings(settings)
}

func removeSettings() {
    var settings = readSettings()
    backupSettings(settings)
    var hooks = (settings["hooks"] as? [String: Any]) ?? [:]
    for h in ourHooks {
        if var arr = hooks[h.event] as? [[String: Any]] {
            arr = filteredHooks(arr, withoutMarker: h.marker)
            if arr.isEmpty { hooks.removeValue(forKey: h.event) } else { hooks[h.event] = arr }
        }
    }
    if hooks.isEmpty { settings.removeValue(forKey: "hooks") } else { settings["hooks"] = hooks }
    writeSettings(settings)
}

// MARK: - 安装 / 卸载
func doInstall() -> String {
    killRunningOverlay()
    do {
        try FileManager.default.createDirectory(atPath: hooksDir, withIntermediateDirectories: true)
    } catch {
        return "❌ 创建目录失败：\(error.localizedDescription)"
    }
    for f in installFiles {
        let src = resourcesDir + "/" + f
        let dst = hooksDir + "/" + f
        guard FileManager.default.fileExists(atPath: src) else { return "❌ 安装包缺失文件：\(f)" }
        if FileManager.default.fileExists(atPath: dst) { try? FileManager.default.removeItem(atPath: dst) }
        do {
            try FileManager.default.copyItem(atPath: src, toPath: dst)
            chmod(dst, 0o755)
        } catch {
            return "❌ 复制 \(f) 失败：\(error.localizedDescription)"
        }
    }
    mergeSettings()
    return "✅ 安装成功！\n\n已部署 hook 脚本到 ~/.claude/hooks/ 并配置 settings.json（已自动备份）。\n\nClaude Code 停下时终端会变绿，点击恢复。"
}

func doUninstall() -> String {
    killRunningOverlay()
    for f in installFiles {
        let dst = hooksDir + "/" + f
        try? FileManager.default.removeItem(atPath: dst)
    }
    removeSettings()
    return "✅ 卸载成功！\n\n已删除 hook 脚本并清理 settings.json 中的 hooks（已自动备份）。"
}

// MARK: - GUI
class AppDelegate: NSObject, NSApplicationDelegate {
    var window: NSWindow!
    var statusLabel: NSTextField!

    func applicationDidFinishLaunching(_ notification: Notification) {
        let contentRect = NSRect(x: 0, y: 0, width: 460, height: 280)
        window = NSWindow(contentRect: contentRect,
                          styleMask: [.titled, .closable, .miniaturizable],
                          backing: .buffered, defer: false)
        window.center()
        window.title = "CC Overlay 安装器"
        window.isMovableByWindowBackground = true
        let content = window.contentView!

        let title = NSTextField(labelWithString: "🟢 CC Overlay")
        title.font = NSFont.systemFont(ofSize: 24, weight: .bold)
        title.sizeToFit()
        title.frame.origin = NSPoint(x: 24, y: 226)
        content.addSubview(title)

        let desc = NSTextField(labelWithString: "Claude Code 停下时终端变浅绿色，点击恢复")
        desc.font = NSFont.systemFont(ofSize: 12)
        desc.textColor = .secondaryLabelColor
        desc.sizeToFit()
        desc.frame.origin = NSPoint(x: 24, y: 204)
        content.addSubview(desc)

        statusLabel = NSTextField(wrappingLabelWithString: "")
        statusLabel.font = NSFont.systemFont(ofSize: 13)
        statusLabel.isEditable = false
        statusLabel.isBordered = false
        statusLabel.drawsBackground = false
        statusLabel.frame = NSRect(x: 24, y: 96, width: 412, height: 96)
        content.addSubview(statusLabel)

        let installBtn = NSButton(title: "安装", target: self, action: #selector(installClicked))
        installBtn.bezelStyle = .rounded
        installBtn.keyEquivalent = "\r"
        installBtn.frame = NSRect(x: 24, y: 24, width: 110, height: 36)
        content.addSubview(installBtn)

        let uninstallBtn = NSButton(title: "卸载", target: self, action: #selector(uninstallClicked))
        uninstallBtn.bezelStyle = .rounded
        uninstallBtn.frame = NSRect(x: 142, y: 24, width: 110, height: 36)
        content.addSubview(uninstallBtn)

        let repoBtn = NSButton(title: "GitHub", target: self, action: #selector(openRepo))
        repoBtn.bezelStyle = .rounded
        repoBtn.frame = NSRect(x: 346, y: 24, width: 90, height: 36)
        content.addSubview(repoBtn)

        updateStatus()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func updateStatus() {
        if isInstalled() {
            statusLabel.stringValue = "✅ 已安装\n\nClaude Code 停下（回合结束 / 权限确认 / idle）时终端自动变绿，点击遮罩任意位置即恢复。"
        } else {
            statusLabel.stringValue = "⚠️ 未安装\n\n点「安装」启用。会部署脚本到 ~/.claude/hooks/ 并合并 settings.json（自动备份），幂等可重复安装。"
        }
    }

    @objc func installClicked() { let r = doInstall(); updateStatus(); showAlert(r) }
    @objc func uninstallClicked() { let r = doUninstall(); updateStatus(); showAlert(r) }
    @objc func openRepo() { if let u = URL(string: repoURL) { NSWorkspace.shared.open(u) } }

    func showAlert(_ msg: String) {
        let a = NSAlert()
        a.messageText = "CC Overlay"
        a.informativeText = msg
        a.alertStyle = .informational
        a.addButton(withTitle: "好")
        a.runModal()
    }
}

// 命令行模式（方便测试/自动化）：--install / --uninstall / --status
let cliArgs = CommandLine.arguments
if cliArgs.contains("--install")   { print(doInstall());   exit(0) }
if cliArgs.contains("--uninstall") { print(doUninstall()); exit(0) }
if cliArgs.contains("--status")    { print(isInstalled() ? "installed" : "not installed"); exit(0) }

// GUI 模式（双击 .app）
let app = NSApplication.shared
let appDelegate = AppDelegate()   // 强引用，避免 weak delegate 被释放
app.delegate = appDelegate
app.setActivationPolicy(.regular)
app.run()
