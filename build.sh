#!/bin/sh
# Package the unsigned Firefox extension for AMO signing.
set -eu
cd "$(dirname "$0")"
command -v jq >/dev/null || { echo 'jq is required.' >&2; exit 1; }
command -v zip >/dev/null || { echo 'zip is required.' >&2; exit 1; }
v=$(jq -er '.version | select(type == "string")' extension/manifest.json)
mkdir -p dist
out="rediwm-browser-integration-$v-unsigned.xpi"
rm -f "dist/$out"
(cd extension && zip -qr -X "../dist/$out" .)
echo "dist/$out"
echo 'Unsigned development archive. Sign with Mozilla before system installation.' >&2
