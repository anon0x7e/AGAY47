"""Build a ViceHook Lua install ZIP with the approved demo audio."""
import argparse
import hashlib
import re
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
MOD = ROOT / "scripts" / "AGAY47"

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--without-audio", action="store_true",
                        help="Omit the approved shot.wav.")
    parser.add_argument("--out", type=Path, default=ROOT / "dist",
                        help="Output directory")
    args = parser.parse_args()
    version = re.search(r"^version\s*=\s*([0-9.]+)\s*$",
                        (MOD / "manifest.ini").read_text(), re.MULTILINE).group(1)
    files = [MOD / "main.lua", MOD / "manifest.ini"]
    if not args.without_audio:
        sound = MOD / "shot.wav"
        if not sound.is_file():
            parser.error("shot.wav is missing")
        files.append(sound)
    args.out.mkdir(parents=True, exist_ok=True)
    dest = args.out / f"AGAY47-v{version}.zip"
    with zipfile.ZipFile(dest, "w", compression=zipfile.ZIP_DEFLATED) as z:
        for f in files:
            z.write(f, f.relative_to(ROOT).as_posix())
    with zipfile.ZipFile(dest) as z:
        assert z.testzip() is None
        assert set(z.namelist()) == {f.relative_to(ROOT).as_posix() for f in files}
    checksum = hashlib.sha256(dest.read_bytes()).hexdigest()
    dest.with_suffix(".zip.sha256").write_text(f"{checksum}  {dest.name}\n")
    print(f"{dest}: {checksum}")

if __name__ == "__main__":
    main()
