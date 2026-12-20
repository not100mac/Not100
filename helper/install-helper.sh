#!/bin/bash
set -euo pipefail

# Not100 Helper Installer (Apple Silicon macOS)
# Installs /usr/local/bin/battery, /usr/local/bin/smc, ~/.battery automation scripts,
# LaunchAgents, and passwordless sudoers entry for SMC charge control.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BIN_SRC="$SCRIPT_DIR/bin"
SCRIPTS_SRC="$SCRIPT_DIR/scripts"

ARCH="$(uname -m)"
if [ "$ARCH" != "arm64" ]; then
  echo "⚠️  Note: Included /usr/local/bin/smc binary is built for Apple Silicon (arm64); detected $ARCH."
fi

if [ ! -f "$BIN_SRC/battery" ] || [ ! -f "$BIN_SRC/smc" ]; then
  echo "❌ Helper binaries not found in $BIN_SRC"
  exit 1
fi

USER_SETUP_ONLY="${1:-}"
if [ "$USER_SETUP_ONLY" != "--user-setup" ]; then
  echo "🔋 Installing Not100 helper tools..."
  echo "   (Administrator password required once for /usr/local/bin & /private/etc/sudoers.d/battery)"

  sudo mkdir -p /usr/local/bin /private/etc/sudoers.d
  sudo cp "$BIN_SRC/battery" /usr/local/bin/battery
  sudo cp "$BIN_SRC/smc" /usr/local/bin/smc
  sudo chmod 755 /usr/local/bin/battery /usr/local/bin/smc
  # Fixed by Muse (20 Dec 2026): chown failure now fails the install (set -e) instead of being masked with '|| true'.
  sudo chown root:wheel /usr/local/bin/battery /usr/local/bin/smc
fi

CONFIG_DIR="$HOME/.battery"
mkdir -p "$CONFIG_DIR/reports" "$CONFIG_DIR/swiftbar-plugins" "$HOME/Library/LaunchAgents"

for f in battery_watchdog.sh battery_temp_guard.sh battery_logger.sh battery_discharge_tracker.sh battery_health_weekly.sh battery_monthly_report.sh battery_analyze.sh do_calibration.sh; do
  cp "$SCRIPTS_SRC/$f" "$CONFIG_DIR/$f"
  chmod +x "$CONFIG_DIR/$f"
done

cp "$SCRIPTS_SRC/stop_calibration.sh" "$CONFIG_DIR/swiftbar-plugins/.stop_calibration.sh"
cp "$SCRIPTS_SRC/toggle_temp_guard.sh" "$CONFIG_DIR/swiftbar-plugins/.toggle_temp_guard.sh"
cp "$SCRIPTS_SRC/toggle_adapter.sh" "$CONFIG_DIR/swiftbar-plugins/.toggle_adapter.sh"
cp "$SCRIPTS_SRC/charge_action.sh" "$CONFIG_DIR/swiftbar-plugins/.charge_action.sh"
cp "$SCRIPTS_SRC/calibration_progress.sh" "$CONFIG_DIR/swiftbar-plugins/.calibration_progress.sh"
chmod +x \
  "$CONFIG_DIR/swiftbar-plugins/.stop_calibration.sh" \
  "$CONFIG_DIR/swiftbar-plugins/.toggle_temp_guard.sh" \
  "$CONFIG_DIR/swiftbar-plugins/.toggle_adapter.sh" \
  "$CONFIG_DIR/swiftbar-plugins/.charge_action.sh" \
  "$CONFIG_DIR/swiftbar-plugins/.calibration_progress.sh"

# Default temp guard threshold to 35°C if missing (user enables Heat Guard in Not100 Pro / Trial)
if [ ! -f "$CONFIG_DIR/.temp_guard_threshold" ]; then
  echo "35" > "$CONFIG_DIR/.temp_guard_threshold"
fi

# Configure passwordless sudo for SMC keys used by Not100 / battery CLI
if [ "$USER_SETUP_ONLY" != "--user-setup" ]; then
  # Fixed by Muse (20 Dec 2026): pass the installing user explicitly so the sudoers rule is scoped to them, not every local account (sudo would otherwise see USER=root).
  sudo /usr/local/bin/battery visudo "$USER"
fi

# Write LaunchAgents using current user's $HOME
cat > "$HOME/Library/LaunchAgents/com.battery.watchdog.plist" << PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>
    <string>com.battery.watchdog</string>
    <key>ProgramArguments</key>
    <array>
        <string>/bin/bash</string>
        <string>$HOME/.battery/battery_watchdog.sh</string>
    </array>
    <key>StartInterval</key>
    <integer>300</integer>
    <key>RunAtLoad</key>
    <true/>
    <key>AbandonProcessGroup</key>
    <true/>
    <key>StandardOutPath</key>
    <string>$HOME/.battery/battery_watchdog.log</string>
    <key>StandardErrorPath</key>
    <string>$HOME/.battery/battery_watchdog.log</string>
</dict>
</plist>
PLIST

cat > "$HOME/Library/LaunchAgents/com.battery.tempguard.plist" << PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>
    <string>com.battery.tempguard</string>
    <key>ProgramArguments</key>
    <array>
        <string>/bin/bash</string>
        <string>$HOME/.battery/battery_temp_guard.sh</string>
    </array>
    <key>StartInterval</key>
    <integer>300</integer>
    <key>RunAtLoad</key>
    <true/>
    <key>StandardOutPath</key>
    <string>$HOME/.battery/temp_guard.log</string>
    <key>StandardErrorPath</key>
    <string>$HOME/.battery/temp_guard.log</string>
</dict>
</plist>
PLIST

cat > "$HOME/Library/LaunchAgents/com.battery.logger.plist" << PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>
    <string>com.battery.logger</string>
    <key>ProgramArguments</key>
    <array>
        <string>/bin/bash</string>
        <string>$HOME/.battery/battery_logger.sh</string>
    </array>
    <key>StartInterval</key>
    <integer>300</integer>
    <key>RunAtLoad</key>
    <true/>
    <key>StandardOutPath</key>
    <string>$HOME/.battery/logger.log</string>
    <key>StandardErrorPath</key>
    <string>$HOME/.battery/logger.log</string>
</dict>
</plist>
PLIST

cat > "$HOME/Library/LaunchAgents/com.battery.dischargetracker.plist" << PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>
    <string>com.battery.dischargetracker</string>
    <key>ProgramArguments</key>
    <array>
        <string>/bin/bash</string>
        <string>$HOME/.battery/battery_discharge_tracker.sh</string>
    </array>
    <key>StartInterval</key>
    <integer>300</integer>
    <key>RunAtLoad</key>
    <true/>
    <key>StandardOutPath</key>
    <string>$HOME/.battery/discharge_tracker.log</string>
    <key>StandardErrorPath</key>
    <string>$HOME/.battery/discharge_tracker.log</string>
</dict>
</plist>
PLIST

cat > "$HOME/Library/LaunchAgents/com.battery.health.plist" << PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>
    <string>com.battery.health</string>
    <key>ProgramArguments</key>
    <array>
        <string>/bin/bash</string>
        <string>$HOME/.battery/battery_health_weekly.sh</string>
    </array>
    <key>StartCalendarInterval</key>
    <dict>
        <key>Weekday</key>
        <integer>0</integer>
        <key>Hour</key>
        <integer>10</integer>
        <key>Minute</key>
        <integer>0</integer>
    </dict>
    <key>RunAtLoad</key>
    <false/>
    <key>StandardOutPath</key>
    <string>$HOME/.battery/health_weekly.log</string>
    <key>StandardErrorPath</key>
    <string>$HOME/.battery/health_weekly.log</string>
</dict>
</plist>
PLIST

cat > "$HOME/Library/LaunchAgents/com.battery.monthlyreport.plist" << PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>
    <string>com.battery.monthlyreport</string>
    <key>ProgramArguments</key>
    <array>
        <string>/bin/bash</string>
        <string>$HOME/.battery/battery_monthly_report.sh</string>
    </array>
    <key>StartCalendarInterval</key>
    <dict>
        <key>Day</key>
        <integer>1</integer>
        <key>Hour</key>
        <integer>9</integer>
        <key>Minute</key>
        <integer>0</integer>
    </dict>
    <key>RunAtLoad</key>
    <false/>
    <key>StandardOutPath</key>
    <string>$HOME/.battery/reports/monthly_report.log</string>
    <key>StandardErrorPath</key>
    <string>$HOME/.battery/reports/monthly_report.log</string>
</dict>
</plist>
PLIST

UID_NUM="$(id -u)"
for label in com.battery.watchdog com.battery.tempguard com.battery.logger com.battery.dischargetracker com.battery.health com.battery.monthlyreport; do
  PLIST_PATH="$HOME/Library/LaunchAgents/${label}.plist"
  launchctl bootout "gui/$UID_NUM/$label" 2>/dev/null || true
  launchctl bootstrap "gui/$UID_NUM" "$PLIST_PATH" 2>/dev/null || launchctl load "$PLIST_PATH" 2>/dev/null || true
done

if /usr/bin/sudo -n /usr/local/bin/smc -k CHTE -r >/dev/null 2>&1 || /usr/bin/sudo -n /usr/local/bin/smc -k CH0B -r >/dev/null 2>&1; then
  echo "✅ Not100 helper setup complete! You can switch back to Not100."
else
  echo "⚠️  Files installed, but passwordless SMC test did not pass yet. Run: sudo /usr/local/bin/battery visudo $USER"
fi
