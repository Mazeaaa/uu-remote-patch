import os
import sys
import zipfile

root = r"C:\Users\FATE\Desktop\Project\UU远程"
stage = os.path.join(root, "work", "release", "v1.3.0", "pkg")
out = os.path.join(root, "0.UURemote完整补丁.zip")

files = [
    "1.UURemote_Android_4.49.0_spoof.apk",
    "2.UURemote_Setup_4.48.2.5754.exe",
    "3.UURemotePatch.exe",
    "4.点击执行.cmd",
    "5.patch-uu-remote-all.ps1",
    "v1.3.0_release_notes.txt",
    "酷安：i吃猫の鱼.txt",
]

if os.path.exists(out):
    os.remove(out)

with zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED, compresslevel=6) as z:
    for name in files:
        src = os.path.join(stage, name)
        if not os.path.exists(src):
            raise SystemExit("missing: " + src)
        zi = zipfile.ZipInfo.from_file(src, name)
        zi.compress_type = zipfile.ZIP_DEFLATED
        zi.external_attr = (0o644 << 16)
        with open(src, "rb") as f:
            z.writestr(zi, f.read())

print("zip bytes =", os.path.getsize(out))
with zipfile.ZipFile(out) as z:
    for i in z.infolist():
        print("%12d  utf8flag=%s  %s" % (i.file_size, bool(i.flag_bits & 0x800), i.filename))
