# radpro-builder Design

## Overview

A GitHub repository that applies git patches to the upstream [radpro](https://github.com/Gissio/radpro) firmware, builds only the affected device firmware, and publishes releases that match upstream naming conventions.

## Repository Structure

```
radpro-builder/
├── radpro/                          # git submodule (upstream, pinned to tag)
├── patches/
│   └── bosean-fs5000/
│       └── 001-data-mode.patch      # adds -DDATA_MODE to bosean-fs5000_common
├── scripts/
│   └── build.sh                     # local build helper (mirrors CI exactly)
├── .github/
│   └── workflows/
│       ├── build.yml                # build, sign, and publish release
│       └── check-upstream.yml       # daily: detect new upstream tags, auto-commit bump
├── .gitmodules
└── .gitignore                       # includes docs/reference/radpro
```

`docs/reference/radpro` is ignored via `.gitignore` and used only as a local reference — it is not part of the build pipeline.

## Patch Convention

Each patch lives under `patches/<device-name>/NNN-description.patch` where:

- `<device-name>` matches the PlatformIO environment prefix (e.g., `bosean-fs5000`)
- `NNN` is a zero-padded numeric prefix for ordering (e.g., `001`)
- Patches are standard git patch files created with `git format-patch` or `git diff`

The presence of a `patches/<device>/` directory is the sole signal that the device needs building. No separate manifest is required.

**First patch:** `patches/bosean-fs5000/001-data-mode.patch` adds `-DDATA_MODE` to the `bosean-fs5000_common` section of `tools/platformio.ini.base`, enabling UART communication without a USB connection (see [discussion #302](https://github.com/Gissio/radpro/discussions/302)).

## Build Flow

Executed by `scripts/build.sh` and mirrored in `build.yml`:

1. **Checkout** — `git submodule update --init --recursive` to pin the submodule
2. **Apply patches** — for each `patches/<device>/NNN-*.patch` in numeric order, run `git apply` inside the `radpro/` submodule; abort on first failure
3. **Discover patched devices** — list subdirectory names under `patches/`
4. **Regenerate platformio.ini** — run `python radpro/tools/build-env.py` (upstream script, unmodified)
5. **Build** — `pio run` scoped to the patched device's environments (all language variants)
6. **Sign** — call `sign_firmware(env)` from upstream `sign.py` for only the patched devices via `scripts/sign-patched.py`; imports upstream's `sign.py` directly, avoids modifying it
7. **Package** — zip signed binaries as `radpro-X.Y.Z.zip`, matching upstream release naming
8. **Release** — create a GitHub release tagged `v<upstream-version>` with the zip as the sole asset; skip if the release already exists (deduplication guard)

The upstream version `X.Y.Z` is read from `radpro/platform.io/src/system/system.h` (`FIRMWARE_VERSION` define), the same way `sign.py` reads it.

## Workflows

### `build.yml`

Triggers:
- Push to `main`
- `workflow_dispatch` with optional `force` boolean input (overwrites an existing release)

Steps follow the build flow above. The release step has `if: success()` — a failed patch application or build never creates or modifies a release.

### `check-upstream.yml`

Triggers:
- Daily schedule (`cron: '0 8 * * *'`)

Steps:
1. Fetch the latest upstream tag via `gh api repos/Gissio/radpro/releases/latest`
2. Read the currently pinned submodule tag via `git -C radpro describe --tags`
3. If they differ: update the submodule to the new tag, commit, and push directly to `main` (requires `contents: write` permission on the workflow)
4. The resulting push triggers `build.yml`

If the new upstream version breaks an existing patch (`git apply` fails), `build.yml` fails loudly with no release artifact. The fix is to update the patch and push — `build.yml` then runs again and creates the release exactly once (deduplication guard prevents duplicates on retries).

## Failure Modes

| Scenario | Outcome |
|---|---|
| Patch does not apply to new upstream | `build.yml` fails at step 2; no release created |
| Build fails (compilation error) | `build.yml` fails at step 5; no release created |
| Release already exists for this version | Release step skipped; build still succeeds |
| `force: true` on `workflow_dispatch` | Existing release overwritten with fresh artifacts |

## Adding a New Patch

1. Check out the `radpro/` submodule, make the change, and run `git diff` or `git format-patch`
2. Save the output to `patches/<device>/NNN-description.patch`
3. Push — `build.yml` applies and builds automatically

## Adding a New Device

Create `patches/<new-device>/` with at least one `.patch` file. The build pipeline discovers it automatically — no workflow or script changes required.

## Dependencies

- PlatformIO CLI (`pip install platformio`)
- Python 3.x with `pyelftools` (`pip install -r radpro/tools/requirements.txt`)
- `gh` CLI (available in GitHub Actions runners by default)
