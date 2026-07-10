# PROJECT_UPDATES — cc-overlay

## 2026-07-09 初版
- 创建项目，实现 Claude Code 停下时终端浅绿色透明遮罩（用户反馈原 cc-focus 仅置顶+通知不够醒目）
- `cc-overlay.swift`：Swift/Cocoa borderless 透明窗口，覆盖终端窗口，点击关闭，0.3s 跟随移动
- 关键修复：中文系统下 Terminal.app 窗口 owner 名是「终端」而非 "Terminal"，原匹配失败导致遮罩 fallback 全屏；改为匹配 `["Terminal","终端","iTerm2","iTerm"]`
- 改造 `cc-focus.sh`：Stop/Notification 时额外启动遮罩（带去重）
- 新增 `cc-overlay-stop.sh`：UserPromptSubmit 时关闭遮罩（兜底）
- 加「叮」提示音（NSSound Ping，遮罩首次弹出时播放，`--sound` 可配置）

## 2026-07-09 产品化（dmg 一键安装 + 开源）
- 重组项目结构：`src/`（遮罩源码）、`installer/`（GUI 安装器）、`hooks/`（hook 脚本）、`build.sh`
- `CCOverlayInstaller.swift`：GUI 安装/卸载器，自动部署 hook 脚本 + 幂等合并 `settings.json`（备份+去重），���持 `--install`/`--uninstall`/`--status` 命令行模式
- `build.sh`：编译 cc-overlay + installer，组装 `.app`（Info.plist + Resources），`hdiutil` 打 dmg
- 测试通过：卸载 / 安装 / 幂等 / hook 触发 / GUI 窗口弹出
- 开源到 GitHub（CGIFM/cc-overlay），Release 挂 dmg

## 2026-07-10 改为「不抢焦点」
- 用户反馈：原实现 cc 停下时会把 Terminal tab 置顶 + activate + 弹系统通知，正打字时打断思路
- 重写 `cc-focus.sh`（101 → 31 行）：删除置顶/切tab/activate/系统通知/沿父进程链找 tty 等所有抢焦点逻辑，只保留「启动遮罩 + 叮声 + 总开关 + 日志」
- 技术依据：`cc-overlay.swift` 的 `terminalWindowFrame()` 用 CGWindowList 遍历屏幕窗口找 Terminal，本身不依赖 Terminal 在最前面，故删除置顶不影响遮罩定位
- notification 与 stop 模式行为统一为「只弹遮罩+叮声」
- 部署：旧版备份为 `~/.claude/hooks/cc-focus.sh.bak.<ts>`，新版已同步

## 2026-07-10 修复遮罩穿透到遮挡窗口之上
- 问题：遮罩为 .floating 层级，Terminal 被别的窗口挡住时，绿遮罩会穿透到上层冒出绿色，打扰正在用其他窗口的用户
- 改 `cc-overlay.swift` 的 `terminalWindowFrame()`：窗口列表按 z-order 从前到后，只看第一个普通窗口（layer==0）—— 是 Terminal 才返回 frame，否则返回 nil → syncFrame 自动隐藏遮罩
- 效果：Terminal 不在最前 → 遮罩隐藏（用户在别的窗口打字完全无感）；切回 Terminal → 0.3s 内重新变绿
- 重新编译并部署 cc-overlay 二进制（旧版备份 `hooks/cc-overlay.bak.<ts>`）

## 2026-07-10 遮罩绑定触发的窗口，不再跟别的 Terminal 窗口跑
- 问题：开多个 Terminal 窗口时，遮罩总跟随「当前最前的 Terminal 窗口」，用户一切换它就跟过去，没钉在触发的那个窗口上
- 改 `cc-overlay.swift`：新增全局 `boundWindowID`，首次显示时锁定当时最前的 Terminal 窗口的 windowID；之后只有该 windowID 恰好是最前窗口时才显示 → 钉住目标 + 不穿透 + 不跟跑
- 绑定窗口被关闭/最小化则解绑，允许重新绑定下一个最前 Terminal 窗口
- 重新编译部署（旧版备份 `hooks/cc-overlay.bak.<ts>`）

## 2026-07-10 遮罩绑定触发的窗口（tty→bounds→windowID），不再盖错窗口
- 问题：上一版遮罩启动时绑定「当前最前的 Terminal 窗口」，cc 在后台停下时会错绑到焦点窗口，而非真正停下的窗口
- `cc-focus.sh` 恢复沿父进程链找 claude 的 tty（只读 ps，不抢焦点），用 AppleScript 查该 tty 所在 Terminal 窗口的 bounds，通过 `--bind-bounds` 传给遮罩
- `cc-overlay.swift` 加 `--bind-bounds` 参数：启动时按传入 bounds 精确匹配（5px 容差）出目标窗口 windowID 并绑定；匹配不到回退最前 Terminal
- 修 Swift 编译错：NSRect `.x/.y` 在新版 Swift 改名为 `.minX/.minY`
- 效果：遮罩准确盖在跑 cc 停下的那个窗口上，不再随便盖焦点窗口
