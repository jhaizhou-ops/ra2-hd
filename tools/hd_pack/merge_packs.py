"""把「美术资源包」和「游戏资源包」合成游戏能直接导入的一个包（红警2、仙剑98 用）。
用法：python3 merge_packs.py <美术资源包.zip> <游戏资源包.zip> <合好的文件>
  红警2 合成 RA2-HD.zip；仙剑98 合成 仙剑98高清资源包.pal98pak
"""
import json, os, sys, zipfile


def main():
    if len(sys.argv) != 4:
        sys.exit(__doc__)
    packs, out = sys.argv[1:3], sys.argv[3]
    zips = [zipfile.ZipFile(p) for p in packs]
    names = [n for z in zips for n in z.namelist()]
    if len(names) != len(set(names)):
        sys.exit("两个包里有同名文件：是不是把同一个包选了两次？")
    pal = "hd2d_pack/manifest.json" in names
    if pal and not any(n.startswith("game/") for n in names):
        sys.exit("缺游戏资源包")
    if not pal and not (any(n.startswith("VERA HD/hd_art/pack/terrain/") for n in names)
                        and any(n.lower().endswith("/ra2md.mix") for n in names)):
        sys.exit("这两个包配不成一套")
    part = out + ".part"
    with zipfile.ZipFile(part, "w", allowZip64=True) as w:
        if pal:
            z = next(z for z in zips if "hd2d_pack/manifest.json" in z.namelist())
            version = json.loads(z.read("hd2d_pack/manifest.json"))["version"]
            w.writestr("pal98pak.json", json.dumps({"format": 1, "version": version}))
        for z in zips:
            for i in z.infolist():
                t = zipfile.ZipInfo(i.filename, i.date_time)
                t.compress_type, t.external_attr, t.create_system = i.compress_type, i.external_attr, i.create_system
                w.writestr(t, z.read(i))
    os.replace(part, out)
    print(f"合好了：{out}（{os.path.getsize(out) / 1e9:.2f} GB，{len(names)} 个文件）")


main()
