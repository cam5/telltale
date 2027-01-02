"""Which files each arm may see. Everything else in a bundle directory is withheld."""
from pathlib import Path
import shutil

# (required, optional) per arm. The prompt is identical across arms and names no file.
ARMS = {
    "A": (["video.mp4"], []),
    "B": (["video.mp4", "ledger.jsonl", "transcript.json"], ["overlay.ass", "manifest.json", "README.md"]),
    "C": (["ledger.jsonl", "transcript.json"], ["overlay.ass", "manifest.json", "README.md"]),
}
ARM_NAMES = {"A": "video only", "B": "full bundle", "C": "bundle without video"}


def stage(bundle: Path, arm: str, dest: Path, extra_files: list[str]) -> list[str]:
    """Copy only this arm's files (plus the case's extra files, e.g. the app's server log,
    which every arm gets) into dest. Returns the file names staged."""
    required, optional = ARMS[arm]
    staged = []
    for name in required + extra_files:
        src = bundle / name
        if not src.is_file():
            raise FileNotFoundError(f"{bundle}: arm {arm} needs {name}")
        shutil.copy2(src, dest / name)
        staged.append(name)
    for name in optional:
        src = bundle / name
        if src.is_file():
            shutil.copy2(src, dest / name)
            staged.append(name)
    return sorted(staged)
