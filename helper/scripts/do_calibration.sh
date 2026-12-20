#!/bin/bash
# do_calibration.sh — manual calibration, avoids battery CLI kill bug
# Uses launchctl bootout/bootstrap (macOS 10.11+) to truly stop the daemon
# BASHPID is refreshed every loop iteration so stale-pid detection always works
export PATH=/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin

LOG="$HOME/.battery/battery.log"
CALIB_PID_FILE="$HOME/.battery/calibrate.pid"
CALIB_DONE_FILE="$HOME/.battery/last_calibration.txt"
BATTERY_PLIST="$HOME/Library/LaunchAgents/battery.plist"
LOWSLEEP_PLIST="$HOME/Library/LaunchAgents/com.battery.lowsleep.plist"
USER_ID=$(id -u)

log() {
    local msg
    msg="$(date '+%m/%d/%y-%H:%M:%S') - [CALIB] $*"
    if [ -t 1 ]; then
        echo "$msg" | tee -a "$LOG"
    else
        echo "$msg" >> "$LOG"
    fi
}

refresh_ui() {
    open -g "swiftbar://refreshplugin?name=battery" 2>/dev/null || true
}

# Detect supported SMC keys across Apple Silicon macOS versions
[[ $(sudo -n /usr/local/bin/smc -k CHTE -r 2>/dev/null) =~ "no data" || -z $(sudo -n /usr/local/bin/smc -k CHTE -r 2>/dev/null) ]] && SMC_TAHOE=false || SMC_TAHOE=true
[[ $(sudo -n /usr/local/bin/smc -k CH0B -r 2>/dev/null) =~ "no data" || -z $(sudo -n /usr/local/bin/smc -k CH0B -r 2>/dev/null) ]] && SMC_LEGACY=false || SMC_LEGACY=true
[[ $(sudo -n /usr/local/bin/smc -k CHIE -r 2>/dev/null) =~ "no data" || -z $(sudo -n /usr/local/bin/smc -k CHIE -r 2>/dev/null) ]] && SMC_CHIE=false || SMC_CHIE=true
[[ $(sudo -n /usr/local/bin/smc -k CH0J -r 2>/dev/null) =~ "no data" || $(sudo -n /usr/local/bin/smc -k CH0J -r 2>/dev/null) =~ "Error" || -z $(sudo -n /usr/local/bin/smc -k CH0J -r 2>/dev/null) ]] && SMC_CH0J=false || SMC_CH0J=true

smc_enable_charging() {
    if [ "$SMC_TAHOE" = "true" ]; then
        sudo -n /usr/local/bin/smc -k CHTE -w 00000000 2>/dev/null || true
    elif [ "$SMC_LEGACY" = "true" ]; then
        sudo -n /usr/local/bin/smc -k CH0B -w 00 2>/dev/null || true
        sudo -n /usr/local/bin/smc -k CH0C -w 00 2>/dev/null || true
    fi
}

smc_enable_discharging() {
    if [ "$SMC_CHIE" = "true" ]; then
        sudo -n /usr/local/bin/smc -k CHIE -w 08 2>/dev/null || true
    elif [ "$SMC_CH0J" = "true" ]; then
        sudo -n /usr/local/bin/smc -k CH0J -w 01 2>/dev/null || true
    else
        sudo -n /usr/local/bin/smc -k CH0I -w 01 2>/dev/null || true
    fi
}

smc_disable_discharging() {
    if [ "$SMC_CHIE" = "true" ]; then
        sudo -n /usr/local/bin/smc -k CHIE -w 00 2>/dev/null || true
    elif [ "$SMC_CH0J" = "true" ]; then
        sudo -n /usr/local/bin/smc -k CH0J -w 00 2>/dev/null || true
    else
        sudo -n /usr/local/bin/smc -k CH0I -w 00 2>/dev/null || true
    fi
}

# Save current maintain setting so we can restore it after calibration
SAVED_MAINTAIN=$(cat "$HOME/.battery/maintain.percentage" 2>/dev/null | tr -d '[:space:]')
[ -z "$SAVED_MAINTAIN" ] && SAVED_MAINTAIN="55-60"
log "Saved current maintain setting: $SAVED_MAINTAIN"

# ─── CLEANUP TRAP ─────────────────────────────────────────────────────────────
cleanup() {
    log "! Calibration interrupted — restoring system"
    smc_disable_discharging
    smc_enable_charging
    # Remove PID BEFORE restoring maintain daemon so battery CLI doesn't report stale kill
    rm -f "$CALIB_PID_FILE"
    # Fixed by Muse (20 Dec 2026): only kill the recorded caffeinate PID if it is still caffeinate (PID-reuse guard).
    if [ -n "${CAFF_PID:-}" ] && ps -p "$CAFF_PID" -o command= 2>/dev/null | grep -q caffeinate; then
        kill "$CAFF_PID" 2>/dev/null
    fi
    # Restore daemon (try both bootstrap and load as fallback)
    launchctl bootstrap gui/$USER_ID "$BATTERY_PLIST" 2>/dev/null \
        || launchctl load "$BATTERY_PLIST" 2>/dev/null
    launchctl bootstrap gui/$USER_ID "$LOWSLEEP_PLIST" 2>/dev/null \
        || launchctl load "$LOWSLEEP_PLIST" 2>/dev/null
    battery maintain "$SAVED_MAINTAIN" 2>/dev/null
    log "System restored after interrupt — limit restored to $SAVED_MAINTAIN"
    refresh_ui
}
trap cleanup EXIT INT TERM

log "=== Calibration starting (pid=$$) ==="

# ─── Phase 0: Setup ───────────────────────────────────────────────────────────
# Write PID immediately — use $$ (subshell-stable in bash)
echo $$ > "$CALIB_PID_FILE"
log "PID written: $(cat $CALIB_PID_FILE)"

# caffeinate: independent process, no -w (survives nohup detach)
caffeinate -i -d -s -m &
CAFF_PID=$!
disown $CAFF_PID 2>/dev/null
log "Caffeinate started (pid=$CAFF_PID)"

# Suspend low-battery sleep via bootout (truly stops it)
launchctl bootout gui/$USER_ID "$LOWSLEEP_PLIST" 2>/dev/null
log "Low battery sleep suspended"

# Stop maintain daemon via bootout (not unload — unload doesn't work with bootstrap token)
log "Phase 1/5: Stopping maintain daemon (bootout)"
launchctl bootout gui/$USER_ID "$BATTERY_PLIST" 2>/dev/null
sleep 3

# Re-assert PID (in case bootout triggered something)
echo $$ > "$CALIB_PID_FILE"

# Make sure charging is ENABLED before we start and clear stale temp-guard pause
rm -f "$HOME/.battery/.temp_guard_paused"
smc_enable_charging
smc_disable_discharging
sleep 1

START_PCT=$(pmset -g batt 2>/dev/null | grep -oE '[0-9]+%' | head -1 | tr -d '%')
log "Battery at ${START_PCT}% — beginning discharge phase"

# ─── Phase 1: Discharge to 15% ────────────────────────────────────────────────
log "Phase 1/5: Discharging to 15% (from ${START_PCT}%)"
smc_enable_discharging
refresh_ui

while true; do
    echo $$ > "$CALIB_PID_FILE"
    PCT=$(pmset -g batt 2>/dev/null | grep -oE '[0-9]+%' | head -1 | tr -d '%')
    [ -z "$PCT" ] && PCT=50
    log "Phase 1/5: ${PCT}% → target 15%"
    refresh_ui
    [ "${PCT}" -le 15 ] && break
    sleep 120
done

# Stop discharge
smc_disable_discharging
log "Phase 1/5: ✅ Reached 15% — discharge stopped"
echo $$ > "$CALIB_PID_FILE"
sleep 2

# ─── Phase 2: Charge to 100% ──────────────────────────────────────────────────
log "Phase 2/5: Charging to 100%"
smc_enable_charging
refresh_ui
STALL_80_COUNT=0
STALL_80_NOTIFIED=0
AC_LOST_COUNT=0
AC_LOST_NOTIFIED=0

while true; do
    echo $$ > "$CALIB_PID_FILE"
    BATT_INFO=$(pmset -g batt 2>/dev/null)
    PCT=$(echo "$BATT_INFO" | grep -oE '[0-9]+%' | head -1 | tr -d '%')
    ON_AC=$(echo "$BATT_INFO" | grep -c "AC Power" || true)
    [ -z "$PCT" ] && PCT=0
    log "Phase 2/5: ${PCT}% → target 100%"
    refresh_ui
    [ "${PCT}" -ge 100 ] && break

    if [ "${ON_AC:-0}" -eq 0 ]; then
        AC_LOST_COUNT=$((AC_LOST_COUNT + 1))
        if [ "$AC_LOST_COUNT" -ge 2 ] && [ "$AC_LOST_NOTIFIED" -eq 0 ]; then
            log "Phase 2/5: ⚠️ AC disconnected at ${PCT}% — plug in charger to continue calibration"
            osascript -e 'display notification "Charger disconnected during calibration! Plug in AC power to continue." with title "⚠️ Battery Calibration" sound name "Basso"' 2>/dev/null
            AC_LOST_NOTIFIED=1
        fi
    else
        AC_LOST_COUNT=0
        AC_LOST_NOTIFIED=0
        IS_CHARGING=$(ioreg -n AppleSmartBattery -r 2>/dev/null | awk '/"IsCharging" =/{print $3; exit}')
        if [ "$PCT" -eq 80 ] && [ "$IS_CHARGING" != "Yes" ]; then
            STALL_80_COUNT=$((STALL_80_COUNT + 1))
            if [ "$STALL_80_COUNT" -ge 5 ]; then
                smc_enable_charging
                log "Phase 2/5: ⚠️ Charging stalled at 80% (macOS Optimized Battery Charging may be pausing it)"
                if [ "$STALL_80_NOTIFIED" -eq 0 ]; then
                    osascript -e 'display notification "Paused at 80% (macOS Optimized Battery Charging). Click Charge to Full Now in the battery menu or turn off Optimized Battery Charging." with title "⚠️ Battery Calibration" sound name "Basso"' 2>/dev/null
                    STALL_80_NOTIFIED=1
                fi
            fi
        else
            STALL_80_COUNT=0
            STALL_80_NOTIFIED=0
        fi
    fi

    sleep 180
done

log "Phase 2/5: ✅ Reached 100%"
echo $$ > "$CALIB_PID_FILE"

# ─── Phase 3: Hold at 100% for 1 hour ────────────────────────────────────────
log "Phase 3/5: Holding at 100% for 1 hour (12 × 5min)"
refresh_ui
for i in $(seq 1 12); do
    sleep 300
    echo $$ > "$CALIB_PID_FILE"
    log "Phase 3/5: Hold — ${i}/12 intervals done"
    refresh_ui
done

log "Phase 3/5: ✅ 1 hour hold complete"
echo $$ > "$CALIB_PID_FILE"

# ─── Phase 4: Discharge to 80% ───────────────────────────────────────────────
log "Phase 4/5: Discharging to 80%"
smc_enable_discharging
refresh_ui

while true; do
    echo $$ > "$CALIB_PID_FILE"
    PCT=$(pmset -g batt 2>/dev/null | grep -oE '[0-9]+%' | head -1 | tr -d '%')
    [ -z "$PCT" ] && PCT=100
    log "Phase 4/5: ${PCT}% → target 80%"
    refresh_ui
    [ "${PCT}" -le 80 ] && break
    sleep 60
done

smc_disable_discharging
log "Phase 4/5: ✅ Reached 80%"
echo $$ > "$CALIB_PID_FILE"

# ─── Phase 5: Restore everything ─────────────────────────────────────────────
log "Phase 5/5: Restoring maintain daemon"

# Remove trap and PID file BEFORE restoring maintain daemon
trap - EXIT INT TERM
rm -f "$CALIB_PID_FILE"

# Bootstrap (not load) to re-add to session
launchctl bootstrap gui/$USER_ID "$BATTERY_PLIST" 2>/dev/null \
    || launchctl load "$BATTERY_PLIST" 2>/dev/null
sleep 2
battery maintain "$SAVED_MAINTAIN" 2>/dev/null
log "Phase 5/5: ✅ Limit restored to $SAVED_MAINTAIN"

# Restore low battery sleep
launchctl bootstrap gui/$USER_ID "$LOWSLEEP_PLIST" 2>/dev/null \
    || launchctl load "$LOWSLEEP_PLIST" 2>/dev/null

# Record completion
DATE=$(date '+%Y-%m-%d')
NEXT=$(date -v+90d '+%Y-%m-%d' 2>/dev/null)
echo "$DATE"           > "$CALIB_DONE_FILE"
echo "Next due: $NEXT" >> "$CALIB_DONE_FILE"

# Stop caffeinate
# Fixed by Muse (20 Dec 2026): verify the PID is still caffeinate before killing it (PID-reuse guard).
if [ -n "${CAFF_PID:-}" ] && ps -p "$CAFF_PID" -o command= 2>/dev/null | grep -q caffeinate; then
    kill "$CAFF_PID" 2>/dev/null
fi

log "=== ✅ Calibration complete! Next due: $NEXT ==="

# Notify user
osascript -e "display notification \"Battery calibration complete! Next due: $NEXT\" with title \"🔋 Calibration Done\" sound name \"Glass\"" 2>/dev/null || true

exit 0
