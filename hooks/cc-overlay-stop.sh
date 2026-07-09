#!/usr/bin/env bash
# cc-overlay-stop.sh — 用户提交新 prompt 时关闭 cc-overlay 遮罩（恢复正常）
# 触发：Claude Code 的 UserPromptSubmit hook
# 作用：用户开始输入下一条指令 → 遮罩消失（点击遮罩也能关，这是兜底）
set +e
PID_FILE="$HOME/.claude/cc-overlay.pid"
[ -f "$PID_FILE" ] || exit 0
OLD=$(cat "$PID_FILE" 2>/dev/null)
[ -z "$OLD" ] && exit 0
if kill -0 "$OLD" 2>/dev/null; then
    kill "$OLD" 2>/dev/null
    echo "$(date '+%H:%M:%S') [prompt-submit] overlay killed pid=$OLD" >> "$HOME/.claude/cc-focus.log"
fi
exit 0
