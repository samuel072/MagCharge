#!/bin/bash
set -euo pipefail

resources=$(cd "$(dirname "$0")" && pwd)
if [[ $(basename "$0") == "卸载后台助手.command" ]]; then
    /usr/bin/sudo /bin/bash "$resources/uninstall-helper.sh"
else
    app=$(cd "$resources/../.." && pwd)
    /usr/bin/sudo /bin/bash "$resources/install-helper.sh" "$app"
fi
