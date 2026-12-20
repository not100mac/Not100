#!/bin/bash
export PATH=/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin

ACTION="${1:-}"
TARGET="${2:-}"
LOG="$HOME/.battery/battery.log"
CHARGE_PID_FILE="$HOME/.battery/charge.pid"

# Fixed by Muse (20 Dec 2026): verify a PID file still points at the expected process before trusting/killing it (guards against PID reuse).
pid_matches() {
    _pm_pid="$1"; _pm_pattern="$2"
    case "$_pm_pid" in ''|*[!0-9]*) return 1 ;; esac
    _pm_cmd=$(ps -p "$_pm_pid" -o command= 2>/dev/null) || return 1
    [ -n "$_pm_cmd" ] && echo "$_pm_cmd" | grep -Eq "$_pm_pattern"
}
# Fixed by Muse (20 Dec 2026): kill a recorded PID only after verifying it is still the charge/discharge process.
kill_verified_charge_pid() {
    _kvp_pid="$1"
    if pid_matches "$_kvp_pid" 'battery (charge|discharge)'; then
        kill "$_kvp_pid" >/dev/null 2>&1 || true
    fi
}

if [ "$ACTION" = "stop" ]; then
    if [ -f "$CHARGE_PID_FILE" ]; then
        OLD_PID=$(cat "$CHARGE_PID_FILE" 2>/dev/null | tr -d '[:space:]')
        kill_verified_charge_pid "$OLD_PID"
    fi
    pkill -f "/usr/local/bin/battery (charge|discharge)" >/dev/null 2>&1 || true
    /usr/local/bin/battery adapter off >/dev/null 2>&1 || true
    rm -f "$CHARGE_PID_FILE"
    osascript -e 'display notification "One-time charge/discharge stopped." with title "Not100"' 2>/dev/null || true
    exit 0
fi

if [ "$ACTION" != "charge" ] && [ "$ACTION" != "discharge" ]; then
    exit 1
fi
if ! [[ "$TARGET" =~ ^[0-9]+$ ]] || [ "$TARGET" -lt 1 ] || [ "$TARGET" -gt 100 ]; then
    exit 1
fi

# Stop any prior one-time charge/discharge
if [ -f "$CHARGE_PID_FILE" ]; then
    OLD_PID=$(cat "$CHARGE_PID_FILE" 2>/dev/null | tr -d '[:space:]')
    kill_verified_charge_pid "$OLD_PID"
    rm -f "$CHARGE_PID_FILE"
fi

if [ "$ACTION" = "charge" ]; then
    osascript -e "display notification \"Charging to ${TARGET}% started (maintain paused).\" with title \"Not100\"" 2>/dev/null || true
    # Fixed by Muse (20 Dec 2026): charge branch now records its PID and cleans it up like the discharge branch, so stop/identity checks work.
    nohup bash -c "
        echo \$\$ > \"$CHARGE_PID_FILE\"
        trap 'rm -f \"$CHARGE_PID_FILE\"' EXIT INT TERM
        /usr/local/bin/battery charge \"$TARGET\" >> \"$LOG\" 2>&1
        osascript -e 'display notification \"Reached ${TARGET}% (maintain is paused — re-select target when ready).\" with title \"Not100 Charge Complete\"' 2>/dev/null || true
    " >/dev/null 2>&1 &
else
    osascript -e "display notification \"Discharging to ${TARGET}% started (maintain paused).\" with title \"Not100\"" 2>/dev/null || true
    nohup bash -c "
        echo \$\$ > \"$CHARGE_PID_FILE\"
        trap 'rm -f \"$CHARGE_PID_FILE\"' EXIT INT TERM
        /usr/local/bin/battery maintain stop >> \"$LOG\" 2>&1
        /usr/local/bin/battery discharge \"$TARGET\" >> \"$LOG\" 2>&1
        osascript -e 'display notification \"Discharged to ${TARGET}% (maintain is paused — re-select target when ready).\" with title \"Not100 Discharge Complete\"' 2>/dev/null || true
    " >/dev/null 2>&1 &
fi
exit 0
