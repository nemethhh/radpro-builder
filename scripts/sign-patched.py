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
parts = source.split("\n# Sign firmware\n")
if len(parts) != 2:
    raise RuntimeError(f"Expected exactly one '# Sign firmware' sentinel in {sign_py}, found {len(parts) - 1}")
defs_only = parts[0]
namespace = {"__file__": sign_py}
exec(compile(defs_only, sign_py, "exec"), namespace)

patches_dir = os.path.join(root, "patches")
devices = sorted(
    d for d in os.listdir(patches_dir)
    if os.path.isdir(os.path.join(patches_dir, d))
)
for device in devices:
    namespace["sign_firmware"](device)
