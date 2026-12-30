# Vector Space: seed the shared CAM machine definitions into each user's FreeCAD
# CamAssets/Machines folder. FreeCAD's Job machine picker only lists that folder.
#
# Rules (so users keep control of their own files):
#   - a new machine is copied only if the user has no file of that name
#   - each machine is seeded at most once (recorded in .vs_seeded together with
#     the sha256 of the copy we placed), so a machine the user deleted is not
#     brought back
#   - a previously seeded machine is refreshed when the shared file changes,
#     but ONLY if the user's copy still matches the hash we recorded (i.e. the
#     user never edited it); custom or edited files are never touched
#   - never raise (a failure here must not stop FreeCAD starting)
#
# Installed by ansible: playbooks/freecad_install.yml, tag freecad_machines.
import hashlib
import os
import shutil

import FreeCAD

# Hashes of the first seed release, shipped before .vs_seeded recorded hashes.
# A legacy bare-name entry whose file matches one of these was not edited by
# the user, so it is safe to refresh.
LEGACY_SEED_HASHES = {
    "AXYZ.fcm": {"57b5bc58af2701f3e322b07470a6bc71a9b9308c53c0c8b13debbc224e6e71bb"},
    "EZTrak.fcm": {"0773db20cfe5cfaf62a06c52ea0321bbe3a818dbd57098820b2741cc0872b968"},
    "PCNC440.fcm": {"c3f521b3786a55fb0483506e91159c511fbd2e1a0bcfd2c21af22787d16e807a"},
    "Phoenix_Router.fcm": {"1c206889b9d097cf9eeedce7bba02c7e58d0e34fceb28d2ba680fa6004257028"},
}


def _sha256(path):
    h = hashlib.sha256()
    with open(path, "rb") as fh:
        for chunk in iter(lambda: fh.read(65536), b""):
            h.update(chunk)
    return h.hexdigest()


try:
    src = os.path.join(FreeCAD.getHomePath(), "Mod", "VS_Machines", "machines")
    dst = os.path.join(FreeCAD.getUserAppDataDir(), "CamAssets", "Machines")
    if os.path.isdir(src):
        os.makedirs(dst, exist_ok=True)
        seen_file = os.path.join(dst, ".vs_seeded")
        recorded = {}  # name -> sha256 of the copy we seeded ("" for legacy entries)
        if os.path.exists(seen_file):
            with open(seen_file) as fh:
                for line in fh:
                    line = line.strip()
                    if not line:
                        continue
                    parts = line.split(None, 1)
                    recorded[parts[0]] = parts[1] if len(parts) > 1 else ""
        before = dict(recorded)
        for name in sorted(os.listdir(src)):
            if not name.endswith(".fcm"):
                continue
            source = os.path.join(src, name)
            target = os.path.join(dst, name)
            new_hash = _sha256(source)
            if name not in recorded:
                if not os.path.exists(target):
                    shutil.copy2(source, target)
                    recorded[name] = new_hash
                continue
            if not os.path.exists(target):
                continue  # user removed it: never bring it back
            try:
                cur_hash = _sha256(target)
            except OSError:
                continue
            if cur_hash == new_hash:
                recorded[name] = new_hash
            elif cur_hash == recorded[name] or cur_hash in LEGACY_SEED_HASHES.get(name, ()):
                # untouched copy of an older seed: refresh it
                shutil.copy2(source, target)
                recorded[name] = new_hash
        if recorded != before:
            with open(seen_file, "w") as fh:
                fh.write("".join("%s %s\n" % (n, h) if h else "%s\n" % n
                                 for n, h in sorted(recorded.items())))
except Exception as exc:
    FreeCAD.Console.PrintWarning("VS_Machines seeding skipped: %s\n" % exc)
