#!/usr/bin/env bash
# cc-focus.sh — Claude Code 停下时把所在 Terminal tab 自动弹到最前端
# 触发：Claude Code 的 Notification / Stop hook
# 逻辑：沿父进程链找到 claude 进程 → 取它的 tty → 选中对应 Terminal tab + 窗口置顶
# 总开关：touch ~/.claude/cc-focus.disabled  即可临时禁用
set +e

MODE="${1:-notification}"                       # notification = 权限/idle（更紧急），stop = 回合结束
DISABLE_FILE="$HOME/.claude/cc-focus.disabled"
LOG_FILE="$HOME/.claude/cc-focus.log"

# 禁用开关存在则直接退出
[ -f "$DISABLE_FILE" ] && exit 0

# 日志瘦身：超过 1000 行只保留末尾 200 行
if [ -f "$LOG_FILE" ] && [ "$(wc -l < "$LOG_FILE" 2>/dev/null)" -gt 1000 ]; then
    tail -200 "$LOG_FILE" > "$LOG_FILE.tmp" 2>/dev/null && mv "$LOG_FILE.tmp" "$LOG_FILE"
fi

# 1) 沿父进程链向上找 claude 进程，取它的 tty
pid=$$
TTY=""
for _ in 1 2 3 4 5 6 7 8; do
    comm=$(ps -o comm= -p "$pid" 2>/dev/null | tr -d ' ')
    base=$(basename "$comm" 2>/dev/null)
    case "$base" in
        *claude*)
            t=$(ps -o tty= -p "$pid" 2>/dev/null | tr -d ' ')
            if [ -n "$t" ] && [ "$t" != "??" ]; then TTY="$t"; fi
            ;;
    esac
    [ -n "$TTY" ] && break
    ppid=$(ps -o ppid= -p "$pid" 2>/dev/null | tr -d ' ')
    [ -z "$ppid" ] && break
    [ "$ppid" = "0" ] && break
    [ "$ppid" = "1" ] && break
    [ "$ppid" = "$pid" ] && break
    pid="$ppid"
done

# 2) 找不到 claude 的 tty → 回退：直接激活整个 Terminal
if [ -z "$TTY" ]; then
    osascript -e 'tell application "Terminal" to activate' 2>>"$LOG_FILE"
    echo "$(date '+%H:%M:%S') [$MODE] no-claude-tty → activate Terminal" >> "$LOG_FILE"
    exit 0
fi

# 3) 精准定位 tab 并置顶；若 Terminal 已前置且该 tab 已选中则不打扰
TARGET="/dev/$TTY"
RESULT=$(osascript - "$TARGET" <<'APPLESCRIPT' 2>/dev/null
on run argv
    set targetTty to item 1 of argv
    tell application "Terminal"
        repeat with w in windows
            try
                repeat with t in tabs of w
                    if (tty of t) is targetTty then
                        set doIt to true
                        try
                            if frontmost then
                                set fw to front window
                                if (index of w) is (index of fw) and (selected tab of fw) is t then
                                    set doIt to false
                                end if
                            end if
                        end try
                        if doIt then
                            set selected tab of w to t
                            set index of w to 1
                            activate
                        end if
                        return "focused"
                    end if
                end repeat
            end try
        end repeat
        activate
        return "fallback"
    end tell
end run
APPLESCRIPT
)

# 4) 仅 notification（权限/idle）模式发系统通知 + 提示音；stop 静默置顶
if [ "$MODE" = "notification" ]; then
    osascript -e 'display notification "需要确认或等待你下一条指令" with title "Claude Code 已停下"' 2>/dev/null
fi

echo "$(date '+%H:%M:%S') [$MODE] tty=$TARGET result=${RESULT:-ok}" >> "$LOG_FILE"

# 5) 启动浅绿色遮罩（若未在跑）。遮罩覆盖终端窗口，点击即关闭
OVERLAY_BIN="$HOME/.claude/hooks/cc-overlay"
OVERLAY_PID_FILE="$HOME/.claude/cc-overlay.pid"
if [ -x "$OVERLAY_BIN" ]; then
    OLD_OVERLAY=$(cat "$OVERLAY_PID_FILE" 2>/dev/null)
    if [ -z "$OLD_OVERLAY" ] || ! kill -0 "$OLD_OVERLAY" 2>/dev/null; then
        nohup "$OVERLAY_BIN" >>"$HOME/.claude/cc-overlay.run.log" 2>&1 &
        echo "$(date '+%H:%M:%S') [$MODE] overlay started pid=$!" >> "$LOG_FILE"
    fi
fi
exit 0
