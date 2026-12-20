#!/bin/bash
export PATH=/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin

DISCH_STATE=$(/usr/local/bin/battery status_csv 2>/dev/null | cut -d',' -f4 | tr -d '[:space:]')
# Fixed by Muse (20 Dec 2026): propagate the battery command's exit code (and only notify on success) so App Intents/UI can report failures honestly.
if [ "$DISCH_STATE" = "discharging" ]; then
    /usr/local/bin/battery adapter off >/dev/null 2>&1
    _TOGGLE_EXIT=$?
    if [ "$_TOGGLE_EXIT" -eq 0 ]; then
        osascript -e 'display notification "Power adapter ENABLED (AC restored; maintain paused)" with title "Not100"' 2>/dev/null || true
    fi
else
    /usr/local/bin/battery adapter on >/dev/null 2>&1
    _TOGGLE_EXIT=$?
    if [ "$_TOGGLE_EXIT" -eq 0 ]; then
        osascript -e 'display notification "Power adapter DISABLED (running on battery; maintain paused)" with title "Not100"' 2>/dev/null || true
    fi
fi
exit "$_TOGGLE_EXIT"
