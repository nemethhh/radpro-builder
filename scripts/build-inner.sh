#!/usr/bin/env bash
set -euo pipefail

cd /workspace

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
cd /workspace

echo ""
echo "Done: radpro-${version}.zip"
