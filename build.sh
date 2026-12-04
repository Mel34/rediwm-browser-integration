#!/bin/sh
# Packs the extension into dist/rediwm-browser-integration-<versión>.xpi
set -eu
cd "$(dirname "$0")"
v=$(python3 -c 'import json; print(json.load(open("extension/manifest.json"))["version"])')
mkdir -p dist
rm -f "dist/rediwm-browser-integration-$v.xpi"
(cd extension && zip -qr -X "../dist/rediwm-browser-integration-$v.xpi" .)
echo "dist/rediwm-browser-integration-$v.xpi"
