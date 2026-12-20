#!/bin/bash
export PATH=/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin

CALIB_PID="$HOME/.battery/calibrate.pid"

# Fixed by Muse (20 Dec 2026): verify a PID file still points at the expected process before trusting/killing it (guards against PID reuse).
pid_matches() {
    _pm_pid="$1"; _pm_pattern="$2"
    case "$_pm_pid" in ''|*[!0-9]*) return 1 ;; esac
    _pm_cmd=$(ps -p "$_pm_pid" -o command= 2>/dev/null) || return 1
    [ -n "$_pm_cmd" ] && echo "$_pm_cmd" | grep -Eq "$_pm_pattern"
}


if [ -f "$CALIB_PID" ]; then
    PID=$(cat "$CALIB_PID" 2>/dev/null | tr -d '[:space:]')
    # Fixed by Muse (20 Dec 2026): only signal the PID if it is still the calibration script; otherwise just drop the stale PID file.
    if pid_matches "$PID" 'do_calibration'; then
        kill -TERM "$PID" 2>/dev/null || true
        sleep 2
    else
        rm -f "$CALIB_PID"
    fi
fi

osascript -e 'display notification "Battery calibration stopped and maintain limit restored." with title "Not100 Calibration"' 2>/dev/null || true
exit 0
