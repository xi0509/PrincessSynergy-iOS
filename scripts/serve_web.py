#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
在局域网里把预处理好的 www 跑起来，用 iPhone / iPad 的 Safari 先玩（不需要签名、不需要装 App）。

用法：
    python scripts/serve_web.py --root build/www --port 8099
然后 iPhone 和电脑连同一个 Wi-Fi，Safari 打开脚本打印出来的地址，
分享菜单 → 添加到主屏幕，就得到一个全屏无地址栏的“网页 App”。

除了静态文件，这个服务还实现了 iOS 外壳同款存档接口：
    GET    /__save/__ping        探活
    GET    /__save/__list        列出存档名
    GET    /__save/<name>        读存档（.rpgsave 原文，与 PC 版 www/save/ 同格式）
    HEAD   /__save/<name>        判存在
    POST   /__save/<name>        写存档
    DELETE /__save/<name>        删存档
所以浏览器里玩的进度会同时落到电脑硬盘上（默认 build/SaveWeb/），
清 Safari 数据也不丢，还能和 PC 版存档互相拷。
"""

from __future__ import annotations

import argparse
import functools
import http.server
import json
import os
import socket
import socketserver
import sys
from pathlib import Path
from urllib.parse import unquote, urlsplit

EXTRA_TYPES = {
    ".m4a": "audio/mp4",
    ".moc3": "application/octet-stream",
    ".atlas": "text/plain; charset=utf-8",
    ".skel": "application/octet-stream",
    ".json": "application/json; charset=utf-8",
    ".woff2": "font/woff2",
    ".ttc": "font/collection",
    ".ogg": "audio/ogg",
    ".rpgmvp": "application/octet-stream",
}

SAVE_PREFIX = "/__save/"


class Handler(http.server.SimpleHTTPRequestHandler):
    server_version = "PSStatic/1.1"
    save_dir: Path | None = None

    # ---------- 基础 ----------

    def guess_type(self, path):
        suffix = Path(path).suffix.lower()
        if suffix in EXTRA_TYPES:
            return EXTRA_TYPES[suffix]
        return super().guess_type(path)

    def end_headers(self):
        # 开发阶段不要缓存，避免改了 shim 还在跑旧脚本
        if self.path.endswith((".js", ".html", ".json", ".css")) or self.path == "/":
            self.send_header("Cache-Control", "no-store, must-revalidate")
        self.send_header("Access-Control-Allow-Origin", "*")
        self.send_header("Access-Control-Allow-Methods", "GET, HEAD, POST, PUT, DELETE, OPTIONS")
        self.send_header("Access-Control-Allow-Headers", "Content-Type")
        super().end_headers()

    def log_message(self, fmt, *args):
        # 静态文件每次请求都刷屏，只看存档接口
        if SAVE_PREFIX in str(args[0] if args else ""):
            sys.stderr.write("[%s] %s\n" % (self.log_date_time_string(), fmt % args))

    # ---------- 存档接口 ----------

    def _save_name(self) -> str | None:
        """返回存档名；不是存档请求返回 None；非法名返回空串。"""
        if not self.path.startswith(SAVE_PREFIX):
            return None
        name = unquote(urlsplit(self.path).path[len(SAVE_PREFIX) :])
        if name in ("__ping", "__list"):
            return name
        if not name or "/" in name or "\\" in name or name.startswith(".") or len(name) > 128:
            return ""
        return name

    def _json(self, code: int, obj) -> None:
        body = json.dumps(obj, ensure_ascii=False).encode("utf-8")
        self.send_response(code)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def _handle_save(self) -> bool:
        name = self._save_name()
        if name is None:
            return False
        if self.command == "OPTIONS":
            self.send_response(204)
            self.end_headers()
            return True
        if self.save_dir is None:
            self._json(503, {"error": "save disabled"})
            return True
        if name == "__ping":
            self._json(200, {"ok": True, "dir": str(self.save_dir)})
            return True
        if name == "__list":
            items = sorted(p.name for p in self.save_dir.glob("*.rpgsave")) if self.save_dir.is_dir() else []
            self._json(200, items)
            return True
        if name == "":
            self._json(400, {"error": "bad name"})
            return True

        self.save_dir.mkdir(parents=True, exist_ok=True)
        target = self.save_dir / name

        if self.command in ("GET", "HEAD"):
            if not target.is_file():
                self._json(404, {"error": "not found"})
                return True
            data = target.read_bytes()
            self.send_response(200)
            self.send_header("Content-Type", "application/octet-stream")
            self.send_header("Content-Length", str(len(data)))
            self.end_headers()
            if self.command == "GET":
                self.wfile.write(data)
            return True

        if self.command in ("POST", "PUT"):
            try:
                length = int(self.headers.get("Content-Length") or 0)
            except ValueError:
                length = 0
            if length <= 0 or length > 8 * 1024 * 1024:
                self._json(400, {"error": "bad content-length"})
                return True
            body = self.rfile.read(length)
            tmp = target.with_name(target.name + ".tmp")
            tmp.write_bytes(body)
            os.replace(tmp, target)
            self._json(200, {"ok": True, "bytes": len(body), "name": name})
            return True

        if self.command == "DELETE":
            if target.is_file():
                target.unlink()
                self._json(200, {"ok": True})
            else:
                self._json(404, {"error": "not found"})
            return True

        self._json(405, {"error": "method not allowed"})
        return True

    # ---------- 静态文件（带 Range，Safari 播音频要靠它） ----------

    @staticmethod
    def _resolve_case_insensitive(path: Path):
        """把路径逐段按大小写无关匹配到磁盘上的真实条目，匹配不到返回 None。"""
        parts = path.parts
        if not parts:
            return None
        current = Path(parts[0])
        for part in parts[1:]:
            candidate = current / part
            if candidate.exists():
                current = candidate
                continue
            try:
                entries = os.listdir(current)
            except OSError:
                return None
            lowered = part.lower()
            match = next((name for name in entries if name.lower() == lowered), None)
            if match is None:
                return None
            current = current / match
        return current if current.exists() else None

    def _serve_file(self, head_only: bool = False) -> None:
        path = Path(self.translate_path(self.path))
        if not path.exists():
            # 素材里存在大小写与磁盘不一致的引用（例如 model3.json 写 AI_talk.moc3，
            # 实际文件是 Ai_talk.moc3）。Windows 不区分大小写所以本地看不出来，
            # 真机 iOS 会 404。这里做一次大小写无关回退，让本机预览与真机行为一致。
            resolved = self._resolve_case_insensitive(path)
            if resolved is not None:
                path = resolved
        if path.is_dir():
            index = path / "index.html"
            if not index.is_file():
                if head_only:
                    return super().do_HEAD()
                return super().do_GET()
            path = index
        if not path.is_file():
            self.send_error(404, "File not found")
            return

        try:
            fh = path.open("rb")
        except OSError:
            self.send_error(404, "File not found")
            return

        with fh:
            size = os.fstat(fh.fileno()).st_size
            start, end = 0, max(size - 1, 0)
            partial = False
            raw_range = self.headers.get("Range")
            if raw_range and raw_range.startswith("bytes="):
                spec = raw_range[6:].split(",")[0].strip()
                head, _, tail = spec.partition("-")
                try:
                    if head == "":
                        start = max(0, size - int(tail))
                        end = size - 1
                    else:
                        start = int(head)
                        end = int(tail) if tail else size - 1
                    if start >= size or start > end:
                        self.send_response(416)
                        self.send_header("Content-Range", "bytes */%d" % size)
                        self.send_header("Content-Length", "0")
                        self.end_headers()
                        return
                    end = min(end, size - 1)
                    partial = True
                except ValueError:
                    partial = False

            if partial:
                self.send_response(206)
                self.send_header("Content-Range", "bytes %d-%d/%d" % (start, end, size))
            else:
                self.send_response(200)
            self.send_header("Content-Type", self.guess_type(str(path)))
            self.send_header("Content-Length", str(end - start + 1))
            self.send_header("Accept-Ranges", "bytes")
            self.send_header("Last-Modified", self.date_time_string(int(path.stat().st_mtime)))
            self.end_headers()
            if head_only:
                return

            fh.seek(start)
            remaining = end - start + 1
            while remaining > 0:
                chunk = fh.read(min(256 * 1024, remaining))
                if not chunk:
                    break
                try:
                    self.wfile.write(chunk)
                except (BrokenPipeError, ConnectionResetError):
                    break
                remaining -= len(chunk)

    def do_GET(self):
        if self._handle_save():
            return
        self._serve_file(head_only=False)

    def do_HEAD(self):
        if self._handle_save():
            return
        self._serve_file(head_only=True)

    def do_POST(self):
        if not self._handle_save():
            self.send_error(405, "Method Not Allowed")

    do_PUT = do_POST

    def do_DELETE(self):
        if not self._handle_save():
            self.send_error(405, "Method Not Allowed")

    def do_OPTIONS(self):
        if not self._handle_save():
            self.send_response(204)
            self.end_headers()


def local_ip() -> str:
    try:
        sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        sock.connect(("8.8.8.8", 80))
        addr = sock.getsockname()[0]
        sock.close()
        return addr
    except OSError:
        return "127.0.0.1"


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--root", default="build/www", help="预处理后的 www 目录")
    parser.add_argument("--port", type=int, default=8099)
    parser.add_argument("--bind", default="0.0.0.0")
    parser.add_argument("--save-dir", default="build/SaveWeb", help="浏览器版存档落盘目录")
    parser.add_argument("--no-save", action="store_true", help="关掉 /__save/ 接口")
    args = parser.parse_args()

    root = Path(args.root).resolve()
    if not (root / "index.html").is_file():
        print(f"× {root} 下没有 index.html，先跑 scripts/prepare_game.py", file=sys.stderr)
        return 2

    save_dir = None
    if not args.no_save:
        save_dir = Path(args.save_dir).resolve()
        save_dir.mkdir(parents=True, exist_ok=True)

    # 存档目录是类属性：SimpleHTTPRequestHandler 的构造器不接受额外关键字参数
    Handler.save_dir = save_dir
    handler = functools.partial(Handler, directory=str(root))
    socketserver.ThreadingTCPServer.allow_reuse_address = True
    socketserver.ThreadingTCPServer.daemon_threads = True
    with socketserver.ThreadingTCPServer((args.bind, args.port), handler) as httpd:
        print("=" * 66)
        print(f"  游戏根目录: {root}")
        print(f"  本机:       http://127.0.0.1:{args.port}/")
        print(f"  iPhone:     http://{local_ip()}:{args.port}/")
        print(f"  存档目录:   {save_dir if save_dir else '已关闭'}")
        print("-" * 66)
        print("  手机与电脑连同一个 Wi-Fi，Safari 打开上面 iPhone 那一行，")
        print("  再点分享 → 添加到主屏幕，就是全屏版。")
        print("  首次进入点一下屏幕解锁声音；右下角是虚拟手柄。")
        print("=" * 66)
        try:
            httpd.serve_forever()
        except KeyboardInterrupt:
            print("\n已停止")
    return 0


if __name__ == "__main__":
    sys.exit(main())
