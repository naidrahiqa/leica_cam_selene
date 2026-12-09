#!/usr/bin/env python3
"""Create a Magisk/KernelSU/APatch module zip from a directory.

Usage: make_zip.py <module_dir> <output_zip>

Keeps file modes, stores big binaries without recompression and marks the
shell scripts executable.
"""
import os
import sys
import zipfile

BIG_SUFFIXES = (".apk", ".so", ".zip", ".png", ".jpg", ".webp", ".ttf", ".otf")


def main() -> int:
    if len(sys.argv) != 3:
        print(__doc__.strip(), file=sys.stderr)
        return 2
    src, out = sys.argv[1], sys.argv[2]
    if not os.path.isdir(src):
        print(f"not a directory: {src}", file=sys.stderr)
        return 2

    out = os.path.abspath(out)
    os.makedirs(os.path.dirname(out), exist_ok=True)
    if os.path.exists(out):
        os.remove(out)

    count = 0
    with zipfile.ZipFile(out, "w", allowZip64=True) as zf:
        for root, dirs, files in os.walk(src):
            dirs.sort()
            for name in sorted(files):
                full = os.path.join(root, name)
                rel = os.path.relpath(full, src).replace(os.sep, "/")
                if rel.startswith(("out/", ".git/")) or rel.endswith(".pyc"):
                    continue
                mode = 0o755 if (name.endswith(".sh") or name == "update-binary") else 0o644
                if name == ".replace":
                    continue  # marker is created on device at install time
                lowered = name.lower()
                compress = (
                    zipfile.ZIP_STORED
                    if lowered.endswith(BIG_SUFFIXES)
                    else zipfile.ZIP_DEFLATED
                )
                info = zipfile.ZipInfo(rel)
                info.external_attr = (0o100000 | mode) << 16
                info.compress_type = compress
                with open(full, "rb") as fh:
                    zf.writestr(info, fh.read())
                count += 1

    print(f"wrote {out} ({count} files, {os.path.getsize(out) / 1024 / 1024:.1f} MiB)")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
