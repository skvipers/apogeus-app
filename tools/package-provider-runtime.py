"""Build a private stdlib-only CPython runtime for the Windows executor."""
import shutil
import sys
import zipfile
from pathlib import Path

core, target = map(Path, sys.argv[1:])
root = Path(sys.base_prefix)
version = f"python{sys.version_info.major}{sys.version_info.minor}"
target.mkdir(parents=True)
for pattern in ("python.exe", "python*.dll", "vcruntime*.dll", "LICENSE.txt"):
    for file in root.glob(pattern):
        shutil.copy2(file, target)
shutil.copytree(root / "DLLs", target / "DLLs")
with zipfile.ZipFile(target / f"{version}.zip", "w", zipfile.ZIP_DEFLATED) as archive:
    for source in (root / "Lib").rglob("*.py"):
        name = source.relative_to(root / "Lib")
        if not {"test", "tests", "site-packages", "idlelib", "tkinter"} & set(name.parts):
            archive.write(source, name)
    for source in (core / "apogeus").rglob("*.py"):
        archive.write(source, source.relative_to(core))
(target / f"{version}._pth").write_text(f".\nDLLs\n{version}.zip\n", encoding="ascii")
shutil.copy2(core / "tools/desktop_models.py", target)
