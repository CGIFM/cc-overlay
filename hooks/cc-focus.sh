#!/usr/bin/env bash
# cc-focus.sh — Claude Code 停下时启动浅绿色遮罩（不抢焦点版）
# 触发：Claude Code 的 Notification / Stop hook
# 设计：只弹遮罩 + 叮声，绝不置顶 / 激活 / 切 tab / 弹通知，不打断用户当前操作
# 遮罩程序自己用 CGWindowList 定位 Terminal 窗口，无需 Terminal 在最前面
# 总开关：touch ~/.claude/cc-focus.disabled  即可临时禁用
set +e

MODE="${1:-notification}"                       # 保留参数向后兼容；现不再区分行为
DISABLE_FILE="$HOME/.claude/cc-focus.disabled"
LOG_FILE="$HOME/.claude/cc-focus.log"

# 禁用开关存在则直接退出
[ -f "$DISABLE_FILE" ] && exit 0

# 日志瘦身：超过 1000 行只保留末尾 200 行
if [ -f "$LOG_FILE" ] && [ "$(wc -l < "$LOG_FILE" 2>/dev/null)" -gt 1000 ]; then
    tail -200 "$LOG_FILE" > "$LOG_FILE.tmp" 2>/dev/null && mv "$LOG_FILE.tmp" "$LOG_FILE"
fi

# 启动浅绿色遮罩（若未在跑）。遮罩自己定位 Terminal 窗口，点击即关闭，叮声由遮罩程序播放
OVERLAY_BIN="$HOME/.claude/hooks/cc-overlay"
OVERLAY_PID_FILE="$HOME/.claude/cc-overlay.pid"
if [ -x "$OVERLAY_BIN" ]; then
    OLD_OVERLAY=$(cat "$OVERLAY_PID_FILE" 2>/dev/null)
    if [ -z "$OLD_OVERLAY" ] || ! kill -0 "$OLD_OVERLAY" 2>/dev/null; then
        nohup "$OVERLAY_BIN" >>"$HOME/.claude/cc-overlay.run.log" 2>&1 &
        echo "$(date '+%H:%M:%S') [$MODE] overlay started pid=$! (no-focus)" >> "$LOG_FILE"
    fi
fi
exit 0
