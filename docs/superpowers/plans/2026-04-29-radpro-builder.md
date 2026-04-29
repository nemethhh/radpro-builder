# radpro-builder Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Wire up a repo that applies git patches to upstream radpro firmware, builds only the affected devices, and publishes releases matching upstream naming conventions.

**Architecture:** The upstream radpro source lives as a git submodule pinned to a tag. Patches under `patches/<device>/` are applied to the submodule before each build. Two GitHub Actions workflows handle build+release (on push/manual) and daily upstream version detection (auto-commits submodule bumps, then triggers build).

**Tech Stack:** PlatformIO CLI, Python 3 (pyelftools, pyserial, requests), GitHub Actions, `gh` CLI

---

## File Map

| Path | Action | Responsibility |
|---|---|---|
| `radpro/` | Create (submodule) | Upstream source, pinned to tag |
| `.gitmodules` | Create | Submodule declaration |
| `.gitignore` | Create | Ignore `docs/reference`, build artifacts |
| `patches/bosean-fs5000/001-data-mode.patch` | Create | Adds `-DDATA_MODE` to `bosean-fs5000_common` |
| `scripts/sign-patched.py` | Create | Signs only patched devices using upstream `sign.py` functions |
| `scripts/build.sh` | Create | Local build pipeline (mirrors CI) |
| `.github/workflows/build.yml` | Create | Build, sign, package, and release on push/dispatch |
| `.github/workflows/check-upstream.yml` | Create | Daily upstream tag check, auto-commit bump, trigger build |

---

## Task 1: Repository foundation — submodule and gitignore

**Files:**
- Create: `.gitmodules` (via `git submodule add`)
- Create: `.gitignore`

- [ ] **Step 1: Add radpro as a git submodule pinned to the 3.1.1 tag**

```bash
git submodule add https://github.com/Gissio/radpro.git radpro
git -C radpro checkout 3.1.1
git add .gitmodules radpro
```

- [ ] **Step 2: Create `.gitignore`**

```
docs/reference/
firmware/
radpro/platform.io/.pio/
*.zip
```

- [ ] **Step 3: Verify submodule is at the correct tag**

Run: `git -C radpro describe --tags --exact-match`
Expected output: `3.1.1`

- [ ] **Step 4: Commit**

```bash
git add .gitignore
git commit -m "feat: add radpro submodule at 3.1.1 and gitignore"
```

---

## Task 2: Create the bosean-fs5000 DATA_MODE patch

**Files:**
- Create: `patches/bosean-fs5000/001-data-mode.patch`

The patch adds `-DDATA_MODE` to the `bosean-fs5000_common` section of `radpro/tools/platformio.ini.base`. This enables UART communication on the FS-5000 without requiring a USB connection ([discussion #302](https://github.com/Gissio/radpro/discussions/302)).

- [ ] **Step 1: Edit the base ini file inside the submodule**

Open `radpro/tools/platformio.ini.base`. Find the `[bosean-fs5000_common]` section. Add `-DDATA_MODE` on the line directly before `-DGAME`:

```ini
[bosean-fs5000_common]
extends = base
board = stm32l431rc
; extra_scripts = pre:scripts/hardfloat.py
build_flags =
    ${base.build_flags}
    -DFS5000
    -DFIRMWARE_BASE=0x08000000
    -DUSB_AUTOPOWER_ON
    -DBOOTLOADER
    -DSTM32_SYNC_PERIPHERALS
    -DPWR_VCC
    -DPWR_USB
    -DKEYBOARD_3_KEYS
    -DDISPLAY_COLOR
    -DBUZZER
    -DVIBRATOR
    -DPULSE_LED
    -DALERT_LED
    -DDATA_MODE
    -DGAME
lib_ignore = libusb_stm32
```

- [ ] **Step 2: Generate the patch file**

```bash
mkdir -p patches/bosean-fs5000
git -C radpro diff tools/platformio.ini.base > patches/bosean-fs5000/001-data-mode.patch
```

- [ ] **Step 3: Verify the patch applies cleanly on a clean submodule**

```bash
git -C radpro checkout -- tools/platformio.ini.base
git -C radpro apply ../patches/bosean-fs5000/001-data-mode.patch --check
```

Expected output: no errors (silent success)

- [ ] **Step 4: Reset the submodule**

```bash
git -C radpro checkout -- tools/platformio.ini.base
```

- [ ] **Step 5: Commit**

```bash
git add patches/bosean-fs5000/001-data-mode.patch
git commit -m "feat: add DATA_MODE patch for bosean-fs5000"
```

---

## Task 3: Create the sign wrapper script

**Files:**
- Create: `scripts/sign-patched.py`

The wrapper loads `sign.py`'s function definitions only (skips the module-level loop that signs all devices), then calls `sign_firmware()` for each device found in `patches/`.

- [ ] **Step 1: Write the script**

```python
#!/usr/bin/env python3
import os

root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sign_py = os.path.join(root, "radpro", "tools", "sign.py")
firmware_dir = os.path.join(root, "firmware")
os.makedirs(firmware_dir, exist_ok=True)
os.chdir(firmware_dir)

with open(sign_py) as f:
    source = f.read()
# Split on the module-level "# Sign firmware" comment to load only function defs
defs_only = source.split("\n# Sign firmware\n")[0]
namespace = {"__file__": sign_py}
exec(compile(defs_only, sign_py, "exec"), namespace)

patches_dir = os.path.join(root, "patches")
devices = sorted(
    d for d in os.listdir(patches_dir)
    if os.path.isdir(os.path.join(patches_dir, d))
)
for device in devices:
    namespace["sign_firmware"](device)
```

- [ ] **Step 2: Verify the script has no syntax errors**

Run: `python3 -m py_compile scripts/sign-patched.py && echo OK`
Expected output: `OK`

- [ ] **Step 3: Verify the split sentinel exists in upstream sign.py**

Run: `grep -c "^# Sign firmware$" radpro/tools/sign.py`
Expected output: `1`

- [ ] **Step 4: Commit**

```bash
git add scripts/sign-patched.py
git commit -m "feat: add sign-patched.py wrapper for patched-devices-only signing"
```

---

## Task 4: Create the local build script

**Files:**
- Create: `scripts/build.sh`

- [ ] **Step 1: Write the script**

```bash
#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

echo "==> Resetting submodule to clean state"
git -C radpro checkout -- .

echo "==> Applying patches"
for device_dir in patches/*/; do
    device=$(basename "$device_dir")
    for patch in $(ls "patches/${device}"/*.patch | sort); do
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
import re, sys
m = re.search(r'FIRMWARE_VERSION \"([^\"]+)\"', open('radpro/platform.io/src/system/system.h').read())
print(m.group(1))
")
cd firmware
zip -r "../radpro-${version}.zip" .
cd ..

echo ""
echo "Done: radpro-${version}.zip"
```

- [ ] **Step 2: Check bash syntax**

Run: `bash -n scripts/build.sh && echo OK`
Expected output: `OK`

- [ ] **Step 3: Make executable and commit**

```bash
chmod +x scripts/build.sh
git add scripts/build.sh
git commit -m "feat: add local build script"
```

---

## Task 5: Create the build and release workflow

**Files:**
- Create: `.github/workflows/build.yml`

- [ ] **Step 1: Create the workflow directory**

```bash
mkdir -p .github/workflows
```

- [ ] **Step 2: Write `.github/workflows/build.yml`**

```yaml
name: Build and release

on:
  push:
    branches: [main]
  workflow_dispatch:
    inputs:
      force:
        description: Overwrite existing release
        type: boolean
        default: false

jobs:
  build:
    runs-on: ubuntu-latest
    permissions:
      contents: write

    steps:
      - uses: actions/checkout@v4
        with:
          submodules: true

      - uses: actions/setup-python@v5
        with:
          python-version: '3.x'

      - uses: actions/cache@v4
        with:
          path: ~/.cache/pip
          key: ${{ runner.os }}-pip

      - uses: actions/cache@v3
        with:
          path: ~/.platformio/.cache
          key: ${{ runner.os }}-pio

      - name: Install dependencies
        run: |
          pip install -U platformio
          pip install -r radpro/tools/requirements.txt
          pio upgrade

      - name: Apply patches
        run: |
          for device_dir in patches/*/; do
            device=$(basename "$device_dir")
            for patch in $(ls "patches/${device}"/*.patch | sort); do
              echo "Applying $patch"
              git -C radpro apply "../${patch}"
            done
          done

      - name: Regenerate platformio.ini
        run: python radpro/tools/build-env.py

      - name: Build patched devices
        run: |
          for device_dir in patches/*/; do
            device=$(basename "$device_dir")
            envs=$(grep "^\[env:${device}-" radpro/platform.io/platformio.ini | sed 's/\[env://;s/\]//')
            for env in $envs; do
              echo "Building $env"
              pio run -d radpro/platform.io -e "$env"
            done
          done

      - name: Sign firmware
        run: python scripts/sign-patched.py

      - name: Read firmware version
        id: version
        run: |
          version=$(python3 -c "
          import re
          m = re.search(r'FIRMWARE_VERSION \"([^\"]+)\"', open('radpro/platform.io/src/system/system.h').read())
          print(m.group(1))
          ")
          echo "version=$version" >> "$GITHUB_OUTPUT"

      - name: Package firmware
        run: |
          cd firmware
          zip -r "../radpro-${{ steps.version.outputs.version }}.zip" .

      - name: Check if release exists
        id: release_check
        run: |
          if gh release view "v${{ steps.version.outputs.version }}" --repo "$GITHUB_REPOSITORY" &>/dev/null; then
            echo "exists=true" >> "$GITHUB_OUTPUT"
          else
            echo "exists=false" >> "$GITHUB_OUTPUT"
          fi
        env:
          GH_TOKEN: ${{ secrets.GITHUB_TOKEN }}

      - name: Publish release
        if: steps.release_check.outputs.exists == 'false' || inputs.force == true
        run: |
          if [ "${{ steps.release_check.outputs.exists }}" = "true" ]; then
            gh release delete "v${{ steps.version.outputs.version }}" --repo "$GITHUB_REPOSITORY" --yes
          fi
          gh release create "v${{ steps.version.outputs.version }}" \
            "radpro-${{ steps.version.outputs.version }}.zip" \
            --title "Rad Pro ${{ steps.version.outputs.version }}" \
            --notes "Patched build of upstream [Rad Pro ${{ steps.version.outputs.version }}](https://github.com/Gissio/radpro/releases/tag/${{ steps.version.outputs.version }})."
        env:
          GH_TOKEN: ${{ secrets.GITHUB_TOKEN }}
```

- [ ] **Step 3: Validate YAML syntax**

Run: `python3 -c "import yaml; yaml.safe_load(open('.github/workflows/build.yml')); print('OK')"`
Expected output: `OK`

- [ ] **Step 4: Commit**

```bash
git add .github/workflows/build.yml
git commit -m "feat: add build and release workflow"
```

---

## Task 6: Create the upstream check workflow

**Files:**
- Create: `.github/workflows/check-upstream.yml`

This workflow runs daily, detects new upstream releases, bumps the submodule, and explicitly triggers `build.yml` via the API (required because `GITHUB_TOKEN`-pushed commits do not auto-trigger workflows).

- [ ] **Step 1: Write `.github/workflows/check-upstream.yml`**

```yaml
name: Check upstream

on:
  schedule:
    - cron: '0 8 * * *'
  workflow_dispatch:

jobs:
  check:
    runs-on: ubuntu-latest
    permissions:
      contents: write
      actions: write

    steps:
      - uses: actions/checkout@v4
        with:
          submodules: true

      - name: Check for new upstream release
        id: check
        run: |
          latest=$(gh api repos/Gissio/radpro/releases/latest --jq '.tag_name')
          current=$(git -C radpro describe --tags --exact-match HEAD 2>/dev/null || echo "unknown")
          echo "latest=$latest" >> "$GITHUB_OUTPUT"
          echo "current=$current" >> "$GITHUB_OUTPUT"
          if [ "$latest" != "$current" ]; then
            echo "needs_update=true" >> "$GITHUB_OUTPUT"
          else
            echo "needs_update=false" >> "$GITHUB_OUTPUT"
          fi
        env:
          GH_TOKEN: ${{ secrets.GITHUB_TOKEN }}

      - name: Bump submodule and trigger build
        if: steps.check.outputs.needs_update == 'true'
        run: |
          git config user.name "github-actions[bot]"
          git config user.email "github-actions[bot]@users.noreply.github.com"
          git -C radpro fetch --tags
          git -C radpro checkout ${{ steps.check.outputs.latest }}
          git add radpro
          git commit -m "chore: bump radpro to ${{ steps.check.outputs.latest }}"
          git push
          gh workflow run build.yml
        env:
          GH_TOKEN: ${{ secrets.GITHUB_TOKEN }}
```

- [ ] **Step 2: Validate YAML syntax**

Run: `python3 -c "import yaml; yaml.safe_load(open('.github/workflows/check-upstream.yml')); print('OK')"`
Expected output: `OK`

- [ ] **Step 3: Commit and push**

```bash
git add .github/workflows/check-upstream.yml
git commit -m "feat: add daily upstream check workflow"
git push -u origin main
```

---

## Task 7: Verify end-to-end locally (optional smoke test)

Skip this task if you don't have PlatformIO installed locally — the CI run after push serves as the integration test. Run only if you want to validate locally before relying on CI.

**Prerequisites:** `pip install platformio pyelftools pyserial requests`

- [ ] **Step 1: Run the build script**

```bash
bash scripts/build.sh
```

Expected: patches apply, all ~27 `bosean-fs5000-*` environments build, `firmware/bosean-fs5000/firmware/` directory is populated, `radpro-3.1.1.zip` is created.

- [ ] **Step 2: Verify the zip contains signed binaries**

```bash
unzip -l radpro-3.1.1.zip | grep "\.bin"
```

Expected: lines like `bosean-fs5000/firmware/radpro-bosean-fs5000-en-3.1.1.bin`

- [ ] **Step 3: Verify the patch was applied during the build**

```bash
grep "DATA_MODE" radpro/tools/platformio.ini.base
```

Expected: `    -DDATA_MODE`

Note: the submodule will have the patch applied (dirty). The next `scripts/build.sh` run resets it first via `git -C radpro checkout -- .`
