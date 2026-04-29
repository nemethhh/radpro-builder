#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

IMAGE="radpro-builder:local"
PIO_CACHE="${HOME}/.cache/radpro-builder-pio"

echo "==> Building Docker image"
docker buildx build -t "$IMAGE" --load docker/

echo "==> Resetting submodule to clean state"
git -C radpro reset --hard HEAD
git -C radpro clean -fdx

shopt -s nullglob
echo "==> Applying patches"
for device_dir in patches/*/; do
    device=$(basename "$device_dir")
    for patch in "patches/${device}"/*.patch; do
        [[ -e "$patch" ]] || continue
        echo "  $patch"
        git -C radpro apply "../${patch}"
    done
done

echo "==> Building, signing, packaging (in Docker)"
mkdir -p "$PIO_CACHE"
# --user prevents Docker from writing root-owned files into the workspace
docker run --rm \
    --user "$(id -u):$(id -g)" \
    -e HOME=/tmp \
    -v "$ROOT:/workspace" \
    -v "$PIO_CACHE:/data/.platformio" \
    "$IMAGE" \
    bash /workspace/scripts/build-inner.sh
