"""Build the one resource pack RA2-HD.zip (src/util/resource_pack.rs, Android
AssetImportJob): `Yuri's Revenge/` (the game folder) and `VERA HD/` (the HD mod).

A file that deflate barely shrinks (WebP pictures, Opus, AV1 movie archives) is
stored; everything else is deflated at level 9. Judged on the file's first
4 MiB: stored when deflate keeps more than 97% of it. Written to a seekable
file, so no entry carries a data descriptor (Android's ZipInputStream cannot
read a stored entry that has one); zip64 where the sizes need it. Writes
OUT.part and renames it when it is complete and reads back.

Usage: python3 tools/hd_pack/make_pack.py GAME_DIR HD_DIR OUT.zip
"""

from __future__ import annotations

import os
import sys
import zipfile
import zlib

SAMPLE = 4 << 20
KEEP_RATIO = 0.97
GAME = "Yuri's Revenge"
HD = "VERA HD"


def compresses(path: str) -> bool:
    with open(path, "rb") as f:
        head = f.read(SAMPLE)
    if not head:
        return False
    return len(zlib.compress(head, 6)) < KEEP_RATIO * len(head)


def entries(root: str, top: str):
    for dirpath, dirs, files in os.walk(root, followlinks=True):
        dirs.sort()
        for name in sorted(files):
            if name == ".DS_Store" or name.endswith(".part"):
                continue
            path = os.path.join(dirpath, name)
            rel = os.path.relpath(path, root).replace(os.sep, "/")
            yield path, f"{top}/{rel}"


def main() -> int:
    game, hd, out = sys.argv[1:4]
    part = out + ".part"
    stats = {"stored": 0, "deflated": 0, "files": 0}
    with zipfile.ZipFile(part, "w", allowZip64=True) as z:
        # The game first: the Android importer tells a pack by its entries.
        for root, top in ((game, GAME), (hd, HD)):
            for path, arc in entries(root, top):
                if compresses(path):
                    z.write(path, arc, zipfile.ZIP_DEFLATED, compresslevel=9)
                    stats["deflated"] += 1
                else:
                    z.write(path, arc, zipfile.ZIP_STORED)
                    stats["stored"] += 1
                stats["files"] += 1
                if stats["files"] % 2000 == 0:
                    print(stats["files"], flush=True)
    with zipfile.ZipFile(part) as z:
        infos = z.infolist()
        bad = [i.filename for i in infos if i.flag_bits & 0x08]
        if bad:
            raise SystemExit(f"entries with a data descriptor: {bad[:5]}")
        if z.testzip() is not None:
            raise SystemExit("a CRC does not match")
        unpacked = sum(i.file_size for i in infos)
    os.replace(part, out)
    print(
        f"{out}: {stats['files']} files ({stats['deflated']} deflated, {stats['stored']} stored), "
        f"{os.path.getsize(out):,} bytes, {unpacked:,} unpacked"
    )
    return 0


if __name__ == "__main__":
    sys.exit(main())
