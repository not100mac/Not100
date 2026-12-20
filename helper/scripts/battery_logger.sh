#!/bin/bash
# battery_logger.sh — runs every 5 min via LaunchAgent
# Logs: %, AC state, status, voltage (from ioreg), temp, DailyMinSoc, DailyMaxSoc, events

LOG_FILE="$HOME/.battery/battery_usage.csv"
PREV_AC_FILE="$HOME/.battery/.prev_ac_state"
PREV_TS_FILE="$HOME/.battery/.prev_log_ts"

# ── Parse pmset ───────────────────────────────────────────────────────────────
PMSET=$(pmset -g batt 2>/dev/null)
PERCENTAGE=$(echo "$PMSET" | grep -oE '[0-9]+%' | head -1 | tr -d '%')
STATUS=$(echo "$PMSET" | grep -oE 'not charging|discharging|finishing charge|charged|charging' | head -1)
AC_CONNECTED=$(echo "$PMSET" | grep -c "AC Power" || true)

# ── ioreg single call — parse everything with awk ────────────────────────────
IOREG=$(ioreg -n AppleSmartBattery -r 2>/dev/null)

# Voltage mV → V, Temp raw → °C — all in one awk pass over IOREG string
read VOLTAGE_V TEMP_C <<< $(echo "$IOREG" | awk '
    /"Voltage" =/ && !volt_done  { v=$3; volt_done=1 }
    /"Temperature" =/ && !temp_done { t=$3; temp_done=1 }
    END {
        printf "%.3f %.1f", (v>0 ? v/1000 : 0), t/100
    }
')
[ "$VOLTAGE_V" = "0.000" ] && VOLTAGE_V=""

# DailyMinSoc / DailyMaxSoc — inside nested BatteryData string
DAILY_MIN=$(echo "$IOREG" | grep -o '"DailyMinSoc"=[0-9]*' | grep -o '[0-9]*$')
DAILY_MAX=$(echo "$IOREG" | grep -o '"DailyMaxSoc"=[0-9]*' | grep -o '[0-9]*$')

# ── Timestamp ─────────────────────────────────────────────────────────────────
TIMESTAMP=$(date '+%Y-%m-%d %H:%M:%S')
TIMESTAMP_EPOCH=$(date '+%s')

# ── Event detection ───────────────────────────────────────────────────────────
EVENT=""

# Power cut / restore
if [ -f "$PREV_AC_FILE" ]; then
    PREV_AC=$(cat "$PREV_AC_FILE")
    if [ "$PREV_AC" = "1" ] && [ "$AC_CONNECTED" = "0" ]; then
        EVENT="POWER_CUT"
    elif [ "$PREV_AC" = "0" ] && [ "$AC_CONNECTED" = "1" ]; then
        EVENT="POWER_RESTORED"
    fi
fi
echo "$AC_CONNECTED" > "$PREV_AC_FILE"

# Sleep/Wake gap detection — gap > 10 min since last log
if [ -f "$PREV_TS_FILE" ]; then
    PREV_EPOCH=$(cat "$PREV_TS_FILE")
    GAP=$(( TIMESTAMP_EPOCH - PREV_EPOCH ))
    if [ "$GAP" -gt 600 ] && [ -z "$EVENT" ]; then
        EVENT="SLEEP_WAKE"
    fi
fi
echo "$TIMESTAMP_EPOCH" > "$PREV_TS_FILE"

# ── Init CSV header ───────────────────────────────────────────────────────────
if [ ! -f "$LOG_FILE" ]; then
    echo "timestamp,percentage,ac_connected,status,voltage_v,temp_c,daily_min_soc,daily_max_soc,event" > "$LOG_FILE"
fi

# Fixed by Muse (20 Dec 2026): rotate the usage CSV at ~5 MB, keeping the header plus the most recent 20,000 rows (~69 days at 5-minute intervals, so 30-day grid summaries still work).
if [ -f "$LOG_FILE" ] && [ "$(stat -f%z "$LOG_FILE" 2>/dev/null || echo 0)" -gt 5000000 ]; then
    { head -n 1 "$LOG_FILE"; tail -n 20000 "$LOG_FILE"; } > "${LOG_FILE}.tmp" && mv "${LOG_FILE}.tmp" "$LOG_FILE"
fi

# ── Append row ────────────────────────────────────────────────────────────────
echo "$TIMESTAMP,$PERCENTAGE,$AC_CONNECTED,$STATUS,$VOLTAGE_V,$TEMP_C,$DAILY_MIN,$DAILY_MAX,$EVENT" >> "$LOG_FILE"
