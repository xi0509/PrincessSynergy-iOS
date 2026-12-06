#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
把 build/www 与 build/SaveSeed 打成一个 game.zip（ZIP_STORED，不压缩）。

游戏资源本身就是 PNG / AAC，再压一遍几乎不省空间，只会白烧 CPU；
用 STORED 还能让 iOS 端解压更快。

用法：
    python scripts/make_zip.py --build build --out build/game.zip
"""

from __future__ import annotations

import argparse
import os
import sys
import time
import zipfile
from pathlib import Path


def iter_entries(root: Path, prefix: str):
    count = 0
    for current, dirs, files in os.walk(root):
        dirs.sort()
        for name in sorted(files):
            full = Path(current) / name
            rel = full.relative_to(root).as_posix()
            count += 1
            yield full, f"{prefix}/{rel}", count


def add_tree(archive: zipfile.ZipFile, root: Path, prefix: str, on_progress) -> int:
    total = sum(len(files) for _, _, files in os.walk(root))
    added = 0
    for current, dirs, files in os.walk(root):
        dirs.sort()
        for name in sorted(files):
            full = Path(current) / name
            rel = full.relative_to(root).as_posix()
            archive.write(full, f"{prefix}/{rel}", compress_type=zipfile.ZIP_STORED)
            added += 1
            if added % 256 == 0 or added == total:
                on_progress(added, total)
    return added


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--build", default="build", help="prepare_game.py 的输出目录")
    parser.add_argument("--out", default="", help="默认 <build>/game.zip")
    parser.add_argument("--no-save-seed", action="store_true", help="不打包 SaveSeed")
    args = parser.parse_args()

    build = Path(args.build).resolve()
    www = build / "www"
    seed = build / "SaveSeed"
    out = Path(args.out).resolve() if args.out else build / "game.zip"

    if not (www / "index.html").is_file():
        print(f"× {www} 下没有 index.html", file=sys.stderr)
        return 2

    if out.exists():
        out.unlink()

    started = time.time()
    with zipfile.ZipFile(out, "w", compression=zipfile.ZIP_STORED, allowZip64=True, strict_timestamps=False) as archive:
        last = [0.0]

        def progress(done: int, total: int) -> None:
            now = time.time()
            if now - last[0] > 2.0 or done == total:
                last[0] = now
                print(f"  [www] {done}/{total}", flush=True)

        count = add_tree(archive, www, "www", progress)
        if not args.no_save_seed and seed.is_dir():
            seeds = [p for p in seed.iterdir() if p.is_file()]
            for item in sorted(seeds):
                archive.write(item, f"SaveSeed/{item.name}", compress_type=zipfile.ZIP_STORED)
            print(f"  [SaveSeed] {len(seeds)} 个存档", flush=True)
            count += len(seeds)

    size = out.stat().st_size
    print(f"完成: {count} 个文件 → {out}  ({size / 1024 / 1024:.1f} MB, {time.time() - started:.1f}s)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
