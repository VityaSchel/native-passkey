#!/bin/bash
set -euo pipefail
export PATH=/usr/bin:/bin:/usr/sbin:/sbin

app=${1:?usage: scripts/package.sh <app> <epoch> <zip>}
readonly app epoch=$2 zip=$3

rm -f "$zip"
chmod -R u=rwX,go=rX "$app"
find "$app" -exec touch -h -d "$(date -u -r "$epoch" +%Y-%m-%dT%H:%M:%SZ)" {} +
cd "$(dirname "$app")"
find "$(basename "$app")" | LC_ALL=C sort | env -i PATH="$PATH" TZ=UTC LC_ALL=C zip -q -X -y -9 -@ "$zip"
