#!/bin/bash
set -euo pipefail

service=com.huang.MagCharge.helper
binary="/Library/PrivilegedHelperTools/$service"
config="/Library/LaunchDaemons/$service.plist"
state=/var/db/MagCharge
if [[ $EUID != 0 ]]; then
    printf '%s\n' 'Run with sudo to unregister the system helper.' >&2
    exit 1
fi
loaded=false
if /bin/launchctl print "system/$service" >/dev/null 2>&1; then
    loaded=true
    /bin/launchctl bootout "system/$service"
fi
if [[ -e "$state/recover" ]]; then
    if $loaded && [[ -f "$config" ]]; then /bin/launchctl bootstrap system "$config"; fi
    printf '%s\n' 'The helper is still needed to restore the system power controls.' >&2
    exit 1
fi
/bin/rm -f "$binary" "$config" "$state/settings.json"
if [[ -d "$state" ]]; then /bin/rmdir "$state"; fi
printf '%s\n' 'MagCharge helper removed.'
