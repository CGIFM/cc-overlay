# PROJECT_UPDATES — cc-overlay

## 2026-07-09
- 创建项目，实现 Claude Code 停下时终端浅绿色透明遮罩（用户反馈原 cc-focus 仅置顶+通知不够醒目）
- `cc-overlay.swift`：Swift/Cocoa borderless 透明窗口，覆盖终端窗口，点击关闭，0.3s 跟随移动
- **关键修复**：中文系统下 Terminal.app 窗口 owner 名是「终端」而非 "Terminal"，原匹配失败导致遮罩 fallback 全屏；改为匹配 `["Terminal","终端","iTerm2","iTerm"]`
- 改造 `~/.claude/hooks/cc-focus.sh`：Stop/Notification 时额外启动遮罩（带去重，已在跑则不重启）
- 新增 `~/.claude/hooks/cc-overlay-stop.sh`：UserPromptSubmit 时关闭遮罩（兜底，主路径是点击关闭）
- `~/.claude/settings.json` 配置 Stop / Notification / UserPromptSubmit hooks——原 hooks 配置已丢失（日志停在昨天），一并恢复
- 验证：遮罩精确盖终端窗口（860×499 非全屏）、点击关闭、SIGTERM 优雅退出 + PID 自动清理、遮罩进程不叠加
