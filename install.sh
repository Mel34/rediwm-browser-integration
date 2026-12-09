#!/bin/sh
# Install a signed RediWM browser extension and its native Zig host for Firefox.
# Usage: sudo ./install.sh --xpi /path/to/AMO-signed.xpi
#        sudo ./install.sh --remove
set -eu
umask 022

EXT_ID='media@rediwm'
HOST='/usr/lib/rediwm/browser-media-host'
MANIFEST='/usr/lib/mozilla/native-messaging-hosts/rediwm_media.json'
XPI='/usr/share/rediwm/browser-media.xpi'
POLICY='/etc/firefox/policies/policies.json'
MARKER='/usr/share/rediwm/browser-media.policy-owned'
URL='file:///usr/share/rediwm/browser-media.xpi'
SOURCE_HOST="$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)/zig-out/bin/browser-media-host"

usage() {
    echo "Usage: sudo ./install.sh --xpi /path/to/signed-extension.xpi | --remove" >&2
    exit 2
}
[ "$(id -u)" -eq 0 ] || { echo 'Run as root (sudo).' >&2; exit 1; }
command -v jq >/dev/null || { echo 'jq is required for safe policy merging.' >&2; exit 1; }
[ "$#" -ge 1 ] || usage

# A managed install owns only two Firefox policy keys. All other keys survive.
check_policy() {
    [ ! -L "$POLICY" ] || { echo 'Refusing symlinked policy file.' >&2; exit 1; }
    if [ -e "$POLICY" ]; then
        jq -e 'type == "object" and (.policies | type == "object") and
            ((.policies.ExtensionSettings // {}) | type == "object") and
            ((.policies.Preferences // {}) | type == "object")' "$POLICY" >/dev/null ||
            { echo 'Invalid or incompatible Firefox policies.json.' >&2; exit 1; }
    fi
}
write_policy() {
    mkdir -p "$(dirname "$POLICY")"
    tmp="$(mktemp "$(dirname "$POLICY")/.policies.json.XXXXXXXX")"
    if [ -e "$POLICY" ]; then
        jq --arg url "$URL" "$1" "$POLICY" > "$tmp"
    else
        printf '{"policies":{}}\n' | jq --arg url "$URL" "$1" > "$tmp"
    fi
    chmod 644 "$tmp"
    mv -f "$tmp" "$POLICY"
}
if [ "$1" = '--remove' ]; then
    [ "$#" -eq 1 ] || usage
    [ -f "$MARKER" ] || { echo 'No system installation owned by this installer.' >&2; exit 1; }
    check_policy
    if [ -e "$POLICY" ]; then
        jq -e --arg url "$URL" '
            .policies.ExtensionSettings["media@rediwm"] ==
                {"installation_mode":"force_installed","install_url":$url} and
            .policies.Preferences["media.hardwaremediakeys.enabled"] ==
                {"Value":false,"Status":"locked"}' "$POLICY" >/dev/null ||
            { echo 'Managed policy values changed; refusing destructive removal.' >&2; exit 1; }
        write_policy '
            del(.policies.ExtensionSettings["media@rediwm"]) |
            del(.policies.Preferences["media.hardwaremediakeys.enabled"]) |
            if .policies.ExtensionSettings == {} then del(.policies.ExtensionSettings) else . end |
            if .policies.Preferences == {} then del(.policies.Preferences) else . end'
    fi
    rm -f "$MANIFEST" "$HOST" "$XPI" "$MARKER"
    echo 'RediWM system browser integration removed. Restart Firefox.'
    exit 0
fi

[ "$1" = '--xpi' ] && [ "$#" -eq 2 ] || usage
SIGNED_XPI=$2
[ -f "$SIGNED_XPI" ] || { echo 'Signed XPI not found.' >&2; exit 1; }
[ -x "$SOURCE_HOST" ] || { echo 'Build the native host first: zig build' >&2; exit 1; }
command -v unzip >/dev/null || { echo 'unzip is required to inspect the XPI.' >&2; exit 1; }
unzip -tqq "$SIGNED_XPI" || { echo 'Invalid XPI archive.' >&2; exit 1; }
unzip -Z1 "$SIGNED_XPI" | grep -Eiq '^META-INF/[^/]+\.(rsa|ec|dsa)
if [ ! -f "$MARKER" ] && [ -e "$POLICY" ]; then
    jq -e '.policies.ExtensionSettings["media@rediwm"] == null and
        .policies.Preferences["media.hardwaremediakeys.enabled"] == null' "$POLICY" >/dev/null ||
        { echo 'Existing policy for RediWM extension or media keys; refusing to overwrite.' >&2; exit 1; }
fi
if [ -f "$MARKER" ] && [ -e "$POLICY" ]; then
    jq -e --arg url "$URL" '
        .policies.ExtensionSettings["media@rediwm"] ==
            {"installation_mode":"force_installed","install_url":$url} and
        .policies.Preferences["media.hardwaremediakeys.enabled"] ==
            {"Value":false,"Status":"locked"}' "$POLICY" >/dev/null ||
        { echo 'Managed policy values changed; refusing update.' >&2; exit 1; }
fi
if [ ! -f "$MARKER" ]; then
    for artifact in "$HOST" "$MANIFEST" "$XPI"; do
        if [ -e "$artifact" ] || [ -L "$artifact" ]; then
            echo "Refusing to replace unowned system artifact: $artifact" >&2
            exit 1
        fi
    done
fi
if [ -L "$HOST" ] || [ -L "$XPI" ] || [ -L "$MARKER" ]; then
    echo 'Refusing symlinked installation artifact.' >&2
    exit 1
fi
if [ -L "$MANIFEST" ]; then
    echo 'Refusing symlinked native manifest.' >&2
    exit 1
fi
if [ -e "$MANIFEST" ]; then
    jq -e --arg host "$HOST" '
        .name == "rediwm_media" and .path == $host and
        .allowed_extensions == ["media@rediwm"]' "$MANIFEST" >/dev/null ||
        { echo 'Different system native manifest exists; refusing overwrite.' >&2; exit 1; }
fi
mkdir -p "$(dirname "$HOST")" "$(dirname "$MANIFEST")" "$(dirname "$XPI")"
install -m 755 "$SOURCE_HOST" "$HOST"
install -m 644 "$SIGNED_XPI" "$XPI"
printf '{"name":"rediwm_media","description":"RediWM per-tab native MPRIS host","path":"%s","type":"stdio","allowed_extensions":["%s"]}\n' "$HOST" "$EXT_ID" > "$MANIFEST"
chmod 644 "$MANIFEST"
write_policy '
    .policies.ExtensionSettings["media@rediwm"] =
        {"installation_mode":"force_installed","install_url":$url} |
    .policies.Preferences["media.hardwaremediakeys.enabled"] =
        {"Value":false,"Status":"locked"}'
touch "$MARKER"
echo 'System host and managed extension installed. Restart Firefox; verify about:policies.'
echo 'If a per-user rediwm_media.json exists, it shadows the system manifest.'
 ||
    { echo 'XPI lacks signing metadata; obtain an AMO-signed build.' >&2; exit 1; }
unzip -p "$SIGNED_XPI" manifest.json | jq -e --arg id "$EXT_ID" '
    .browser_specific_settings.gecko.id == $id or
    .applications.gecko.id == $id' >/dev/null ||
    { echo 'XPI extension ID must be media@rediwm.' >&2; exit 1; }
check_policy
if [ ! -f "$MARKER" ] && [ -e "$POLICY" ]; then
    jq -e '.policies.ExtensionSettings["media@rediwm"] == null and
        .policies.Preferences["media.hardwaremediakeys.enabled"] == null' "$POLICY" >/dev/null ||
        { echo 'Existing policy for RediWM extension or media keys; refusing to overwrite.' >&2; exit 1; }
fi
if [ -f "$MARKER" ] && [ -e "$POLICY" ]; then
    jq -e --arg url "$URL" '
        .policies.ExtensionSettings["media@rediwm"] ==
            {"installation_mode":"force_installed","install_url":$url} and
        .policies.Preferences["media.hardwaremediakeys.enabled"] ==
            {"Value":false,"Status":"locked"}' "$POLICY" >/dev/null ||
        { echo 'Managed policy values changed; refusing update.' >&2; exit 1; }
fi
if [ -L "$MANIFEST" ]; then
    echo 'Refusing symlinked native manifest.' >&2
    exit 1
fi
if [ -e "$MANIFEST" ]; then
    jq -e --arg host "$HOST" '
        .name == "rediwm_media" and .path == $host and
        .allowed_extensions == ["media@rediwm"]' "$MANIFEST" >/dev/null ||
        { echo 'Different system native manifest exists; refusing overwrite.' >&2; exit 1; }
fi
mkdir -p "$(dirname "$HOST")" "$(dirname "$MANIFEST")" "$(dirname "$XPI")"
install -m 755 "$SOURCE_HOST" "$HOST"
install -m 644 "$SIGNED_XPI" "$XPI"
printf '{"name":"rediwm_media","description":"RediWM per-tab native MPRIS host","path":"%s","type":"stdio","allowed_extensions":["%s"]}\n' "$HOST" "$EXT_ID" > "$MANIFEST"
chmod 644 "$MANIFEST"
write_policy '
    .policies.ExtensionSettings["media@rediwm"] =
        {"installation_mode":"force_installed","install_url":$url} |
    .policies.Preferences["media.hardwaremediakeys.enabled"] =
        {"Value":false,"Status":"locked"}'
touch "$MARKER"
echo 'System host and managed extension installed. Restart Firefox; verify about:policies.'
echo 'If a per-user rediwm_media.json exists, it shadows the system manifest.'
