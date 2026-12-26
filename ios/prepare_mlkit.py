"""Restore the three ML Kit bundles referenced by Runner.xcodeproj."""
import hashlib
from io import BytesIO
from pathlib import Path
from urllib.request import urlopen
from zipfile import ZipFile

BASE = "https://github.com/d-date/google-mlkit-swiftpm/releases/download/9.0.3"
BUNDLES = {
    "GoogleMVFaceDetectorResources": "a81acdd21b76228981f6332b0e7f2166e297528d756fb0099d98930d58eb51c3",
    "MLKitSegmentationCommonResources": "c6085cd1542270150f3181476a4c72904fd579c294fa543f365c7970fbc8e085",
    "MLKitSegmentationSelfieResources": "dcdc39b62b77979768e4b372c4966d67e5c2eeb7bd2324382e5f6ee79e520c57",
}


def prepare(destination):
    for name, expected in BUNDLES.items():
        print(f"Fetching {name}")
        with urlopen(f"{BASE}/{name}.bundle.zip", timeout=60) as response:
            data = response.read()
        if hashlib.sha256(data).hexdigest() != expected:
            raise ValueError(f"Unexpected SHA-256 for {name}")
        with ZipFile(BytesIO(data)) as archive:
            archive.extractall(destination)


if __name__ == "__main__":
    prepare(Path(__file__).resolve().parent / "mlkit_bundles")
