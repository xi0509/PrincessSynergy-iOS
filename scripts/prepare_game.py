#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
prepare_game.py — RPG Maker MV 游戏 → iOS / Safari 可直接运行的静态站点

做的事情：
  1. `.rpgmvp` 图片解密成 `.png`（去掉运行时 Decrypter 开销）
  2. `.rpgmvo` 音频解密后转码成 AAC `.m4a`
     —— iOS 的 WebAudio 不支持 Ogg Vorbis，而 RPG Maker MV 在移动端
        会把音频请求改写成 `.m4a`，加密包里没有 `.m4a` 就必然静音。
  3. 改写 data/System.json：hasEncryptedImages / hasEncryptedAudio → false
  4. 改写 index.html：加 viewport / 注入 ios_shim.css + ios_shim.js
  5. 拷出 www/save/*.rpgsave 到 SaveSeed/（首次启动导入到 App 存档目录）

用法（在 Windows / macOS / Linux 都可以跑）：
  python prepare_game.py --src "D:\\ddw\\1\\4\\プリンセスシナジー\\www" \
                         --out "D:\\deepseek\\工作区\\PrincessSynergy-iOS\\build" \
                         --ffmpeg "D:\\deepseek\\工作区\\_tools\\ffmpeg\\bin\\ffmpeg.exe" \
                         --jobs 8 --zip

参数：
  --src      原版 www 目录（含 index.html / data/ / img/ / audio/）
  --out      输出目录，会生成 out/www 与 out/SaveSeed
  --ffmpeg   ffmpeg 可执行文件路径（只做音频时需要）
  --jobs     并发数，默认 CPU 核数
  --zip      额外把 out/www 打包成 out/game.zip（store 模式，不二次压缩）
  --skip-audio   只解密图片（调试用）
  --skip-images  只处理音频（调试用）
  --limit N  只处理前 N 个加密文件（调试用）
"""

from __future__ import annotations

import argparse
import concurrent.futures as futures
import json
import os
import shutil
import subprocess
import sys
import time
import zipfile
from dataclasses import dataclass, field

SIGNATURE = bytes.fromhex("5250474d56000000")   # "RPGMV\0\0\0"
VERSION = "000301"
HEADER_LEN = 16

# 每个音频目录的目标码率（AAC, CBR）
BITRATE = {
    "bgm": "160k",
    "bgs": "128k",
    "me": "128k",
    "se": "128k",
    "voice": "96k",
}

SKIP_DIRS = {".git", "__MACOSX"}


# --------------------------------------------------------------------------- #
# 解密
# --------------------------------------------------------------------------- #
def read_key(system_json: str) -> bytes:
    with open(system_json, "rb") as f:
        data = json.load(f)
    key_hex = data["encryptionKey"]
    if not key_hex:
        raise SystemExit("System.json 里没有 encryptionKey，这份 www 是未加密的？")
    return bytes.fromhex(key_hex)


def decrypt_bytes(raw: bytes, key: bytes) -> bytes:
    if len(raw) < HEADER_LEN or raw[:8] != SIGNATURE:
        raise ValueError("不是 RPG Maker 加密文件（signature 不匹配）")
    ver = raw[8:11].hex()
    if ver not in (VERSION, "000300"):
        raise ValueError("未知加密版本 " + ver)
    body = bytearray(raw[HEADER_LEN:])
    n = min(HEADER_LEN, len(body))
    for i in range(n):
        body[i] ^= key[i]
    return bytes(body)


# --------------------------------------------------------------------------- #
# 任务
# --------------------------------------------------------------------------- #
@dataclass
class Job:
    src: str
    dst: str
    kind: str          # "copy" | "image" | "audio"
    bitrate: str = "128k"
    extra: dict = field(default_factory=dict)


def build_jobs(src_root: str, dst_root: str, opts) -> list[Job]:
    jobs: list[Job] = []
    for dirpath, dirnames, filenames in os.walk(src_root):
        dirnames[:] = [d for d in dirnames if d not in SKIP_DIRS]
        rel_dir = os.path.relpath(dirpath, src_root)
        out_dir = dst_root if rel_dir == "." else os.path.join(dst_root, rel_dir)
        for name in filenames:
            src = os.path.join(dirpath, name)
            stem, ext = os.path.splitext(name)
            low = ext.lower()
            if low == ".rpgmvp":
                if opts.skip_images:
                    continue
                jobs.append(Job(src, os.path.join(out_dir, stem + ".png"), "image"))
            elif low in (".rpgmvo", ".rpgmvm"):
                if opts.skip_audio:
                    continue
                # 目录名决定码率：audio/bgm/x.rpgmvo → bgm
                parts = os.path.normpath(rel_dir).split(os.sep)
                folder = parts[1] if len(parts) > 1 and parts[0] == "audio" else ""
                jobs.append(
                    Job(src, os.path.join(out_dir, stem + ".m4a"), "audio",
                        bitrate=BITRATE.get(folder, "128k"))
                )
            elif low in (".rpgmvp", ".bak"):
                continue
            else:
                jobs.append(Job(src, os.path.join(out_dir, name), "copy"))
    return jobs


# --------------------------------------------------------------------------- #
# 执行
# --------------------------------------------------------------------------- #
class Worker:
    def __init__(self, key: bytes, ffmpeg: str | None):
        self.key = key
        self.ffmpeg = ffmpeg

    def run(self, job: Job) -> tuple[Job, str | None]:
        try:
            if os.path.exists(job.dst) and os.path.getsize(job.dst) > 0 \
                    and os.path.getmtime(job.dst) >= os.path.getmtime(job.src):
                return job, None                      # 已处理过，断点续跑
            os.makedirs(os.path.dirname(job.dst), exist_ok=True)
            if job.kind == "copy":
                shutil.copyfile(job.src, job.dst)
            elif job.kind == "image":
                with open(job.src, "rb") as f:
                    raw = f.read()
                data = decrypt_bytes(raw, self.key)
                with open(job.dst, "wb") as f:
                    f.write(data)
            elif job.kind == "audio":
                with open(job.src, "rb") as f:
                    raw = f.read()
                ogg = decrypt_bytes(raw, self.key)
                if ogg[:4] != b"OggS":
                    raise ValueError("解密后不是 Ogg 流")
                self.transcode(ogg, job.dst, job.bitrate)
            return job, None
        except Exception as exc:                       # noqa: BLE001
            return job, f"{type(exc).__name__}: {exc}"

    def transcode(self, payload: bytes, dst: str, bitrate: str) -> None:
        if not self.ffmpeg:
            raise RuntimeError("需要 ffmpeg 才能把 Ogg Vorbis 转成 AAC")
        tmp = dst + ".part"
        cmd = [
            self.ffmpeg, "-hide_banner", "-v", "error", "-y",
            "-i", "pipe:0",
            "-vn", "-c:a", "aac", "-profile:a", "aac_low",
            "-b:a", bitrate, "-movflags", "+faststart",
            "-map_metadata", "-1", "-f", "mp4", tmp,
        ]
        proc = subprocess.run(cmd, input=payload, stdout=subprocess.PIPE,
                              stderr=subprocess.PIPE)
        if proc.returncode != 0 or not os.path.exists(tmp) or os.path.getsize(tmp) == 0:
            try:
                os.remove(tmp)
            except OSError:
                pass
            raise RuntimeError("ffmpeg 失败: " + proc.stderr.decode("utf-8", "replace")[:400])
        os.replace(tmp, dst)


# --------------------------------------------------------------------------- #
# 补丁
# --------------------------------------------------------------------------- #
def patch_system_json(www: str) -> dict:
    path = os.path.join(www, "data", "System.json")
    with open(path, "rb") as f:
        raw = f.read()
    data = json.loads(raw.decode("utf-8-sig"))
    before = {
        "hasEncryptedImages": data.get("hasEncryptedImages"),
        "hasEncryptedAudio": data.get("hasEncryptedAudio"),
        "locale": data.get("locale"),
        "title": data.get("gameTitle"),
    }
    data["hasEncryptedImages"] = False
    data["hasEncryptedAudio"] = False
    with open(path, "w", encoding="utf-8", newline="\n") as f:
        json.dump(data, f, ensure_ascii=False, separators=(",", ":"))
    return before


VIEWPORT = ('<meta name="viewport" content="width=device-width, initial-scale=1.0, '
            'maximum-scale=1.0, minimum-scale=1.0, user-scalable=no, viewport-fit=cover">')

CSS_LINK = '        <link rel="stylesheet" type="text/css" href="ios/ios_shim.css">\n'
JS_SCRIPT = '        <script type="text/javascript" src="ios/ios_shim.js"></script>\n'


def patch_index_html(www: str) -> bool:
    path = os.path.join(www, "index.html")
    with open(path, "r", encoding="utf-8") as f:
        html = f.read()
    if "ios/ios_shim.js" in html:
        return False

    # 1. viewport：替换旧的
    if '<meta name="viewport"' in html:
        import re
        html = re.sub(r'<meta name="viewport"[^>]*>', VIEWPORT, html, count=1)
    else:
        html = html.replace("</head>", "        " + VIEWPORT + "\n    </head>", 1)

    # 2. 样式表放 head 末尾
    if "</head>" in html:
        html = html.replace("</head>", CSS_LINK + "    </head>", 1)

    # 3. shim 脚本放在 main.js 之后：此时 rpg_* / plugins / $plugins 都已就绪，
    #    但 window.onload（SceneManager.run）还没触发 → 补丁先生效。
    needle = '<script type="text/javascript" src="js/main.js"></script>'
    if needle in html:
        html = html.replace(needle, needle + "\n" + JS_SCRIPT.rstrip("\n"), 1)
    else:
        html = html.replace("</body>", JS_SCRIPT + "    </body>", 1)

    with open(path, "w", encoding="utf-8", newline="\n") as f:
        f.write(html)
    return True


def copy_shim(project_root: str, www: str) -> None:
    src = os.path.join(project_root, "WebShim")
    dst = os.path.join(www, "ios")
    os.makedirs(dst, exist_ok=True)
    for name in ("ios_shim.js", "ios_shim.css"):
        s = os.path.join(src, name)
        if os.path.exists(s):
            shutil.copyfile(s, os.path.join(dst, name))
        else:
            print(f"  ! 找不到 {s}")


def copy_save_seed(src_www: str, out_root: str) -> int:
    src = os.path.join(src_www, "save")
    if not os.path.isdir(src):
        return 0
    dst = os.path.join(out_root, "SaveSeed")
    os.makedirs(dst, exist_ok=True)
    n = 0
    for name in os.listdir(src):
        if name.lower().endswith((".rpgsave", ".rmmzsave")):
            shutil.copyfile(os.path.join(src, name), os.path.join(dst, name))
            n += 1
    return n


def make_zip(out_root: str, zip_path: str) -> None:
    """把 out/www 与 out/SaveSeed 打成 App 可直接导入的 zip（store，不二次压缩）。"""
    www = os.path.join(out_root, "www")
    print(f"  打包 {zip_path} (store) ...")
    t0 = time.time()
    count = 0
    with zipfile.ZipFile(zip_path, "w", zipfile.ZIP_STORED,
                         allowZip64=True, strict_timestamps=False) as zf:
        for dirpath, dirnames, filenames in os.walk(www):
            dirnames.sort()
            for name in sorted(filenames):
                full = os.path.join(dirpath, name)
                rel = os.path.relpath(full, www).replace(os.sep, "/")
                zf.write(full, "www/" + rel)
                count += 1
                if count % 500 == 0:
                    print(f"    {count} files ...")
        seed = os.path.join(out_root, "SaveSeed")
        if os.path.isdir(seed):
            for name in sorted(os.listdir(seed)):
                full = os.path.join(seed, name)
                if os.path.isfile(full):
                    zf.write(full, "SaveSeed/" + name)
                    count += 1
    size = os.path.getsize(zip_path)
    print(f"  完成 {count} 条目 / {size/1024/1024:.1f} MB / {time.time()-t0:.0f}s")


# --------------------------------------------------------------------------- #
def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--src", required=True)
    ap.add_argument("--out", required=True)
    ap.add_argument("--ffmpeg", default=None)
    ap.add_argument("--jobs", type=int, default=os.cpu_count() or 4)
    ap.add_argument("--zip", action="store_true",
                    help="打包 out/game.zip（www/ + SaveSeed/，store 模式）")
    ap.add_argument("--skip-audio", action="store_true")
    ap.add_argument("--skip-images", action="store_true")
    ap.add_argument("--limit", type=int, default=0)
    opts = ap.parse_args()

    src_root = os.path.abspath(opts.src)
    out_root = os.path.abspath(opts.out)
    www = os.path.join(out_root, "www")
    project_root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

    if not os.path.exists(os.path.join(src_root, "data", "System.json")):
        raise SystemExit(f"{src_root} 不像 RPG Maker MV 的 www 目录")

    key = read_key(os.path.join(src_root, "data", "System.json"))
    ffmpeg = opts.ffmpeg or shutil.which("ffmpeg")
    if ffmpeg and not os.path.exists(ffmpeg):
        raise SystemExit(f"ffmpeg 不存在: {ffmpeg}")

    os.makedirs(www, exist_ok=True)
    print(f"源  : {src_root}")
    print(f"目标: {www}")
    print(f"key : {key.hex()}")
    print(f"ffmpeg: {ffmpeg}")

    t0 = time.time()
    jobs = build_jobs(src_root, www, opts)
    if opts.limit:
        jobs = jobs[: opts.limit]
    total = len(jobs)
    counts = {"copy": 0, "image": 0, "audio": 0}
    for j in jobs:
        counts[j.kind] += 1
    print(f"任务: {total} 个（copy {counts['copy']} / image {counts['image']} / audio {counts['audio']}）")

    worker = Worker(key, ffmpeg)
    errors: list[str] = []
    done = 0
    last = time.time()

    with futures.ThreadPoolExecutor(max_workers=max(1, opts.jobs)) as pool:
        futs = [pool.submit(worker.run, j) for j in jobs]
        for fut in futures.as_completed(futs):
            job, err = fut.result()
            done += 1
            if err:
                errors.append(f"{job.src}\t{job.kind}\t{err}")
            if done % 300 == 0 or done == total:
                rate = done / max(1e-6, time.time() - t0)
                eta = (total - done) / max(1e-6, rate)
                print(f"  [{done}/{total}] {rate:5.0f} 文件/s  剩余 ~{eta:4.0f}s  失败 {len(errors)}",
                      flush=True)

    if errors:
        with open(os.path.join(out_root, "prepare_failed.txt"), "w", encoding="utf-8") as f:
            f.write("\n".join(errors))
        print(f"! {len(errors)} 个文件失败，详见 prepare_failed.txt（重跑本脚本会自动续跑）")

    before = patch_system_json(www)
    print(f"System.json 补丁: {before}")
    patched = patch_index_html(www)
    print(f"index.html 补丁: {'已写入' if patched else '已存在，跳过'}")
    copy_shim(project_root, www)
    nseed = copy_save_seed(src_root, out_root)
    print(f"存档种子: {nseed} 个 .rpgsave")

    # 报告
    total_bytes = 0
    total_files = 0
    for dirpath, _d, filenames in os.walk(www):
        for name in filenames:
            total_files += 1
            total_bytes += os.path.getsize(os.path.join(dirpath, name))
    report = {
        "source": src_root,
        "output": www,
        "files": total_files,
        "bytes": total_bytes,
        "jobs": total,
        "errors": len(errors),
        "seconds": round(time.time() - t0, 1),
        "systemJsonBefore": before,
    }
    with open(os.path.join(out_root, "prepare_report.json"), "w", encoding="utf-8") as f:
        json.dump(report, f, ensure_ascii=False, indent=2)
    print(f"完成: {total_files} 文件 / {total_bytes/1024/1024:.1f} MB / {report['seconds']}s")

    if opts.zip:
        make_zip(out_root, os.path.join(out_root, "game.zip"))
    return 0 if not errors else 1


if __name__ == "__main__":
    sys.exit(main())
