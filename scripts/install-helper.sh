#!/bin/bash
set -euo pipefail

project=$(cd "$(dirname "$0")/.." && pwd)
check=false
if [[ "${1:-}" == "--check" ]]; then
    check=true
    shift
fi
if [[ $# -gt 1 ]]; then
    printf '%s\n' 'Usage: install-helper.sh [--check] [MagCharge.app]' >&2
    exit 2
fi
app="${1:-$project/dist/MagCharge.app}"
service=com.huang.MagCharge.helper
binary="/Library/PrivilegedHelperTools/$service"
config="/Library/LaunchDaemons/$service.plist"
state=/var/db/MagCharge

if ! $check && [[ $EUID != 0 ]]; then
    printf '%s\n' 'Run with sudo to register the system helper. Use --check for a read-only check.' >&2
    exit 1
fi
stage=$(/usr/bin/mktemp -d)
trap 'rm -rf "$stage"' EXIT
/usr/bin/ditto "$app" "$stage/MagCharge.app"
app="$stage/MagCharge.app"
helper="$app/Contents/Helpers/MagChargeHelper"
/usr/bin/codesign --verify --deep --strict "$app"
/usr/bin/codesign --verify --strict "$helper"
[[ $(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$app/Contents/Info.plist") == com.huang.MagCharge ]]
clientHash=$(/usr/bin/codesign -dv --verbose=4 "$app" 2>&1 | /usr/bin/sed -n 's/^CDHash=//p')
if [[ ! "$clientHash" =~ ^[0-9a-f]{40}$ ]]; then
    printf '%s\n' 'Could not identify the signed menu bar app.' >&2
    exit 1
fi
cat > "$stage/service.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key><string>$service</string>
    <key>ProgramArguments</key><array><string>$binary</string></array>
    <key>EnvironmentVariables</key>
    <dict><key>MAGCHARGE_CLIENT_HASH</key><string>$clientHash</string></dict>
    <key>MachServices</key><dict><key>$service</key><true/></dict>
    <key>KeepAlive</key><dict><key>SuccessfulExit</key><false/></dict>
    <key>RunAtLoad</key><true/>
    <key>ExitTimeOut</key><integer>10</integer>
</dict>
</plist>
PLIST
/usr/bin/plutil -lint "$stage/service.plist"
if $check; then
    printf '%s\n' 'App signature, helper signature and launchd configuration are valid.'
    exit 0
fi

/usr/bin/install -d -o root -g wheel -m 700 "$state"
/bin/mkdir -p /Library/PrivilegedHelperTools
if [[ -f "$binary" ]]; then /bin/cp -p "$binary" "$stage/previous-helper"; fi
if [[ -f "$config" ]]; then /bin/cp -p "$config" "$stage/previous-config"; fi

loaded=false
if service_status=$(/bin/launchctl print "system/$service" 2>/dev/null); then
    loaded=true
    previous_pid=$(printf '%s\n' "$service_status" | /usr/bin/sed -n 's/^[[:space:]]*pid = \([0-9][0-9]*\)$/\1/p' | /usr/bin/head -1)
    /bin/launchctl bootout "system/$service"
    if [[ -n "$previous_pid" ]]; then
        for ((attempt = 0; attempt < 40; attempt++)); do
            if ! /bin/kill -0 "$previous_pid" 2>/dev/null; then break; fi
            /bin/sleep 0.25
        done
    fi
fi
if [[ -e "$state/recover" ]]; then
    if [[ -f "$config" ]]; then /bin/launchctl bootstrap system "$config"; fi
    printf '%s\n' 'The previous helper is restoring system power. Please try again after it finishes.' >&2
    exit 1
fi

# 新助手注册失败时恢复原二进制和配置，并按更新前的状态重新加载服务。
restore_previous() {
    /bin/launchctl bootout "system/$service" >/dev/null 2>&1 || true
    if [[ -f "$stage/previous-helper" ]]; then
        /usr/bin/install -o root -g wheel -m 755 "$stage/previous-helper" "$binary"
    else
        /bin/rm -f "$binary"
    fi
    if [[ -f "$stage/previous-config" ]]; then
        /usr/bin/install -o root -g wheel -m 644 "$stage/previous-config" "$config"
        if $loaded; then /bin/launchctl bootstrap system "$config"; fi
    else
        /bin/rm -f "$config"
    fi
}

if ! /usr/bin/install -o root -g wheel -m 755 "$helper" "$binary" ||
   ! /usr/bin/install -o root -g wheel -m 644 "$stage/service.plist" "$config" ||
   ! /bin/launchctl bootstrap system "$config" ||
   ! /bin/launchctl print "system/$service" >/dev/null; then
    restore_previous
    exit 1
fi
printf '%s\n' 'The helper is registered. Open MagCharge and enable management after leaving other charge limiters.'
