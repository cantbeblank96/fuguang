"""Stage only the Windows modules used by the offline vision worker."""
from pathlib import Path
import shutil
import sys

PACKAGES = {
    "absl", "certifi", "cv2", "flatbuffers", "mediapipe", "numpy", "numpy.libs"
}
METADATA = {
    "absl_py", "certifi", "opencv_python_headless", "flatbuffers", "mediapipe", "numpy"
}


def include(relative):
    parts = relative.parts
    if any(part in {"__pycache__", "tests", "test"} for part in parts):
        return False
    if relative.suffix in {".pyc", ".pyi", ".whl", ".pdb", ".lib", ".exp"}:
        return False
    if parts[0] != "packages":
        # Keep CPython's stdlib, TLS and binary runtime. The worker doesn't
        # use the GUI launcher, database bindings or the installer catalog.
        return len(parts) == 1 and relative.name not in {
            "pythonw.exe", "python.cat", "_sqlite3.pyd", "sqlite3.dll"
        }
    package = parts[1]
    if package.endswith(".dist-info"):
        return package.split("-")[0] in METADATA
    if package not in PACKAGES:
        return False
    if package == "cv2":
        # Both DSHOW and MSMF capture are built into cv2.pyd.
        if relative.name.startswith("opencv_videoio_ffmpeg") or relative.suffix == ".xml":
            return False
    if package == "mediapipe":
        if relative.name in {"drawing_styles.py", "drawing_utils.py", "dxcompiler.dll"}:
            return False
    if package == "numpy" and parts[2] in {"_pyinstaller", "f2py", "distutils", "doc"}:
        return False
    return True


def stage(source, target):
    if source == target or source in target.parents:
        raise ValueError("Vision staging must be separate from the dependency cache")
    target.mkdir(exist_ok=True, parents=True)
    for path in source.rglob("*"):
        if not path.is_file():
            continue
        rel = path.relative_to(source)
        if not include(rel):
            continue
        out = target / rel
        out.parent.mkdir(exist_ok=True, parents=True)
        if rel.as_posix() == "packages/mediapipe/tasks/python/vision/__init__.py":
            # The wheel eagerly imports its optional matplotlib helpers.
            # Alter only the staged copy. Keep the original copyright notice.
            lines = path.read_text(encoding="utf-8").splitlines(keepends=True)
            lines = [line for line in lines if "drawing_styles" not in line and "drawing_utils" not in line]
            out.write_text("# Modified by Fuguang to omit optional plotting helpers.\n" + "".join(lines),
                           encoding="utf-8")
        else:
            shutil.copy2(path, out)


if __name__ == "__main__":
    stage(Path(sys.argv[1]).resolve(), Path(sys.argv[2]).resolve())
