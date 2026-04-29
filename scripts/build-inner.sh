#!/usr/bin/env bash
set -euo pipefail

cd /workspace

echo "==> Regenerating platformio.ini"
(cd /workspace/radpro/tools && python3 build-env.py)

shopt -s nullglob
echo "==> Building patched devices"
for device_dir in patches/*/; do
    device=$(basename "$device_dir")
    envs=$(grep "^\[env:${device}-" radpro/platform.io/platformio.ini | sed 's/\[env://;s/\]//' || true)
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
mkdir -p /workspace/firmware
if [ -z "$(ls -A /workspace/firmware 2>/dev/null)" ]; then
    echo "ERROR: firmware/ is empty — no binaries were produced" >&2
    exit 1
fi
cd /workspace/firmware
rm -f "../radpro-${version}.zip"
zip -r "../radpro-${version}.zip" .

echo ""
echo "Done: radpro-${version}.zip"
