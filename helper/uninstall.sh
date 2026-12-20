#!/bin/bash
set -euo pipefail

# Not100 Clean Uninstaller (macOS)
# Safely re-enables SMC charging first, unloads all LaunchAgents,
# and removes binaries, sudoers rules, config data, and Not100.app.

echo "🔋 Uninstalling Not100..."
echo "   Tip: If you activated a Pro key, click Settings → Deactivate Mac in Not100 first to free your slot."

# 1. Stop active charging/calibration daemons and re-enable hardware charging FIRST
if [ -x /usr/local/bin/battery ]; then
  /usr/local/bin/battery maintain stop >/dev/null 2>&1 || true
  /usr/local/bin/battery adapter off >/dev/null 2>&1 || true
  # Fixed by Muse (20 Dec 2026): explicitly re-enable charging in case it was paused (Heat Guard / sleep guard / manual pause).
  /usr/local/bin/battery charging on >/dev/null 2>&1 || true
fi

if [ -x /usr/local/bin/smc ]; then
  /usr/bin/sudo -n /usr/local/bin/smc -k CHTE -w 00000000 >/dev/null 2>&1 \
    || /usr/bin/sudo -n /usr/local/bin/smc -k CH0B -w 00 >/dev/null 2>&1 || true
  /usr/bin/sudo -n /usr/local/bin/smc -k CHIE -w 00 >/dev/null 2>&1 \
    || /usr/bin/sudo -n /usr/local/bin/smc -k CH0J -w 00 >/dev/null 2>&1 \
    || /usr/bin/sudo -n /usr/local/bin/smc -k CH0I -w 00 >/dev/null 2>&1 || true
  # Fixed by Muse (20 Dec 2026): reset MagSafe LED to the system default (ACLC 00).
  /usr/bin/sudo -n /usr/local/bin/smc -k ACLC -w 00 >/dev/null 2>&1 || true
fi

# Fixed by Muse (20 Dec 2026): restore normal macOS sleep and performance mode: clamshell no-sleep (disablesleep) and Low Power Mode must not outlive the app. Warn instead of aborting if the admin prompt is declined.
sudo /usr/bin/pmset -a disablesleep 0 >/dev/null 2>&1 || echo "⚠️  Could not reset disablesleep — run: sudo pmset -a disablesleep 0"
sudo /usr/bin/pmset -a lowpowermode 0 >/dev/null 2>&1 || echo "⚠️  Could not reset Low Power Mode — run: sudo pmset -a lowpowermode 0"

# 2. Quit Not100.app cleanly
osascript -e 'tell application "Not100" to quit' >/dev/null 2>&1 || true
sleep 1
pkill -x Not100 >/dev/null 2>&1 || true

# 3. Unload and remove all Not100 / battery LaunchAgents
UID_NUM="$(id -u)"
for label in \
  com.battery.app \
  battery \
  com.battery.watchdog \
  com.battery.tempguard \
  com.battery.logger \
  com.battery.dischargetracker \
  com.battery.health \
  com.battery.monthlyreport \
  com.battery.lowsleep \
  com.battery.reminder; do
  launchctl bootout "gui/$UID_NUM/$label" >/dev/null 2>&1 || true
  rm -f "$HOME/Library/LaunchAgents/${label}.plist"
done
launchctl bootout "gui/$UID_NUM" "$HOME/Library/LaunchAgents/battery.plist" >/dev/null 2>&1 || true
rm -f "$HOME/Library/LaunchAgents/battery.plist"

# 4. Remove privileged helper binaries & sudoers rule (requires admin password once if still present)
if [ -e /usr/local/bin/battery ] || [ -e /usr/local/bin/smc ] || [ -e /private/etc/sudoers.d/battery ] || [ -e /private/etc/sudoers.d/battery_lowpower ]; then
  echo "   Removing /usr/local/bin/battery, /usr/local/bin/smc, and battery sudoers rules..."
  sudo rm -f /usr/local/bin/battery /usr/local/bin/smc /private/etc/sudoers.d/battery /private/etc/sudoers.d/battery_lowpower
fi

# 5. Remove local telemetry data, Keychain license cache, preferences, and app bundles
rm -rf "$HOME/.battery"
rm -rf "$HOME/Library/Application Support/app.not100.mac"
rm -rf "$HOME/Applications/Not100.app" "/Applications/Not100.app"
security delete-generic-password -s "com.chandan.BatteryGuard.licensing" >/dev/null 2>&1 || true
defaults delete app.not100.mac >/dev/null 2>&1 || true

echo "✅ Not100 has been completely removed and normal macOS charging is enabled."
