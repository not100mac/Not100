#!/bin/bash
# battery_watchdog.sh
# Runs via LaunchAgent to keep battery maintenance healthy in both directions:
# restarts dead maintain daemons, enforces upper limit if charging stays on,
# and re-enables charging if stuck disabled below lower limit (unless temp-paused).

export PATH=/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin

PMSET=$(pmset -g batt 2>/dev/null)
PERCENT=$(echo "$PMSET" | grep -oE '[0-9]+%' | head -1 | tr -d '%')
ON_AC=$(echo "$PMSET" | grep -c "AC Power" || true)
MAINTAIN_FILE="$HOME/.battery/maintain.percentage"
PID_FILE="$HOME/.battery/battery.pid"
LOG="$HOME/.battery/battery_watchdog.log"

timestamp() { date '+%Y-%m-%d %H:%M:%S'; }

# Fixed by Muse (20 Dec 2026): verify a PID file still points at the expected process before trusting/killing it (guards against PID reuse).
pid_matches() {
    _pm_pid="$1"; _pm_pattern="$2"
    case "$_pm_pid" in ''|*[!0-9]*) return 1 ;; esac
    _pm_cmd=$(ps -p "$_pm_pid" -o command= 2>/dev/null) || return 1
    [ -n "$_pm_cmd" ] && echo "$_pm_cmd" | grep -Eq "$_pm_pattern"
}


# Cap log at 2 MB
if [ -f "$LOG" ] && [ "$(stat -f%z "$LOG" 2>/dev/null || echo 0)" -gt 2000000 ]; then
    tail -n 1000 "$LOG" > "${LOG}.tmp" && mv "${LOG}.tmp" "$LOG"
fi

# Recover interrupted auto-discharge even if Not100 crashed/force-quit or pmset reports Battery Power
AUTO_DISCH_FILE="$HOME/.battery/.auto_discharge_target"
if [ -f "$AUTO_DISCH_FILE" ]; then
    _AD_RAW=$(cat "$AUTO_DISCH_FILE" 2>/dev/null | tr -d '[:space:]')
    _AD_STOP=$(echo "$_AD_RAW" | cut -d'|' -f1)
    _AD_RESTORE=$(echo "$_AD_RAW" | cut -d'|' -f2)
    # Fixed by Muse (20 Dec 2026): a malformed auto-discharge marker still restores AC for safety, but no longer invents a 60% maintain target.
    case "$_AD_STOP" in ''|*[!0-9]*) _AD_STOP="" ;; esac
    case "$_AD_RESTORE" in ''|*[!0-9-]*) _AD_RESTORE="" ;; esac
    _APP_RUNNING=0
    pgrep -x Not100 >/dev/null 2>&1 && _APP_RUNNING=1
    if [ "$_APP_RUNNING" -eq 0 ] || [ -z "$_AD_STOP" ] || { [ -n "$PERCENT" ] && [ "$PERCENT" -le "$_AD_STOP" ]; } || { [ -n "$PERCENT" ] && [ "$PERCENT" -le 20 ]; }; then
        echo "$(timestamp) - ⚠️  Recovering auto-discharge (app=${_APP_RUNNING}, pct=${PERCENT}%, target=${_AD_STOP:-unknown}%) — restoring AC." >> "$LOG"
        /usr/local/bin/battery adapter off >> "$LOG" 2>&1 || true
        rm -f "$AUTO_DISCH_FILE"
        # Fixed by Muse (20 Dec 2026): only re-apply a maintain target that was actually recorded; never default to 60%.
        if [ -n "$_AD_RESTORE" ]; then
            /usr/local/bin/battery maintain "$_AD_RESTORE" >> "$LOG" 2>&1 || true
        fi
        exit 0
    fi
fi

# Only act when plugged in
if [ "${ON_AC:-0}" -eq 0 ]; then exit 0; fi

# Skip if calibration or one-time charge is actively running
for lockfile in "$HOME/.battery/calibrate.pid" "$HOME/.battery/charge.pid"; do
    if [ -f "$lockfile" ]; then
        _LOCK_PID=$(cat "$lockfile" 2>/dev/null | tr -d '[:space:]')
        # Fixed by Muse (20 Dec 2026): only treat the lock as live if the PID's command matches calibration/charge work.
        if pid_matches "$_LOCK_PID" 'do_calibration|battery (charge|discharge)'; then
            exit 0
        fi
    fi
done

# Skip if temp guard has intentionally paused charging
[ -f "$HOME/.battery/.temp_guard_paused" ] && exit 0

# Read the intended limit (skip if stopped)
MAINTAIN_RAW=$(cat "$MAINTAIN_FILE" 2>/dev/null | tr -d '[:space:]')
if [ "$MAINTAIN_RAW" = "stop" ]; then
    echo "$(timestamp) - ✅ Battery at ${PERCENT}% (maintain=stop). OK." >> "$LOG"
    exit 0
fi

if [ -n "$MAINTAIN_RAW" ]; then
    LOWER_LIMIT=$(echo "$MAINTAIN_RAW" | grep -oE '[0-9]+' | head -1)
    UPPER_LIMIT=$(echo "$MAINTAIN_RAW" | grep -oE '[0-9]+' | tail -1)
    TARGET="$MAINTAIN_RAW"
fi
# Fixed by Muse (20 Dec 2026): never invent a 60% limit the user did not choose: with no recorded target the watchdog is a no-op.
if [ -z "${UPPER_LIMIT:-}" ] || [ -z "${LOWER_LIMIT:-}" ]; then
    echo "$(timestamp) - ℹ️  No maintain target recorded — watchdog no-op (no default limit imposed)." >> "$LOG"
    exit 0
fi

# Check whether maintain daemon is alive
DAEMON_ALIVE=0
if [ -f "$PID_FILE" ]; then
    _BATT_PID=$(cat "$PID_FILE" 2>/dev/null | tr -d '[:space:]')
    # Fixed by Muse (20 Dec 2026): daemon counts as alive only if the PID's command is the battery maintain process.
    if pid_matches "$_BATT_PID" 'battery.*maintain'; then
        DAEMON_ALIVE=1
    fi
fi

# Check SMC charging state and temp guard pause
BATT_STATUS=$(/usr/local/bin/battery status 2>/dev/null | head -1)
echo "$BATT_STATUS" | grep -q "smc charging disabled" && CHARGING_DISABLED=1 || CHARGING_DISABLED=0
[ -f "$HOME/.battery/.temp_guard_paused" ] && TEMP_PAUSED=1 || TEMP_PAUSED=0

REASON=""
if [ "$DAEMON_ALIVE" -eq 0 ]; then
    REASON="maintain daemon is not running"
elif [ -n "$PERCENT" ] && [ "$PERCENT" -lt "$LOWER_LIMIT" ] && [ "$CHARGING_DISABLED" -eq 1 ] && [ "$TEMP_PAUSED" -eq 0 ]; then
    REASON="battery at ${PERCENT}% < ${LOWER_LIMIT}% with smc charging disabled"
elif [ -n "$PERCENT" ] && [ "$PERCENT" -gt "$UPPER_LIMIT" ] && [ "$CHARGING_DISABLED" -eq 0 ]; then
    REASON="battery at ${PERCENT}% > ${UPPER_LIMIT}% with smc charging enabled"
fi

if [ -n "$REASON" ]; then
    echo "$(timestamp) - ⚠️  ${REASON} — re-applying maintain ${TARGET}." >> "$LOG"
    /usr/local/bin/battery maintain "$TARGET" >> "$LOG" 2>&1
    echo "$(timestamp) - ✅ Re-applied maintain ${TARGET}." >> "$LOG"
else
    echo "$(timestamp) - ✅ Battery at ${PERCENT}% (target ${TARGET}%, daemon=${DAEMON_ALIVE}, chg_off=${CHARGING_DISABLED}). OK." >> "$LOG"
fi
