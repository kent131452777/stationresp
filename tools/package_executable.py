"""Package a built executable; Unix tar archives preserve executable permissions."""
import json
from pathlib import Path
import sys
import tarfile
import zipfile

folder = Path(sys.argv[1]).resolve()
info = json.loads((folder / "build-info.json").read_text(encoding="utf-8"))
files = [info["executable"], "build-info.json", "LICENSES.txt", "README.md"]
suffix = ".zip" if info["platform"] == "windows" else ".tar.gz"
archive = folder.parent / (info["name"] + suffix)
if archive.exists():
    raise ValueError(f"Archive already exists: {archive}")
if suffix == ".zip":
    with zipfile.ZipFile(archive, "x", compression=zipfile.ZIP_DEFLATED, compresslevel=9) as target:
        for name in files:
            target.write(folder / name, name)
else:
    with tarfile.open(archive, "x:gz") as target:
        for name in files:
            target.add(folder / name, arcname=name, recursive=False)
print(archive)
