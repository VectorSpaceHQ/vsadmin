# Vector Space: seed the shared CAM machine definitions into each user's FreeCAD
# CamAssets/Machines folder. FreeCAD's Job machine picker only lists that folder.
#
# Rules (so users keep control of their own files):
#   - copy a machine only if the user has no file of that name
#   - copy each machine at most once (names are recorded in .vs_seeded), so a
#     machine the user deleted is not brought back
#   - never overwrite; never raise (a failure here must not stop FreeCAD starting)
#
# Installed by ansible: playbooks/freecad_install.yml, tag freecad_machines.
import os
import shutil

import FreeCAD

try:
    src = os.path.join(FreeCAD.getHomePath(), "Mod", "VS_Machines", "machines")
    dst = os.path.join(FreeCAD.getUserAppDataDir(), "CamAssets", "Machines")
    if os.path.isdir(src):
        os.makedirs(dst, exist_ok=True)
        seen_file = os.path.join(dst, ".vs_seeded")
        done = set()
        if os.path.exists(seen_file):
            with open(seen_file) as fh:
                done = set(line.strip() for line in fh if line.strip())
        before = set(done)
        for name in sorted(os.listdir(src)):
            target = os.path.join(dst, name)
            if name.endswith(".fcm") and name not in done and not os.path.exists(target):
                shutil.copy2(os.path.join(src, name), target)
                done.add(name)
        if done != before:
            with open(seen_file, "w") as fh:
                fh.write("\n".join(sorted(done)) + "\n")
except Exception as exc:
    FreeCAD.Console.PrintWarning("VS_Machines seeding skipped: %s\n" % exc)
