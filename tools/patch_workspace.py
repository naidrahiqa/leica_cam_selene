#!/usr/bin/env python3
"""
patch_workspace.py - stop XiaomiCamera from dying when the external app dir is missing.

MASALAH
-------
`VideoLogLutWorkSpace.getWorkspaceDir()` returns null when
`Context.getExternalFilesDir()` returns null, and the camera app subscribes that
chain without an onError handler:

    Camera.onCreate -> registerProtocol -> Completable.subscribe
      -> VideoLogLutWorkSpace.<init>
        -> d.m.u.f.c.x.validWorkspaceDir()
          -> new java.io.File(null)  -> NullPointerException
      -> OnErrorNotImplementedException -> FATAL EXCEPTION -> app closed

`getExternalFilesDir()` legitimately returns null when the platform refuses to
create /storage/emulated/0/Android/data/<pkg> (observed on selene: the system
answers `IllegalStateException: Failed to prepare ...` from
StorageManagerService.mkdirs). The camera then cannot even reach its own startup
code - Photo, Night, every mode is dead, not just the VLOG LUT feature.

SOLUSI
------
Two patches, both at the place the bad value is produced, not at the call sites:

  1. VideoLogLutWorkSpace.getWorkspaceDir()
     external dir null -> fall back to internal filesDir + "/log_lut/".
     LUT files live in app-private storage, so nothing user-visible moves.

  2. d.m.u.f.c.x.validWorkspaceDir()
     `new File(dir)` is skipped when the dir string is null. Safety net for every
     WorkSpace subclass, so one null path can never kill the process again.

PAKAI
-----
    patch_workspace.py <direktori-smali-apktool> [--check]

    --check   verify only; NEVER write anything.
              Used to inspect the resulting APK. A verifier must not
              "repair" the file it is verifying.

exit 0 = success (2 patches present / already correct)
exit 1 = failure, with a clear reason. Never silently "succeeds".
"""

import re
import sys
from pathlib import Path

LUT_REL = Path(
    "smali_classes2/com/android/camera2/compat/theme/custom/mm/beauty/"
    "VideoLogLutWorkSpace.smali"
)
BASE_REL = Path("smali_classes4/d/m/u/f/c/x.smali")

LUT_CLASS = (
    "Lcom/android/camera2/compat/theme/custom/mm/beauty/VideoLogLutWorkSpace;"
)
BASE_CLASS = "Ld/m/u/f/c/x;"
LOG_E = (
    "invoke-static {v1, v2, v0}, Lcom/android/camera/log/Log;->e("
    "Ljava/lang/String;Ljava/lang/String;[Ljava/lang/Object;)V"
)
NULL_LOG = "getWorkspaceDir: getExternalFilesDir return null!"
GET_FILES_DIR = "invoke-virtual {v0}, Landroid/content/Context;->getFilesDir()Ljava/io/File;"
LUT_FIELD = f"iput-object v0, p0, {LUT_CLASS}->mLutRootDir:Ljava/lang/String;"
GET_DIR = f"invoke-virtual {{p0}}, {BASE_CLASS}->getWorkspaceDir()Ljava/lang/String;"
RESULT_V1 = "move-result-object v1"
NEW_FILE = "invoke-direct {v0, v1}, Ljava/io/File;-><init>(Ljava/lang/String;)V"
IF_NEZ_V1 = re.compile(r"^if-nez\s+v1\s*,\s*:\S+$")

GUARD_LABEL = "cond_selene_workspace_no_dir"

# getFilesDir() is the internal files dir of the app: always writable, no FUSE,
# no StorageManager round-trip. Same "/log_lut/" suffix the external path uses.
LUT_FALLBACK = [
    "    # selene: external app dir is gone, use internal storage instead",
    "    invoke-static {}, Lcom/android/camera/CameraAppImpl;->d()Landroid/content/Context;",
    "    move-result-object v0",
    f"    {GET_FILES_DIR}",
    "    move-result-object v0",
    "    new-instance v1, Ljava/lang/StringBuilder;",
    "    invoke-direct {v1}, Ljava/lang/StringBuilder;-><init>()V",
    "    invoke-virtual {v0}, Ljava/io/File;->getPath()Ljava/lang/String;",
    "    move-result-object v0",
    "    invoke-virtual {v1, v0}, Ljava/lang/StringBuilder;->append(Ljava/lang/String;)Ljava/lang/StringBuilder;",
    "    sget-object v0, Ljava/io/File;->separator:Ljava/lang/String;",
    "    invoke-virtual {v1, v0}, Ljava/lang/StringBuilder;->append(Ljava/lang/String;)Ljava/lang/StringBuilder;",
    '    const-string v0, "log_lut/"',
    "    invoke-virtual {v1, v0}, Ljava/lang/StringBuilder;->append(Ljava/lang/String;)Ljava/lang/StringBuilder;",
    "    invoke-virtual {v1}, Ljava/lang/StringBuilder;->toString()Ljava/lang/String;",
    "    move-result-object v0",
    f"    {LUT_FIELD}",
]

GUARD = [
    f"    if-nez v1, :{GUARD_LABEL}",
    "    return-void",
    f"    :{GUARD_LABEL}",
]


class PatchError(Exception):
    """A failure that must halt the process - never let it pass silently."""


def read(path):
    return path.read_text(encoding="utf-8").split("\n")


def write(path, lines):
    path.write_text("\n".join(lines), encoding="utf-8")


def find_method(lines, name):
    """Return the (start, end) line indices of method `name`'s body."""
    start = None
    for i, ln in enumerate(lines):
        if start is None:
            if re.match(rf"^\.method\b.*\b{re.escape(name)}\(", ln):
                start = i
            continue
        if ln.strip() == ".end method":
            return start, i
    if start is not None:
        raise PatchError(
            f"method '{name}' at line {start + 1} has no '.end method' - is the smali file corrupt?"
        )
    return None


def instructions(lines, start, end):
    """(index, text) for real instructions only: no directives, labels, blanks.

    Labels are dropped on purpose. baksmali/smali renames them on every
    decode/build round-trip (:cond_selene_workspace_no_dir becomes :cond_0), so a
    verifier that looks for a label name reports a false negative on a perfectly
    good APK. Instruction order is stable; label names are not.
    """
    out = []
    for i in range(start, end):
        s = lines[i].strip()
        if not s or s.startswith(".") or s.startswith(":"):
            continue
        out.append((i, s))
    return out


def locate(root, rel, name):
    """Find the smali file, falling back to a unique rglob hit."""
    target = root / rel
    if target.is_file():
        return target
    cands = [p for p in root.rglob(name) if p.is_file()]
    if len(cands) == 1:
        print(f"  [i] not at the standard path, but found: {cands[0].relative_to(root)}")
        return cands[0]
    if len(cands) > 1:
        print(f"  [!] more than one {name} exists:")
        for c in cands:
            print(f"        {c.relative_to(root)}")
        raise PatchError("pick the right one yourself")
    raise PatchError(f"{name} not found in {root} - this APK is probably not the XiaomiCamera we know")


# ── patch 1: external dir fallback ──────────────────────────────────────────

def lut_span(lines):
    span = find_method(lines, "getWorkspaceDir")
    if span is None:
        raise PatchError(
            "method 'getWorkspaceDir' NOT FOUND.\n"
            "    -> This APK may be a different version, or the class was renamed.\n"
            "    -> Do NOT assume the patch succeeded; stop here."
        )
    return span


def lut_is_patched(lines):
    start, end = lut_span(lines)
    seq = [s for _, s in instructions(lines, start, end)]
    if GET_FILES_DIR not in seq:
        return False
    if LUT_FIELD not in seq[seq.index(GET_FILES_DIR):]:
        raise PatchError(
            "getFilesDir() call is present but mLutRootDir is never written from it - "
            "half-applied patch? Stop and look at the file."
        )
    return True


def patch_lut(lines):
    start, end = lut_span(lines)
    if lut_is_patched(lines):
        return "already"

    log_at = None
    for i in range(start, end):
        if NULL_LOG in lines[i]:
            log_at = i
            break
    if log_at is None:
        raise PatchError(
            f"'{NULL_LOG}' not found in getWorkspaceDir (line {start + 1}).\n"
            "    -> The method shape changed. Refusing to guess where the null branch is."
        )

    # The fallback goes right after the Log.e(...) call of the null branch,
    # before the label that loads and returns mLutRootDir.
    call_at = None
    for i in range(log_at, end):
        if lines[i].strip() == LOG_E:
            call_at = i
            break
    if call_at is None:
        raise PatchError(
            f"Log.e call after '{NULL_LOG}' not in the expected shape (line {log_at + 1})."
        )

    lines[call_at + 1:call_at + 1] = [""] + LUT_FALLBACK
    return "patched"


# ── patch 2: null-safe validWorkspaceDir ────────────────────────────────────

def base_span(lines):
    span = find_method(lines, "validWorkspaceDir")
    if span is None:
        raise PatchError(
            "method 'validWorkspaceDir' NOT FOUND.\n"
            "    -> This APK may be a different version, or the class was renamed.\n"
            "    -> Do NOT assume the patch succeeded; stop here."
        )
    return span


def base_state(lines):
    """'patched', 'unpatched', or PatchError when the shape is unknown."""
    start, end = base_span(lines)
    seq = [s for _, s in instructions(lines, start, end)]
    if GET_DIR not in seq:
        raise PatchError(
            f"'{GET_DIR}' not found in validWorkspaceDir (line {start + 1}).\n"
            "    -> The method shape changed. Refusing to guess where the dir is loaded."
        )
    tail = seq[seq.index(GET_DIR) + 1:seq.index(GET_DIR) + 4]
    if tail[:3] and tail[0] != RESULT_V1:
        raise PatchError(f"expected '{RESULT_V1}' after getWorkspaceDir(), got '{tail[0]}'")
    if len(tail) >= 3 and IF_NEZ_V1.match(tail[1]) and tail[2] == "return-void":
        return "patched"
    if len(tail) >= 2 and tail[1] == NEW_FILE:
        return "unpatched"
    got = " | ".join(tail[:3])
    raise PatchError(f"unexpected instructions after getWorkspaceDir(): {got}")


def base_is_patched(lines):
    return base_state(lines) == "patched"


def patch_base(lines):
    state = base_state(lines)
    if state == "patched":
        return "already"
    start, end = base_span(lines)

    get_at = None
    for i in range(start, end):
        if lines[i].strip() == GET_DIR:
            get_at = i
            break

    result_at = None
    for i in range(get_at, end):
        if lines[i].strip() == RESULT_V1:
            result_at = i
            break
    if result_at is None:
        raise PatchError(f"no '{RESULT_V1}' after getWorkspaceDir() (line {get_at + 1}).")

    lines[result_at + 1:result_at + 1] = [""] + GUARD
    return "patched"


def main():
    check_only = "--check" in sys.argv[1:]
    args = [a for a in sys.argv[1:] if a != "--check"]
    if len(args) != 1:
        print(__doc__)
        return 2

    root = Path(args[0])
    if not root.is_dir():
        print(f"  [X] {root} is not a directory")
        return 1

    try:
        lut_path = locate(root, LUT_REL, "VideoLogLutWorkSpace.smali")
        base_path = locate(root, BASE_REL, "x.smali")
    except PatchError as e:
        print(f"  [X] {e}")
        return 1

    print(f"  target : {lut_path.relative_to(root)}")
    print(f"         : {base_path.relative_to(root)}")
    print(f"  mode   : {'CHECK (read-only)' if check_only else 'PATCH'}")
    print()

    jobs = [
        ("getWorkspaceDir (external dir fallback)", lut_path, patch_lut, lut_is_patched),
        ("validWorkspaceDir (null guard)", base_path, patch_base, base_is_patched),
    ]

    results = {}
    if not check_only:
        for label, path, patch, _ in jobs:
            lines = read(path)
            try:
                results[label] = (path, lines, patch(lines))
            except PatchError as e:
                print(f"  [X] {label}: {e}")
                print()
                print("  [X] PATCH FAILED - nothing written, the APK will not be built.")
                return 1

    problems = []
    for label, path, _, is_patched in jobs:
        lines = results[label][1] if label in results else read(path)
        try:
            ok = is_patched(lines)
        except PatchError as e:
            problems.append(f"{label}: {e}")
            continue
        if not ok:
            problems.append(f"{label}: patch not present")

    if problems:
        for p in problems:
            print(f"    [X] {p}")
        print()
        if check_only:
            print("  [X] FAILED - the patch is NOT complete in this APK.")
        else:
            print("  [X] VERIFICATION FAILED - nothing written.")
        return 1

    if check_only:
        for label, _, _, _ in jobs:
            print(f"    [OK] {label}")
        print()
        print("  [OK] all patches are present.")
        return 0

    print("  result:")
    for label, (path, lines, state) in results.items():
        mark = "=" if state == "already" else "+"
        print(f"    {mark} {label:44s} {state}")
        if state == "patched":
            write(path, lines)

    print()
    print("  verification:")
    for label, _, _, _ in jobs:
        print(f"    [OK] {label}")
    print()
    if all(state == "already" for _, _, state in results.values()):
        print("  [i] already correct, nothing changed (idempotent).")
    else:
        print("  [OK] written.")
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except PatchError as e:
        print(f"\n  [X] {e}")
        sys.exit(1)
