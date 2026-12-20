#!/bin/bash
# battery_temp_guard.sh — pauses charging if battery temp >= 35°C
# Resumes when temp drops back to <= 33°C (hysteresis to avoid flapping)
export PATH=/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin

PAUSE_FILE="$HOME/.battery/.temp_guard_paused"
SAVED_MAINTAIN_FILE="$HOME/.battery/.temp_guard_saved_maintain"
GUARD_ENABLED_FILE="$HOME/.battery/.temp_guard_enabled"
THRESHOLD_FILE="$HOME/.battery/.temp_guard_threshold"
LOG="$HOME/.battery/temp_guard.log"
PAUSE_THRESHOLD=35
if [ -f "$THRESHOLD_FILE" ]; then
    _T=$(cat "$THRESHOLD_FILE" 2>/dev/null | tr -d '[:space:]')
    if [[ "$_T" =~ ^[0-9]+$ ]] && [ "$_T" -ge 30 ] && [ "$_T" -le 45 ]; then
        PAUSE_THRESHOLD="$_T"
    fi
fi
RESUME_THRESHOLD=$(( PAUSE_THRESHOLD - 2 ))

timestamp() { date '+%Y-%m-%d %H:%M:%S'; }

# Fixed by Muse (20 Dec 2026): verify a PID file still points at the expected process before trusting/killing it (guards against PID reuse).
pid_matches() {
    _pm_pid="$1"; _pm_pattern="$2"
    case "$_pm_pid" in ''|*[!0-9]*) return 1 ;; esac
    _pm_cmd=$(ps -p "$_pm_pid" -o command= 2>/dev/null) || return 1
    [ -n "$_pm_cmd" ] && echo "$_pm_cmd" | grep -Eq "$_pm_pattern"
}


# ── Early exit if guard is disabled (before ANY expensive calls) ──────────────
[ ! -f "$GUARD_ENABLED_FILE" ] && exit 0

# ── Skip if calibration or one-time charge is actively running ────────────────
for lockfile in "$HOME/.battery/calibrate.pid" "$HOME/.battery/charge.pid"; do
    if [ -f "$lockfile" ]; then
        _LOCK_PID=$(cat "$lockfile" 2>/dev/null | tr -d '[:space:]')
        # Fixed by Muse (20 Dec 2026): only treat the lock as live if the PID's command matches calibration/charge work.
        if pid_matches "$_LOCK_PID" 'do_calibration|battery (charge|discharge)'; then
            exit 0
        fi
    fi
done

# Cap log at 2 MB
if [ -f "$LOG" ] && [ "$(stat -f%z "$LOG" 2>/dev/null || echo 0)" -gt 2000000 ]; then
    tail -n 1000 "$LOG" > "${LOG}.tmp" && mv "${LOG}.tmp" "$LOG"
fi

# ── Read battery temp (0.1°C precision from AppleSmartBattery, SMC integer fallback) ──
TEMP_RAW=$(ioreg -n AppleSmartBattery -r 2>/dev/null | awk '/"Temperature" =/{print $3; exit}')
if [ -n "$TEMP_RAW" ]; then
    TEMP=$(echo "$TEMP_RAW" | awk '{printf "%.1f", $1/100}')
else
    TEMP=$(/usr/local/bin/smc -k TB0T -r 2>/dev/null | awk '{for(i=1;i<=NF;i++) if($i ~ /^[0-9]+(\.[0-9]+)?$/){print $i; exit}}')
fi
[ -z "$TEMP" ] && exit 0

# ── Read AC and charge status ─────────────────────────────────────────────────
PMSET=$(pmset -g batt 2>/dev/null)
PERCENT=$(echo "$PMSET" | grep -oE '[0-9]+%' | head -1 | tr -d '%')
ON_AC=$(echo "$PMSET" | grep -c "AC Power" | tr -d "[:space:]" || echo 0)

# Use grep -q for battery status — avoids multiline grep -c bug on that command
BATT_STATUS=$(/usr/local/bin/battery status 2>/dev/null | head -1)
echo "$BATT_STATUS" | grep -q "smc charging disabled" && CHARGING_DISABLED=1 || CHARGING_DISABLED=0

# ── Threshold comparisons via awk ─────────────────────────────────────────────
TEMP_HIGH=$(echo "$TEMP $PAUSE_THRESHOLD"  | awk '{print ($1 >= $2) ? 1 : 0}')
TEMP_LOW=$(echo  "$TEMP $RESUME_THRESHOLD" | awk '{print ($1 <= $2) ? 1 : 0}')

if [ "$ON_AC" -gt 0 ] && [ "$CHARGING_DISABLED" -eq 0 ] && [ "$TEMP_HIGH" = "1" ]; then
    CUR_MAINTAIN=$(cat "$HOME/.battery/maintain.percentage" 2>/dev/null | tr -d '[:space:]')
    if [ -n "$CUR_MAINTAIN" ] && [ "$CUR_MAINTAIN" != "stop" ]; then
        echo "$CUR_MAINTAIN" > "$SAVED_MAINTAIN_FILE"
    else
        rm -f "$SAVED_MAINTAIN_FILE"
    fi
    /usr/local/bin/battery charging off >> "$LOG" 2>&1
    touch "$PAUSE_FILE"
    echo "$(timestamp) - ⚠️  Temp guard: ${TEMP}°C ≥ ${PAUSE_THRESHOLD}°C — paused charging at ${PERCENT}%" >> "$LOG"
    osascript -e "display notification \"Battery charging PAUSED — temp ${TEMP}°C ≥ ${PAUSE_THRESHOLD}°C\" with title \"🌡️ Battery Temp Guard\" sound name \"Basso\"" 2>/dev/null

elif [ -f "$PAUSE_FILE" ] && [ "$TEMP_LOW" = "1" ]; then
    MAINTAIN=$(cat "$SAVED_MAINTAIN_FILE" 2>/dev/null | tr -d '[:space:]')
    [ -z "$MAINTAIN" ] && MAINTAIN=$(cat "$HOME/.battery/maintain.percentage" 2>/dev/null | tr -d '[:space:]')
    if [ -n "$MAINTAIN" ] && [ "$MAINTAIN" != "stop" ]; then
        /usr/local/bin/battery maintain "$MAINTAIN" >> "$LOG" 2>&1
    else
        /usr/local/bin/battery charging on >> "$LOG" 2>&1
    fi
    rm -f "$PAUSE_FILE" "$SAVED_MAINTAIN_FILE"
    echo "$(timestamp) - ✅ Temp guard: ${TEMP}°C ≤ ${RESUME_THRESHOLD}°C — resumed charging at ${PERCENT}%" >> "$LOG"
    osascript -e "display notification \"Battery charging RESUMED — temp back to ${TEMP}°C\" with title \"🌡️ Battery Temp Guard\"" 2>/dev/null

else
    PAUSED_STR=$([ -f "$PAUSE_FILE" ] && echo "paused-by-guard" || echo "normal")
    echo "$(timestamp) - 🌡️  Temp: ${TEMP}°C | ${PERCENT}% | AC: ${ON_AC} | charging: ${PAUSED_STR}" >> "$LOG"
fi
