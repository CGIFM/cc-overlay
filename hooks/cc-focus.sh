#!/usr/bin/env bash
# cc-focus.sh — Claude Code 停下时启动浅绿色遮罩（不抢焦点 · 绑定触发的窗口版）
# 触发：Claude Code 的 Notification / Stop hook
# 设计：只弹遮罩 + 叮声，绝不置顶 / 激活 / 切 tab / 弹通知，不打断用户当前操作
# 关键：沿父进程链找到 claude 的 tty → 定位触发的 Terminal 窗口 → 把它的 bounds 传给遮罩，
#       遮罩据此绑定正确的 windowID（而非随便盖在当前焦点窗口上）
# 总开关：touch ~/.claude/cc-focus.disabled  即可临时禁用
set +e

MODE="${1:-notification}"
DISABLE_FILE="$HOME/.claude/cc-focus.disabled"
LOG_FILE="$HOME/.claude/cc-focus.log"

# 禁用开关存在则直接退出
[ -f "$DISABLE_FILE" ] && exit 0

# 日志瘦身：超过 1000 行只保留末尾 200 行
if [ -f "$LOG_FILE" ] && [ "$(wc -l < "$LOG_FILE" 2>/dev/null)" -gt 1000 ]; then
    tail -200 "$LOG_FILE" > "$LOG_FILE.tmp" 2>/dev/null && mv "$LOG_FILE.tmp" "$LOG_FILE"
fi

# 1) 沿父进程链向上找 claude 进程，取它的 tty（只读 ps，不抢焦点）
pid=$$
TTY=""
for _ in 1 2 3 4 5 6 7 8; do
    comm=$(ps -o comm= -p "$pid" 2>/dev/null | tr -d ' ')
    case "$(basename "$comm" 2>/dev/null)" in
        *claude*)
            t=$(ps -o tty= -p "$pid" 2>/dev/null | tr -d ' ')
            [ -n "$t" ] && [ "$t" != "??" ] && TTY="$t"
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

# 2) 用 AppleScript 查这个 tty 所在 Terminal 窗口的 bounds（只读，不 activate / 不置顶 / 不切 tab）
BOUNDS=""
if [ -n "$TTY" ]; then
    BOUNDS=$(osascript - "/dev/$TTY" <<'APPLESCRIPT' 2>/dev/null
on run argv
    set targetTty to item 1 of argv
    tell application "Terminal"
        repeat with w in windows
            try
                repeat with t in tabs of w
                    if (tty of t) is targetTty then
                        set {l, tp, r, b} to bounds of w
                        return "" & l & "," & tp & "," & r & "," & b
                    end if
                end repeat
            end try
        end repeat
    end tell
    return ""
end run
APPLESCRIPT
)
fi

# 3) 启动遮罩（若未在跑）。拿到 bounds 就传给遮罩用于绑定正确窗口
OVERLAY_BIN="$HOME/.claude/hooks/cc-overlay"
OVERLAY_PID_FILE="$HOME/.claude/cc-overlay.pid"
if [ -x "$OVERLAY_BIN" ]; then
    OLD_OVERLAY=$(cat "$OVERLAY_PID_FILE" 2>/dev/null)
    if [ -z "$OLD_OVERLAY" ] || ! kill -0 "$OLD_OVERLAY" 2>/dev/null; then
        if [ -n "$BOUNDS" ]; then
            nohup "$OVERLAY_BIN" --bind-bounds "$BOUNDS" >>"$HOME/.claude/cc-overlay.run.log" 2>&1 &
            echo "$(date '+%H:%M:%S') [$MODE] overlay started pid=$! tty=/dev/$TTY bounds=$BOUNDS" >> "$LOG_FILE"
        else
            nohup "$OVERLAY_BIN" >>"$HOME/.claude/cc-overlay.run.log" 2>&1 &
            echo "$(date '+%H:%M:%S') [$MODE] overlay started pid=$! (no-bounds)" >> "$LOG_FILE"
        fi
    fi
fi
exit 0
