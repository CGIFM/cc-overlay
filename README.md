# cc-overlay — Claude Code 停下时终端变绿遮罩

> 配合 cc-focus hook：Claude Code 停下（回合结束 / 权限确认 / idle）时，在终端窗口上覆盖一层浅绿色半透明遮罩，**点击即恢复**。比单纯的窗口置顶 + 系统通知更醒目。

## 效果

- Claude 停下 → 终端窗口罩上浅绿色半透明遮罩 + 顶部文字提示「Claude Code 已停下 · 点击任意处恢复」
- 遮罩跟随终端窗口移动 / 缩放（0.3s 轮询）
- **点击遮罩任意位置 → 遮罩消失，恢复正常**（也可直接发下一条消息，UserPromptSubmit hook 兜底关闭）
- 遮罩只盖终端窗口，不影响屏幕其他区域

## 文件

| 文件 | 作用 |
|---|---|
| `cc-overlay.swift` | 遮罩程序源码（Swift / Cocoa） |
| `build/cc-overlay` | 编译产物，安装到 `~/.claude/hooks/cc-overlay` |
| `~/.claude/hooks/cc-focus.sh` | Stop/Notification hook：置顶终端 tab + 启动遮罩 |
| `~/.claude/hooks/cc-overlay-stop.sh` | UserPromptSubmit hook：关闭遮罩 |
| `~/.claude/settings.json` | hooks 配置（Stop / Notification / UserPromptSubmit） |

## 编译

```bash
swiftc -O cc-overlay.swift -o build/cc-overlay -framework Cocoa
cp build/cc-overlay ~/.claude/hooks/cc-overlay
```

## 可调参数

`cc-overlay` 支持命令行参数（在 `cc-focus.sh` 的 `nohup "$OVERLAY_BIN"` 行追加）：

- `--alpha 0.22` 透明度（0~1）
- `--rgb 0.30,0.95,0.40` 浅绿色 RGB
- `--label "自定义文字"` 顶部提示文字
- `--no-label` 不显示文字

## 原理

1. `terminalWindowFrame()` 用 `CGWindowListCopyWindowInfo` 找 owner 为「终端」/「Terminal」的最前普通窗口（**中文系统 owner 名是「终端」**，英文是 Terminal），坐标转换：CG 左上原点 → NS 左下原点
2. borderless 透明 NSWindow，level=.floating，背景浅绿色 CALayer
3. 0.3s 定时器轮询终端窗口 frame 跟随
4. `OverlayView.mouseDown` → `NSApp.terminate` 退出
5. PID 文件 `~/.claude/cc-overlay.pid` 去重 + 供外部 hook 关闭
6. SIGTERM/SIGHUP/SIGINT → `exit(0)` + `atexit` 清理 PID

## 临时禁用 / 调试

```bash
touch ~/.claude/cc-focus.disabled      # 禁用整套（置顶+遮罩）
rm ~/.claude/cc-focus.disabled         # 恢复
CC_OVERLAY_DEBUG=1 ~/.claude/hooks/cc-overlay   # 写 /tmp/cc-overlay.debug
```
