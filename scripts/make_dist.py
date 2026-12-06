# -*- coding: utf-8 -*-
"""
make_dist.py —— 出「可上传 GitHub、交给 CI 编译」的源码包。

Windows 上没法编译 ipa（需要 macOS + Xcode + iOS SDK），所以本地能出的最后一步是：
    dist/PrincessSynergy-src.zip   ← 拖进 GitHub 仓库，Actions 里点一下就跑出 ipa
    dist/SHA256SUMS.txt            ← 校验和
    build/game.zip                 ← 1.8 GB 游戏数据包（已单独产出，不重复打包）

用法:
    python scripts/make_dist.py                # 默认输出到 dist/
    python scripts/make_dist.py --out D:\\x    # 指定输出目录
"""
from __future__ import annotations

import argparse
import hashlib
import io
import os
import sys
import time
import zipfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

# 不进源码包的东西
EXCLUDE_DIRS = {
    ".git", "build", "GameData", "__pycache__", "dist",
    "PrincessSynergy.xcodeproj", "DerivedData", "xcuserdata",
}
EXCLUDE_FILES = {".DS_Store", "Thumbs.db"}
EXCLUDE_EXT = {".pyc", ".pyo", ".ipa", ".xcarchive"}


def sha256_of(path: str, chunk: int = 1 << 20) -> str:
    h = hashlib.sha256()
    with open(path, "rb") as f:
        while True:
            b = f.read(chunk)
            if not b:
                break
            h.update(b)
    return h.hexdigest()


def collect(root: str):
    out = []
    for dirpath, dirnames, filenames in os.walk(root):
        dirnames[:] = sorted(d for d in dirnames if d not in EXCLUDE_DIRS)
        for name in sorted(filenames):
            if name in EXCLUDE_FILES:
                continue
            if os.path.splitext(name)[1].lower() in EXCLUDE_EXT:
                continue
            full = os.path.join(dirpath, name)
            rel = os.path.relpath(full, root).replace(os.sep, "/")
            out.append((full, rel))
    return out


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--out", default=os.path.join(ROOT, "dist"))
    ap.add_argument("--name", default="PrincessSynergy-src")
    args = ap.parse_args()

    os.makedirs(args.out, exist_ok=True)
    files = collect(ROOT)
    if not files:
        print("没有可打包的文件？", file=sys.stderr)
        return 1

    zip_path = os.path.join(args.out, args.name + ".zip")
    if os.path.exists(zip_path):
        os.remove(zip_path)

    t0 = time.time()
    total = 0
    with zipfile.ZipFile(zip_path, "w", zipfile.ZIP_DEFLATED, allowZip64=True, compresslevel=9) as zf:
        for full, rel in files:
            zf.write(full, rel)
            total += os.path.getsize(full)
    cost = time.time() - t0

    size = os.path.getsize(zip_path)
    digest = sha256_of(zip_path)

    # 校验和文件（注释用 ASCII，避免 sha256sum -c 在不同 locale 下出问题）
    sums = os.path.join(args.out, "SHA256SUMS.txt")
    lines = []
    lines.append("# source bundle (upload to GitHub, CI builds the ipa)")
    lines.append("%s  %s" % (digest, os.path.basename(zip_path)))
    game_zip = os.path.join(ROOT, "build", "game.zip")
    if os.path.exists(game_zip):
        lines.append("# game data pack, 1.8 GB, transfer separately")
        lines.append("%s  build/game.zip" % sha256_of(game_zip))
    with io.open(sums, "w", encoding="utf-8", newline="\n") as f:
        f.write("\n".join(lines) + "\n")

    print("文件数   %d" % len(files))
    print("原始大小 %.2f MB" % (total / 1048576))
    print("压缩后   %.2f MB  (%d 字节)" % (size / 1048576, size))
    print("压缩率   %.1f%%   耗时 %.1fs" % (size * 100.0 / max(total, 1), cost))
    print("输出     %s" % zip_path)
    print("sha256   %s" % digest)
    print("校验和   %s" % sums)
    return 0


if __name__ == "__main__":
    sys.exit(main())
