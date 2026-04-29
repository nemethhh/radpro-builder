#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

echo "==> Resetting submodule to clean state"
git -C radpro reset --hard HEAD
git -C radpro clean -fdx

echo "==> Applying patches"
for device_dir in patches/*/; do
    device=$(basename "$device_dir")
    for patch in "patches/${device}"/*.patch; do
        [[ -e "$patch" ]] || continue
        echo "  $patch"
        git -C radpro apply "../${patch}"
    done
done

echo "==> Regenerating platformio.ini"
python3 radpro/tools/build-env.py

echo "==> Building patched devices"
for device_dir in patches/*/; do
    device=$(basename "$device_dir")
    envs=$(grep "^\[env:${device}-" radpro/platform.io/platformio.ini | sed 's/\[env://;s/\]//')
    for env in $envs; do
        echo "  Building $env"
        pio run -d radpro/platform.io -e "$env"
    done
done

echo "==> Signing firmware"
python3 scripts/sign-patched.py

echo "==> Packaging"
version=$(python3 -c "
import re
m = re.search(r'FIRMWARE_VERSION \"([^\"]+)\"', open('radpro/platform.io/src/system/system.h').read())
print(m.group(1))
")
cd firmware
rm -f "../radpro-${version}.zip"
zip -r "../radpro-${version}.zip" .
cd ..

echo ""
echo "Done: radpro-${version}.zip"
