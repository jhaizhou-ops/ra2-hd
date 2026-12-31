"""Make RA2-HD.zip, the one file the game imports, from the HD art pack and
your own copy of Yuri's Revenge.

    python3 -m tools.hd_pack.make_import_zip <art pack .zip> <game folder> RA2-HD.zip

The art pack holds only art made for this project. The two files it needs that
come from the game are taken from your copy: the unit palette, and artmd.ini
with this project's `Picture=` lines added (artmd_additions.json).
"""

from __future__ import annotations

import hashlib
import json
import sys
import tempfile
import zipfile
from pathlib import Path

from tools.mix_reader import MixArchive, mix_id

GAME = "Yuri's Revenge"
MOD = "VERA HD"
KEEP = {".mix", ".mmx", ".yro", ".ini", ".map", ".mpr", ".yrm", ".opus", ".wav"}


def find(archive: Path, name: str, depth: int = 0) -> bytes | None:
    """`name` in the archive or in an archive inside it."""
    mix = MixArchive(archive)
    try:
        for entry in mix.entries:
            if entry.id == mix_id(name):
                return mix.read(entry)
        if depth == 1:
            return None
        with tempfile.TemporaryDirectory() as folder:
            for number, entry in enumerate(mix.entries):
                data = mix.read(entry)
                # A new-format archive: a zero word, then a small flags word.
                if len(data) < 100 or data[:2] != b"\0\0" or data[2] > 3 or data[3] != 0:
                    continue
                inner = Path(folder) / f"{number}.mix"
                inner.write_bytes(data)
                try:
                    found = find(inner, name, depth + 1)
                except (ValueError, IndexError, ArithmeticError):
                    continue
                if found is not None:
                    return found
    finally:
        mix.close()
    return None


def game_file(folder: Path, name: str) -> Path:
    for path in folder.iterdir():
        if path.name.lower() == name:
            return path
    raise SystemExit(f"{folder} has no {name}: choose the folder that holds ra2.mix and ra2md.mix")


def hd_art_ini(retail: bytes) -> bytes:
    additions = json.loads(Path(__file__).with_name("artmd_additions.json").read_text())
    if hashlib.sha256(retail).hexdigest() != additions["sha256"]:
        raise SystemExit("This copy's artmd.ini is not Yuri's Revenge 1.001's; use an unmodified game folder")
    lines = retail.decode("latin-1").splitlines()
    for at, new in reversed(additions["insert"]):
        lines[at:at] = new
    return "\n".join(lines).encode("latin-1")


def main() -> None:
    if len(sys.argv) != 4:
        raise SystemExit(__doc__)
    art, folder, out = Path(sys.argv[1]), Path(sys.argv[2]), Path(sys.argv[3])
    palette = find(game_file(folder, "ra2.mix"), "unittem.pal")
    ini = find(game_file(folder, "ra2md.mix"), "artmd.ini")
    if palette is None or ini is None:
        raise SystemExit("ra2.mix or ra2md.mix is damaged or not Yuri's Revenge's")
    part = out.with_name(out.name + ".part")
    with zipfile.ZipFile(part, "w", zipfile.ZIP_STORED, allowZip64=True) as made:
        made.writestr(f"{MOD}/artmd.ini", hd_art_ini(ini))
        made.writestr(f"{MOD}/hd_art/pack/reference.pal", palette)
        with zipfile.ZipFile(art) as pack:
            if f"{MOD}/mod.ini" not in pack.namelist():
                raise SystemExit(f"{art} is not the HD art pack")
            for entry in pack.infolist():
                if not entry.is_dir():
                    made.writestr(entry.filename, pack.read(entry))
        for path in sorted(folder.rglob("*")):
            if path.is_file() and path.suffix.lower() in KEEP:
                made.write(path, f"{GAME}/{path.relative_to(folder).as_posix()}")
    part.replace(out)
    print(f"{out}: {out.stat().st_size / 1e9:.2f} GB")


if __name__ == "__main__":
    main()
