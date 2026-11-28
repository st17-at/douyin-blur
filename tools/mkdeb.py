#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
mkdeb.py —— 不依赖 dpkg-deb / ar / tar 的 .deb 打包器（纯 Python 标准库）。

用法:
  python3 tools/mkdeb.py build DouyinBlur.dylib --out dist --version 1.0.0 [--rootless]
  python3 tools/mkdeb.py list dist/com.yg.douyinblur_1.0.0_iphoneos-arm64.deb
"""

import argparse
import gzip
import hashlib
import io
import os
import sys
import tarfile
import time

ARCH = "iphoneos-arm64"
ROOTLESS_PREFIX = "var/jb"


# ---------------------------------------------------------------- ar (deb 外壳)

def _ar_header(name: str, size: int, mtime: int, mode: int) -> bytes:
    if len(name) > 16:
        raise ValueError("ar 成员名过长: %s" % name)
    return (
        name.ljust(16).encode()
        + str(mtime).ljust(12).encode()
        + "0".ljust(6).encode()
        + "0".ljust(6).encode()
        + oct(mode)[2:].ljust(8).encode()
        + str(size).ljust(10).encode()
        + b"`\n"
    )


def build_ar(members) -> bytes:
    """members: [(name, bytes, mode)]"""
    out = bytearray(b"!<arch>\n")
    for name, data, mode in members:
        out += _ar_header(name, len(data), 0, mode)
        out += data
        if len(data) % 2:
            out += b"\n"
    return bytes(out)


# ---------------------------------------------------------------- tar.gz 组装

def _tar_gz(entries) -> bytes:
    """entries: [(tar_name, bytes_or_None, mode)]，None 表示目录"""
    raw = io.BytesIO()
    with tarfile.open(fileobj=raw, mode="w", format=tarfile.GNU_FORMAT) as tar:
        for name, data, mode in entries:
            info = tarfile.TarInfo(name)
            info.mtime = 0
            info.uid = 0
            info.gid = 0
            info.uname = "root"
            info.gname = "root"
            if data is None:
                info.type = tarfile.DIRTYPE
                info.mode = mode
                tar.addfile(info)
            else:
                info.type = tarfile.REGTYPE
                info.mode = mode
                info.size = len(data)
                tar.addfile(info, io.BytesIO(data))

    packed = io.BytesIO()
    with gzip.GzipFile(filename="", mode="wb", fileobj=packed, mtime=0, compresslevel=9) as gz:
        gz.write(raw.getvalue())
    return packed.getvalue()


def _control_md5sums(files) -> str:
    return "".join("%s  %s\n" % (hashlib.md5(data).hexdigest(), name)
                   for name, data in files)


# ---------------------------------------------------------------- 打包

def build(dylib_path, out_dir, version, rootless=False, maintainer="YG"):
    dylib = open(dylib_path, "rb").read()
    dylib_name = "DouyinBlur.dylib"
    plist_name = "DouyinBlur.plist"

    filter_plist = b'{ Filter = { Bundles = ( "com.ss.iphone.ugc.Aweme" ); }; }\n'

    if rootless:
        base = "./%s/usr/lib/TweakInject" % ROOTLESS_PREFIX
    else:
        base = "./usr/lib/TweakInject"

    control_text = (
        "Package: com.yg.douyinblur\n"
        "Name: DouyinBlur\n"
        "Version: %s\n"
        "Architecture: %s\n"
        "Description: 抖音后台模糊 —— 切后台自动高斯打码，强度 0-40 可调，"
        "开关与滑杆直接出现在抖音设置页底部。\n"
        "Maintainer: %s\n"
        "Author: %s\n"
        "Section: Tweaks\n"
        "Depends: mobilesubstrate\n"
        "Installed-Size: %d\n"
    ) % (version, ARCH, maintainer, maintainer, max(1, len(dylib) // 1024))

    postinst = (
        "#!/bin/sh\n"
        "killall -9 Aweme 2>/dev/null || true\n"
        "exit 0\n"
    )
    postrm = (
        "#!/bin/sh\n"
        "killall -9 Aweme 2>/dev/null || true\n"
        "exit 0\n"
    )

    control_files = [
        ("control", control_text.encode()),
        ("postinst", postinst.encode()),
        ("postrm", postrm.encode()),
    ]
    md5_doc = _control_md5sums([(n, d) for n, d in control_files]).encode()
    control_files.append(("md5sums", md5_doc))

    control_tar = _tar_gz(
        [("./", None, 0o755)]
        + [("./" + n, d, 0o755 if n in ("postinst", "postrm") else 0o644)
           for n, d in control_files]
    )

    data_entries = [
        ("./", None, 0o755),
        ("./usr/", None, 0o755),
        ("./usr/lib/", None, 0o755),
    ]
    if rootless:
        data_entries += [
            ("./%s/" % ROOTLESS_PREFIX, None, 0o755),
            ("./%s/usr/" % ROOTLESS_PREFIX, None, 0o755),
            ("./%s/usr/lib/" % ROOTLESS_PREFIX, None, 0o755),
        ]
    data_entries += [
        (base + "/", None, 0o755),
        ("%s/%s" % (base, dylib_name), dylib, 0o644),
        ("%s/%s" % (base, plist_name), filter_plist, 0o644),
    ]
    data_tar = _tar_gz(data_entries)

    deb = build_ar([
        ("debian-binary", b"2.0\n", 0o644),
        ("control.tar.gz", control_tar, 0o644),
        ("data.tar.gz", data_tar, 0o644),
    ])

    os.makedirs(out_dir, exist_ok=True)
    deb_path = os.path.join(
        out_dir, "com.yg.douyinblur_%s_%s.deb" % (version, ARCH))
    with open(deb_path, "wb") as fh:
        fh.write(deb)
    return deb_path, dylib, data_tar


# ---------------------------------------------------------------- 自检

def list_deb(path):
    blob = open(path, "rb").read()
    if not blob.startswith(b"!<arch>\n"):
        print("不是 ar 归档")
        return 1
    pos = 8
    members = []
    while pos + 60 <= len(blob):
        hdr = blob[pos:pos + 60]
        name = hdr[0:16].decode(errors="replace").strip().rstrip("/")
        size = int(hdr[48:58].decode().strip())
        data = blob[pos + 60:pos + 60 + size]
        members.append((name, data))
        pos += 60 + size + (size % 2)
    print("deb: %s  (%d 字节)" % (path, len(blob)))
    for name, data in members:
        print("  · %-16s %8d 字节" % (name, len(data)))
    for name, data in members:
        if name.startswith("control.") or name.startswith("data."):
            print("\n[%s]" % name)
            with tarfile.open(fileobj=io.BytesIO(data), mode="r:gz") as tar:
                for m in tar.getmembers():
                    kind = "dir " if m.isdir() else "file"
                    print("  %s %-70s %6d  %o" % (kind, m.name, m.size, m.mode))
    return 0


def main():
    ap = argparse.ArgumentParser()
    sub = ap.add_subparsers(dest="cmd", required=True)

    b = sub.add_parser("build")
    b.add_argument("dylib")
    b.add_argument("--out", default="dist")
    b.add_argument("--version", default="1.0.0")
    b.add_argument("--rootless", action="store_true")
    b.add_argument("--maintainer", default="YG")

    l = sub.add_parser("list")
    l.add_argument("deb")

    args = ap.parse_args()
    if args.cmd == "build":
        path, dylib, _ = build(args.dylib, args.out, args.version,
                               rootless=args.rootless, maintainer=args.maintainer)
        print("打包完成: %s" % path)
        print("  dylib %d 字节, sha256 %s" % (len(dylib), hashlib.sha256(dylib).hexdigest()[:16]))
        return list_deb(path)
    return list_deb(args.deb)


if __name__ == "__main__":
    sys.exit(main())
