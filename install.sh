#!/bin/sh
# Installs the native host for the current user (no root needed).
#   ./install.sh            install or update
#   ./install.sh --remove   uninstall
set -eu

HOST_NAME=rediwm_media
DESTINATION="${XDG_DATA_HOME:-$HOME/.local/share}/rediwm-browser-integration"
IDS='"media@rediwm"'
# Firefox reads ~/.mozilla; Zen and LibreWolf each have their own folder.
DIRECTORIES="$HOME/.mozilla/native-messaging-hosts $HOME/.zen/native-messaging-hosts $HOME/.librewolf/native-messaging-hosts"

if [ "${1:-}" = "--remove" ]; then
    for c in $DIRECTORIES; do rm -f "$c/$HOST_NAME.json"; done
    rm -f "$DESTINATION/host.py"
    rmdir "$DESTINATION" 2>/dev/null || true
    echo "Native host removed."
    exit 0
fi

if ! python3 -c 'import dbus_fast' 2>/dev/null; then
    echo "Missing Python module dbus_fast:" >&2
    echo "  Arch:          sudo pacman -S python-dbus-fast" >&2
    echo "  Debian/Ubuntu: sudo apt install python3-dbus-fast" >&2
    echo "  Fedora:        sudo dnf install python3-dbus-fast" >&2
    echo "  Other:         pip install --user dbus-fast" >&2
    exit 1
fi

mkdir -p "$DESTINATION"
install -m 755 "$(dirname "$0")/host.py" "$DESTINATION/host.py"

for c in $DIRECTORIES; do
    mkdir -p "$c"
    cat > "$c/$HOST_NAME.json" <<EOF
{
  "name": "$HOST_NAME",
  "description": "One MPRIS player per browser tab",
  "path": "$DESTINATION/host.py",
  "type": "stdio",
  "allowed_extensions": [$IDS]
}
EOF
done
echo "Native host installed in $DESTINATION."
echo "Now install the extension and reload any tabs that were already open."
