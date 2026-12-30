#!/usr/bin/env python3
"""
MacDeck 5-Layer Hardened Companion File Server & Finder Quick Action Installer
Zero third-party dependencies (macOS built-in Python 3 + OpenSSL).

Security layers:
  1. HTTPS (TLS 1.2+) with auto-generated local self-signed certificate (~/.macdeck/cert.pem)
  2. 32-char high-entropy token + hmac.compare_digest + brute-force lockout (5 fails -> 60s ban)
  3. Strict directory whitelist sandbox (default ~/MacDeckShare) with os.path.realpath validation
  4. LAN private/loopback IP allowlist only
  5. Non-root user LaunchAgent background service (no SSH / no shell execution)

Usage:
  python3 tools/macdeck_fileserver.py                          # Run in foreground
  python3 tools/macdeck_fileserver.py --install-launchagent    # Install & start background autostart
  python3 tools/macdeck_fileserver.py --uninstall-launchagent  # Stop & remove background service
  python3 tools/macdeck_fileserver.py --install-finder-action  # Install Finder right-click Quick Action
  python3 tools/macdeck_fileserver.py --send /path/to/file     # Push file(s) to connected phone
  python3 tools/macdeck_fileserver.py --show-token             # Print pairing token & LAN IP
"""

import argparse
import hashlib
import hmac
import ipaddress
import json
import os
import plistlib
import secrets
import shutil
import socket
import ssl
import subprocess
import sys
import threading
import time
import urllib.parse
import zipfile
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

APP_DIR = os.path.expanduser("~/.macdeck")
CONFIG_PATH = os.path.join(APP_DIR, "config.json")
CERT_PATH = os.path.join(APP_DIR, "cert.pem")
KEY_PATH = os.path.join(APP_DIR, "key.pem")
INBOX_JSON_PATH = os.path.join(APP_DIR, "inbox.json")
LOG_PATH = os.path.join(APP_DIR, "fileserver.log")

DEFAULT_PORT = 15910
DEFAULT_ROOT = os.path.expanduser("~/MacDeckShare")
DEFAULT_MAX_UPLOAD_BYTES = 2 * 1024 * 1024 * 1024  # 2 GB
LAUNCH_LABEL = "com.eatl104.macdeck.fileserver"
LAUNCH_PLIST = os.path.expanduser(f"~/Library/LaunchAgents/{LAUNCH_LABEL}.plist")
QUICK_ACTION_NAME = "发送到 MacDeck 手机"
QUICK_ACTION_DIR = os.path.expanduser(f"~/Library/Services/{QUICK_ACTION_NAME}.workflow")

MAX_AUTH_FAILS = 5
BAN_SECONDS = 60

_auth_lock = threading.Lock()
_auth_fails = {}  # ip -> [fail_count, ban_until_ts]
_inbox_lock = threading.Lock()


def ensure_app_dir():
    os.makedirs(APP_DIR, mode=0o700, exist_ok=True)
    try:
        os.chmod(APP_DIR, 0o700)
    except OSError:
        pass


def load_or_create_config(custom_root=None, custom_port=None, reset_token=False):
    ensure_app_dir()
    cfg = {}
    if os.path.exists(CONFIG_PATH):
        try:
            with open(CONFIG_PATH, "r", encoding="utf-8") as f:
                cfg = json.load(f)
        except Exception:
            cfg = {}

    changed = False
    if reset_token or not cfg.get("token"):
        cfg["token"] = secrets.token_urlsafe(24)
        changed = True
    if custom_root:
        cfg["root"] = os.path.abspath(os.path.expanduser(custom_root))
        changed = True
    elif not cfg.get("root"):
        cfg["root"] = DEFAULT_ROOT
        changed = True
    if custom_port:
        cfg["port"] = int(custom_port)
        changed = True
    elif not cfg.get("port"):
        cfg["port"] = DEFAULT_PORT
        changed = True

    os.makedirs(cfg["root"], exist_ok=True)
    os.makedirs(os.path.join(cfg["root"], "_inbox"), exist_ok=True)

    if changed or not os.path.exists(CONFIG_PATH):
        fd = os.open(CONFIG_PATH, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
        with os.fdopen(fd, "w", encoding="utf-8") as f:
            json.dump(cfg, f, indent=2, ensure_ascii=False)
    return cfg


def collect_local_ips():
    ips = {"127.0.0.1"}
    try:
        out = subprocess.run(["ifconfig"], capture_output=True, text=True, timeout=3).stdout
        for line in out.splitlines():
            line = line.strip()
            if line.startswith("inet "):
                parts = line.split()
                if len(parts) >= 2:
                    ip = parts[1]
                    if is_lan_ip(ip):
                        ips.add(ip)
    except Exception:
        pass
    lan = get_lan_ip()
    if lan:
        ips.add(lan)
    return sorted(ips)


def get_cert_fingerprint():
    if not os.path.exists(CERT_PATH):
        return ""
    try:
        with open(CERT_PATH, "r", encoding="utf-8") as f:
            pem = f.read()
        der = ssl.PEM_cert_to_DER_cert(pem)
        h = hashlib.sha256(der).hexdigest().upper()
        return ":".join(h[i:i + 2] for i in range(0, len(h), 2))
    except Exception:
        return ""


def ensure_tls_cert(force_regen=False):
    ensure_app_dir()
    if not force_regen and os.path.exists(CERT_PATH) and os.path.exists(KEY_PATH):
        # Regenerate once if existing cert lacks IP SAN for strict TLS verification
        try:
            chk = subprocess.run(
                ["openssl", "x509", "-in", CERT_PATH, "-noout", "-text"],
                capture_output=True, text=True, timeout=3
            )
            if "IP Address:" in chk.stdout:
                return
        except Exception:
            return
    san = ",".join(f"IP:{ip}" for ip in collect_local_ips())
    cmd = [
        "openssl", "req", "-x509", "-newkey", "rsa:2048", "-nodes",
        "-keyout", KEY_PATH, "-out", CERT_PATH,
        "-days", "1095",
        "-subj", "/CN=MacDeck-Local-FileServer",
        "-addext", f"subjectAltName={san}"
    ]
    subprocess.run(cmd, check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    try:
        os.chmod(KEY_PATH, 0o600)
        os.chmod(CERT_PATH, 0o644)
    except OSError:
        pass


def get_lan_ip():
    # Prefer real RFC1918 LAN IP (192.168.x.x / 10.x.x.x / 172.16-31.x.x) over Clash/VPN TUN (198.18.x.x)
    try:
        out = subprocess.run(["ifconfig"], capture_output=True, text=True, timeout=3).stdout
        candidates = []
        for line in out.splitlines():
            line = line.strip()
            if line.startswith("inet "):
                parts = line.split()
                if len(parts) >= 2:
                    ip = parts[1]
                    if ip.startswith("192.168.") or ip.startswith("10.") or ip.startswith("172."):
                        if is_lan_ip(ip) and not ip.startswith("127.") and not ip.startswith("169.254."):
                            candidates.append(ip)
        for ip in candidates:
            if ip.startswith("192.168."):
                return ip
        if candidates:
            return candidates[0]
    except Exception:
        pass
    try:
        s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        s.connect(("192.168.1.1", 80))
        ip = s.getsockname()[0]
        s.close()
        return ip
    except Exception:
        return "127.0.0.1"


def is_lan_ip(ip_str):
    try:
        addr = ipaddress.ip_address(ip_str)
        if addr.version == 6 and addr.ipv4_mapped:
            addr = addr.ipv4_mapped
        return addr.is_private or addr.is_loopback or addr.is_link_local
    except ValueError:
        return False


def safe_resolve(root_real, rel_path):
    clean = (rel_path or "").strip().lstrip("/")
    joined = os.path.join(root_real, clean)
    target = os.path.realpath(joined)
    if os.path.commonpath([root_real, target]) != root_real:
        return None
    return target


def read_inbox():
    with _inbox_lock:
        if not os.path.exists(INBOX_JSON_PATH):
            return []
        try:
            with open(INBOX_JSON_PATH, "r", encoding="utf-8") as f:
                items = json.load(f)
                return items if isinstance(items, list) else []
        except Exception:
            return []


def write_inbox(items):
    with _inbox_lock:
        ensure_app_dir()
        tmp = INBOX_JSON_PATH + ".tmp"
        with open(tmp, "w", encoding="utf-8") as f:
            json.dump(items, f, indent=2, ensure_ascii=False)
        os.replace(tmp, INBOX_JSON_PATH)


def push_files_to_inbox(file_paths):
    cfg = load_or_create_config()
    root_real = os.path.realpath(cfg["root"])
    inbox_dir = os.path.join(root_real, "_inbox")
    os.makedirs(inbox_dir, exist_ok=True)

    items = read_inbox()
    pushed_names = []

    for raw_path in file_paths:
        src = os.path.abspath(os.path.expanduser(raw_path))
        if not os.path.exists(src):
            continue
        base_name = os.path.basename(src.rstrip("/"))
        ts = int(time.time() * 1000)
        item_id = f"{ts}_{secrets.token_hex(4)}"

        if os.path.isdir(src):
            out_name = f"{base_name}.zip"
            dst = os.path.join(inbox_dir, out_name)
            if os.path.exists(dst):
                out_name = f"{base_name}_{int(time.time())}.zip"
                dst = os.path.join(inbox_dir, out_name)
            with zipfile.ZipFile(dst, "w", zipfile.ZIP_DEFLATED) as zf:
                for dirpath, _, filenames in os.walk(src):
                    for fn in filenames:
                        full = os.path.join(dirpath, fn)
                        arc = os.path.relpath(full, os.path.dirname(src))
                        zf.write(full, arc)
            size = os.path.getsize(dst)
        else:
            out_name = base_name
            dst = os.path.join(inbox_dir, out_name)
            if os.path.exists(dst):
                stem, ext = os.path.splitext(base_name)
                out_name = f"{stem}_{int(time.time())}{ext}"
                dst = os.path.join(inbox_dir, out_name)
            shutil.copy2(src, dst)
            size = os.path.getsize(dst)

        items.append({
            "id": item_id,
            "name": out_name,
            "relPath": f"_inbox/{out_name}",
            "size": size,
            "ts": ts
        })
        pushed_names.append(out_name)

    # Keep latest 30 pending items
    write_inbox(items[-30:])

    if pushed_names:
        summary = pushed_names[0] if len(pushed_names) == 1 else f"{pushed_names[0]} 等 {len(pushed_names)} 个文件"
        safe_msg = summary.replace('"', '\\"')
        try:
            subprocess.run(
                ["osascript", "-e", f'display notification "已推送到手机: {safe_msg}" with title "MacDeck 文件传输"'],
                stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL
            )
        except Exception:
            pass
        print(f"Pushed to MacDeck phone inbox: {', '.join(pushed_names)}")


def make_handler(cfg):
    root_real = os.path.realpath(cfg["root"])
    expected_token = cfg["token"]

    class MacDeckFileHandler(BaseHTTPRequestHandler):
        protocol_version = "HTTP/1.1"

        def log_message(self, fmt, *args):
            pass  # Keep background logs quiet

        def _send_json(self, code, obj):
            body = json.dumps(obj, ensure_ascii=False).encode("utf-8")
            self.send_response(code)
            self.send_header("Content-Type", "application/json; charset=utf-8")
            self.send_header("Content-Length", str(len(body)))
            self.send_header("Connection", "close")
            self.end_headers()
            self.wfile.write(body)

        def _check_lan_and_auth(self, require_token=True):
            client_ip = self.client_address[0]
            if not is_lan_ip(client_ip):
                self._send_json(403, {"error": "LAN access only"})
                return False

            if not require_token:
                return True

            now = time.time()
            with _auth_lock:
                rec = _auth_fails.get(client_ip)
                if rec and rec[1] > now:
                    remain = int(rec[1] - now)
                    self._send_json(429, {"error": f"尝试次数过多，请 {remain} 秒后重试"})
                    return False

            token = self.headers.get("X-MacDeck-Token", "")
            if not token or not hmac.compare_digest(token, expected_token):
                with _auth_lock:
                    rec = _auth_fails.get(client_ip, [0, 0.0])
                    rec[0] += 1
                    if rec[0] >= MAX_AUTH_FAILS:
                        rec[0] = 0
                        rec[1] = now + BAN_SECONDS
                    _auth_fails[client_ip] = rec
                self._send_json(401, {"error": "访问口令错误"})
                return False

            with _auth_lock:
                if client_ip in _auth_fails:
                    del _auth_fails[client_ip]
            return True

        def do_GET(self):
            parsed = urllib.parse.urlparse(self.path)
            qs = urllib.parse.parse_qs(parsed.query)

            if parsed.path == "/api/ping":
                if not self._check_lan_and_auth(require_token=False):
                    return
                self._send_json(200, {
                    "ok": True,
                    "tls": True,
                    "fingerprint": get_cert_fingerprint(),
                    "rootName": os.path.basename(root_real) or "MacDeckShare"
                })
                return

            if parsed.path == "/api/cert":
                if not self._check_lan_and_auth(require_token=False):
                    return
                try:
                    with open(CERT_PATH, "r", encoding="utf-8") as f:
                        pem = f.read()
                    self._send_json(200, {
                        "pem": pem,
                        "fingerprint": get_cert_fingerprint()
                    })
                except OSError:
                    self._send_json(500, {"error": "无法读取证书"})
                return

            if not self._check_lan_and_auth(require_token=True):
                return

            if parsed.path == "/api/stat":
                rel = qs.get("path", [""])[0]
                target = safe_resolve(root_real, rel)
                if not target or not os.path.isfile(target):
                    self._send_json(200, {"ok": True, "exists": False, "size": 0, "headHex": ""})
                    return
                try:
                    sz = os.path.getsize(target)
                    head_hex = ""
                    if sz > 0:
                        with open(target, "rb") as hf:
                            head_hex = hf.read(64).hex()
                    self._send_json(200, {"ok": True, "exists": True, "size": sz, "headHex": head_hex})
                except OSError:
                    self._send_json(200, {"ok": True, "exists": False, "size": 0, "headHex": ""})
                return

            if parsed.path == "/api/clipboard":
                kind = qs.get("type", ["text"])[0]
                if kind == "image":
                    try:
                        tmp_png = os.path.join(APP_DIR, "clip_tmp.png")
                        script = (
                            'use framework "AppKit"\n'
                            'set pb to current application\'s NSPasteboard\'s generalPasteboard()\n'
                            'set pngData to pb\'s dataForType:(current application\'s NSPasteboardTypePNG)\n'
                            'if pngData is missing value then\n'
                            '  set tiffData to pb\'s dataForType:(current application\'s NSPasteboardTypeTIFF)\n'
                            '  if tiffData is not missing value then\n'
                            '    set rep to current application\'s NSBitmapImageRep\'s imageRepWithData:tiffData\n'
                            '    if rep is not missing value then\n'
                            '      set pngData to rep\'s representationUsingType:(current application\'s NSBitmapImageFileTypePNG) |properties|:(missing value)\n'
                            '    end if\n'
                            '  end if\n'
                            'end if\n'
                            'if pngData is missing value then return "NO_IMAGE"\n'
                            f'pngData\'s writeToFile:"{tmp_png}" atomically:true\n'
                            'return "OK"\n'
                        )
                        r = subprocess.run(["osascript", "-e", script], capture_output=True, text=True, timeout=5)
                        if r.returncode == 0 and "OK" in r.stdout and os.path.isfile(tmp_png):
                            with open(tmp_png, "rb") as f:
                                data = f.read()
                            try:
                                os.remove(tmp_png)
                            except OSError:
                                pass
                            self.send_response(200)
                            self.send_header("Content-Type", "image/png")
                            self.send_header("Content-Length", str(len(data)))
                            self.send_header("Connection", "close")
                            self.end_headers()
                            self.wfile.write(data)
                            return
                    except Exception:
                        pass
                    self._send_json(404, {"error": "Mac 剪贴板当前没有图片"})
                    return
                else:
                    try:
                        utf8_env = {**os.environ, "LANG": "en_US.UTF-8", "LC_CTYPE": "UTF-8"}
                        r = subprocess.run(["pbpaste"], capture_output=True, timeout=3, env=utf8_env)
                        txt = r.stdout.decode("utf-8", errors="replace")
                        rev = hashlib.sha256(r.stdout).hexdigest()[:16] if r.stdout else ""
                        since = qs.get("since", [""])[0]
                        if since and since == rev:
                            self._send_json(200, {"changed": False, "rev": rev})
                        else:
                            self._send_json(200, {"changed": True, "rev": rev, "text": txt})
                    except Exception as e:
                        self._send_json(500, {"error": str(e)})
                    return

            if parsed.path == "/api/inbox":
                items = read_inbox()
                valid = []
                for it in items:
                    fp = safe_resolve(root_real, it.get("relPath", ""))
                    if fp and os.path.isfile(fp):
                        valid.append(it)
                if len(valid) != len(items):
                    write_inbox(valid)
                self._send_json(200, {"items": valid})
                return

            if parsed.path == "/api/list":
                rel = qs.get("path", [""])[0]
                target = safe_resolve(root_real, rel)
                if not target or not os.path.isdir(target):
                    self._send_json(404, {"error": "目录不存在"})
                    return
                entries = []
                try:
                    for name in os.listdir(target):
                        if name in (".", "..", ".DS_Store"):
                            continue
                        full = os.path.join(target, name)
                        try:
                            st = os.stat(full)
                            entries.append({
                                "name": name,
                                "isDir": os.path.isdir(full),
                                "size": st.st_size if not os.path.isdir(full) else 0,
                                "mtime": int(st.st_mtime)
                            })
                        except OSError:
                            continue
                except OSError:
                    self._send_json(403, {"error": "无权读取该目录"})
                    return
                entries.sort(key=lambda e: (not e["isDir"], e["name"].lower()))
                cur_rel = os.path.relpath(target, root_real)
                if cur_rel == ".":
                    cur_rel = ""
                self._send_json(200, {"path": cur_rel, "entries": entries})
                return

            if parsed.path == "/api/file":
                rel = qs.get("path", [""])[0]
                target = safe_resolve(root_real, rel)
                if not target or not os.path.isfile(target):
                    self._send_json(404, {"error": "文件不存在"})
                    return
                try:
                    fsize = os.path.getsize(target)
                    self.send_response(200)
                    self.send_header("Content-Type", "application/octet-stream")
                    self.send_header("Content-Length", str(fsize))
                    self.send_header("Connection", "close")
                    self.end_headers()
                    with open(target, "rb") as f:
                        while True:
                            chunk = f.read(65536)
                            if not chunk:
                                break
                            self.wfile.write(chunk)
                except OSError:
                    pass
                return

            self._send_json(404, {"error": "Not found"})

        def do_PUT(self):
            if not self._check_lan_and_auth(require_token=True):
                return
            parsed = urllib.parse.urlparse(self.path)
            qs = urllib.parse.parse_qs(parsed.query)
            if parsed.path != "/api/file":
                self._send_json(404, {"error": "Not found"})
                return

            rel = qs.get("path", [""])[0]
            if not rel:
                self._send_json(400, {"error": "缺少文件路径"})
                return
            parent_rel = os.path.dirname(rel)
            fname = os.path.basename(rel)
            if not fname or fname in (".", ".."):
                self._send_json(400, {"error": "无效文件名"})
                return
            parent_real = safe_resolve(root_real, parent_rel)
            if not parent_real or not os.path.isdir(parent_real):
                self._send_json(404, {"error": "目标目录不存在"})
                return
            target = os.path.join(parent_real, fname)
            if os.path.commonpath([root_real, os.path.realpath(target)]) != root_real:
                self._send_json(403, {"error": "路径越权"})
                return

            content_len = int(self.headers.get("Content-Length", "0") or "0")
            max_upload = int(cfg.get("max_upload_bytes", DEFAULT_MAX_UPLOAD_BYTES))
            is_append = qs.get("append", ["0"])[0] == "1"
            offset = int(qs.get("offset", ["0"])[0] or "0")
            if content_len < 0 or offset < 0 or (offset + content_len) > max_upload:
                self._send_json(413, {"error": f"文件超出单文件上限 ({max_upload // (1024 * 1024)} MB)"})
                return
            try:
                remaining = content_len
                mode = "r+b" if (is_append and os.path.exists(target)) else "wb"
                with open(target, mode) as f:
                    if is_append and offset > 0:
                        f.seek(offset)
                    while remaining > 0:
                        chunk = self.rfile.read(min(65536, remaining))
                        if not chunk:
                            break
                        f.write(chunk)
                        remaining -= len(chunk)
                self._send_json(200, {"ok": True, "size": os.path.getsize(target)})
            except OSError as e:
                self._send_json(500, {"error": f"写入失败: {e}"})

        def do_POST(self):
            if not self._check_lan_and_auth(require_token=True):
                return
            parsed = urllib.parse.urlparse(self.path)
            qs = urllib.parse.parse_qs(parsed.query)

            if parsed.path == "/api/clipboard":
                clen = int(self.headers.get("Content-Length", "0") or "0")
                if clen <= 0 or clen > 1024 * 1024:
                    self._send_json(400, {"ok": False, "error": "无效的剪贴板内容"})
                    return
                raw = self.rfile.read(clen)
                try:
                    payload = json.loads(raw.decode("utf-8", errors="replace"))
                    txt = payload.get("text", "")
                    if not isinstance(txt, str) or not txt:
                        self._send_json(400, {"ok": False, "error": "剪贴板文本为空"})
                        return
                    utf8_env = {**os.environ, "LANG": "en_US.UTF-8", "LC_CTYPE": "UTF-8"}
                    r = subprocess.run(["pbcopy"], input=txt.encode("utf-8"), timeout=3, env=utf8_env)
                    if r.returncode != 0:
                        self._send_json(500, {"ok": False, "error": "pbcopy 写入失败"})
                        return
                except Exception as e:
                    self._send_json(500, {"ok": False, "error": str(e)})
                    return
                self._send_json(200, {"ok": True})
                return

            if parsed.path == "/api/mkdir":
                rel = qs.get("path", [""])[0]
                parent_rel = os.path.dirname(rel)
                fname = os.path.basename(rel)
                parent_real = safe_resolve(root_real, parent_rel)
                if not parent_real or not fname or fname in (".", ".."):
                    self._send_json(400, {"error": "无效目录名"})
                    return
                try:
                    os.makedirs(os.path.join(parent_real, fname), exist_ok=True)
                    self._send_json(200, {"ok": True})
                except OSError as e:
                    self._send_json(500, {"error": str(e)})
                return

            if parsed.path == "/api/inbox/ack":
                item_id = qs.get("id", [""])[0]
                items = read_inbox()
                next_items = []
                inbox_real = os.path.realpath(os.path.join(root_real, "_inbox"))
                for it in items:
                    if it.get("id") == item_id:
                        fp = safe_resolve(root_real, it.get("relPath", ""))
                        if fp and os.path.commonpath([inbox_real, fp]) == inbox_real and os.path.isfile(fp):
                            try:
                                os.remove(fp)
                            except OSError:
                                pass
                    else:
                        next_items.append(it)
                write_inbox(next_items)
                self._send_json(200, {"ok": True})
                return

            self._send_json(404, {"error": "Not found"})

        def do_DELETE(self):
            if not self._check_lan_and_auth(require_token=True):
                return
            parsed = urllib.parse.urlparse(self.path)
            qs = urllib.parse.parse_qs(parsed.query)
            if parsed.path != "/api/file":
                self._send_json(404, {"error": "Not found"})
                return
            rel = qs.get("path", [""])[0]
            target = safe_resolve(root_real, rel)
            if not target or target == root_real or not os.path.exists(target):
                self._send_json(404, {"error": "目标不存在"})
                return
            try:
                if os.path.isdir(target):
                    os.rmdir(target)
                else:
                    os.remove(target)
                self._send_json(200, {"ok": True})
            except OSError:
                self._send_json(400, {"error": "删除失败（目录需为空）"})

    return MacDeckFileHandler


def install_launchagent(script_abs_path):
    cfg = load_or_create_config()
    ensure_tls_cert()
    os.makedirs(os.path.dirname(LAUNCH_PLIST), exist_ok=True)
    plist_obj = {
        "Label": LAUNCH_LABEL,
        "ProgramArguments": [sys.executable, script_abs_path],
        "RunAtLoad": True,
        "KeepAlive": True,
        "StandardOutPath": LOG_PATH,
        "StandardErrorPath": LOG_PATH,
    }
    with open(LAUNCH_PLIST, "wb") as f:
        plistlib.dump(plist_obj, f)

    uid = str(os.getuid())
    subprocess.run(["launchctl", "bootout", f"gui/{uid}", LAUNCH_PLIST],
                   stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    res = subprocess.run(["launchctl", "bootstrap", f"gui/{uid}", LAUNCH_PLIST],
                         capture_output=True, text=True)
    if res.returncode != 0:
        subprocess.run(["launchctl", "load", "-w", LAUNCH_PLIST], check=False)

    print(f"[OK] LaunchAgent installed & started: {LAUNCH_PLIST}")
    print(f"     HTTPS URL : https://{get_lan_ip()}:{cfg['port']}")
    print(f"     Share Dir : {cfg['root']}")
    print(f"     Token     : {cfg['token']}")


def uninstall_launchagent():
    uid = str(os.getuid())
    if os.path.exists(LAUNCH_PLIST):
        subprocess.run(["launchctl", "bootout", f"gui/{uid}", LAUNCH_PLIST],
                       stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        subprocess.run(["launchctl", "unload", "-w", LAUNCH_PLIST],
                       stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        os.remove(LAUNCH_PLIST)
        print(f"[OK] LaunchAgent removed: {LAUNCH_PLIST}")
    else:
        print("LaunchAgent is not installed.")


def install_finder_quick_action(script_abs_path):
    contents_dir = os.path.join(QUICK_ACTION_DIR, "Contents")
    os.makedirs(contents_dir, exist_ok=True)

    info_plist = {
        "NSServices": [
            {
                "NSMenuItem": {"default": QUICK_ACTION_NAME},
                "NSMessage": "runWorkflowAsService",
                "NSRequiredContext": {"NSApplicationIdentifier": "com.apple.finder"},
                "NSSendFileTypes": ["public.item"]
            }
        ]
    }
    with open(os.path.join(contents_dir, "Info.plist"), "wb") as f:
        plistlib.dump(info_plist, f)

    py_bin = sys.executable
    shell_cmd = f'"{py_bin}" "{script_abs_path}" --send "$@"'
    doc_wflow = {
        "AMApplicationBuild": "523",
        "AMApplicationVersion": "2.10",
        "AMDocumentVersion": "2",
        "actions": [
            {
                "action": {
                    "AMAccepts": {"Container": "List", "Optional": True, "Types": ["com.apple.cocoa.path"]},
                    "AMActionVersion": "2.0.3",
                    "AMApplication": ["Automator"],
                    "AMParameterProperties": {
                        "COMMAND_STRING": {},
                        "CheckedForUserDefaultShell": {},
                        "inputMethod": {},
                        "shell": {},
                        "source": {}
                    },
                    "AMProvides": {"Container": "List", "Types": ["com.apple.cocoa.path"]},
                    "ActionBundlePath": "/System/Library/Automator/Run Shell Script.action",
                    "ActionName": "Run Shell Script",
                    "ActionParameters": {
                        "COMMAND_STRING": shell_cmd,
                        "CheckedForUserDefaultShell": True,
                        "inputMethod": 1,
                        "shell": "/bin/zsh",
                        "source": ""
                    },
                    "BundleIdentifier": "com.apple.RunShellScript",
                    "CFBundleVersion": "2.0.3",
                    "CanShowSelectedItemsWhenRun": False,
                    "CanShowWhenRun": False,
                    "Category": ["AMCategoryUtilities"],
                    "Class Name": "RunShellScriptAction",
                    "InputUUID": "A1B2C3D4-0001-4000-8000-000000000001",
                    "Keywords": ["Shell", "Script", "Command"],
                    "OutputUUID": "A1B2C3D4-0001-4000-8000-000000000002",
                    "UUID": "A1B2C3D4-0001-4000-8000-000000000003",
                    "UnlocalizedApplications": ["Automator"],
                }
            }
        ],
        "connectors": {},
        "workflowMetaData": {
            "applicationBundleID": "com.apple.finder",
            "applicationBundleIDsByPath": {"/System/Library/CoreServices/Finder.app": "com.apple.finder"},
            "applicationPath": "/System/Library/CoreServices/Finder.app",
            "applicationPaths": ["/System/Library/CoreServices/Finder.app"],
            "inputTypeIdentifier": "com.apple.Automator.fileSystemObject",
            "outputTypeIdentifier": "com.apple.Automator.nothing",
            "presentationMode": 15,
            "processesInput": 0,
            "serviceApplicationBundleID": "com.apple.finder",
            "serviceApplicationPath": "/System/Library/CoreServices/Finder.app",
            "serviceInputTypeIdentifier": "com.apple.Automator.fileSystemObject",
            "serviceOutputTypeIdentifier": "com.apple.Automator.nothing",
            "serviceProcessesInput": 0,
            "systemImageName": "NSActionTemplate",
            "useAutomaticInputType": 0,
            "workflowTypeIdentifier": "com.apple.Automator.servicesMenu"
        }
    }
    with open(os.path.join(contents_dir, "document.wflow"), "wb") as f:
        plistlib.dump(doc_wflow, f)

    # Refresh macOS Services menu cache
    subprocess.run(["/System/Library/CoreServices/pbs", "-update"],
                   stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    print(f"[OK] Finder Quick Action installed: {QUICK_ACTION_DIR}")
    print(f"     在访达右键任意文件 -> 快速操作 -> 「{QUICK_ACTION_NAME}」即可一键推送到手机！")


def cleanup_old_inbox(root_real, max_age_sec=86400):
    inbox_real = os.path.realpath(os.path.join(root_real, "_inbox"))
    if not os.path.isdir(inbox_real):
        return
    now = time.time()
    items = read_inbox()
    active_paths = set()
    kept_items = []
    for it in items:
        fp = safe_resolve(root_real, it.get("relPath", ""))
        ts_sec = (it.get("ts", 0) or 0) / 1000.0
        if fp and os.path.isfile(fp) and (now - ts_sec) < max_age_sec:
            kept_items.append(it)
            active_paths.add(fp)
        elif fp and os.path.commonpath([inbox_real, fp]) == inbox_real and os.path.isfile(fp):
            try:
                os.remove(fp)
            except OSError:
                pass
    if len(kept_items) != len(items):
        write_inbox(kept_items)

    # Also sweep orphaned files in _inbox not in active queue (>10 min old) or >24h old
    try:
        for name in os.listdir(inbox_real):
            fp = os.path.realpath(os.path.join(inbox_real, name))
            if os.path.commonpath([inbox_real, fp]) != inbox_real or not os.path.isfile(fp):
                continue
            try:
                age = now - os.path.getmtime(fp)
                if age >= max_age_sec or (fp not in active_paths and age >= 600):
                    os.remove(fp)
            except OSError:
                pass
    except OSError:
        pass


def start_inbox_cleaner_thread(root_real):
    def _loop():
        while True:
            try:
                cleanup_old_inbox(root_real, 86400)
            except Exception:
                pass
            time.sleep(3600)
    t = threading.Thread(target=_loop, daemon=True)
    t.start()


def run_server(cfg):
    ensure_tls_cert()
    root_real = os.path.realpath(cfg["root"])
    start_inbox_cleaner_thread(root_real)
    handler_cls = make_handler(cfg)
    httpd = ThreadingHTTPServer(("0.0.0.0", int(cfg["port"])), handler_cls)
    ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    ctx.minimum_version = ssl.TLSVersion.TLSv1_2
    ctx.load_cert_chain(certfile=CERT_PATH, keyfile=KEY_PATH)
    httpd.socket = ctx.wrap_socket(httpd.socket, server_side=True)

    print(f"MacDeck Hardened HTTPS File Server running on https://{get_lan_ip()}:{cfg['port']}")
    print(f"Share root : {cfg['root']}")
    print(f"Token      : {cfg['token']}")
    sys.stdout.flush()
    try:
        httpd.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        httpd.server_close()


def main():
    parser = argparse.ArgumentParser(description="MacDeck Hardened Companion File Server")
    parser.add_argument("--root", help="Shared root directory (default ~/MacDeckShare)")
    parser.add_argument("--port", type=int, help=f"Listen port (default {DEFAULT_PORT})")
    parser.add_argument("--reset-token", action="store_true", help="Regenerate pairing token")
    parser.add_argument("--show-token", action="store_true", help="Show current token & config")
    parser.add_argument("--install-launchagent", action="store_true", help="Install macOS LaunchAgent autostart")
    parser.add_argument("--uninstall-launchagent", action="store_true", help="Remove macOS LaunchAgent")
    parser.add_argument("--install-finder-action", action="store_true", help="Install Finder right-click Quick Action")
    parser.add_argument("--send", nargs="+", help="Push file(s) to connected phone inbox")
    args = parser.parse_args()

    script_abs = os.path.abspath(__file__)

    if args.uninstall_launchagent:
        uninstall_launchagent()
        return
    if args.send:
        push_files_to_inbox(args.send)
        return

    cfg = load_or_create_config(custom_root=args.root, custom_port=args.port, reset_token=args.reset_token)

    if args.install_finder_action:
        install_finder_quick_action(script_abs)
    if args.install_launchagent:
        install_launchagent(script_abs)
    if args.show_token or args.install_finder_action or args.install_launchagent:
        if args.show_token:
            lan = get_lan_ip()
            fp = get_cert_fingerprint()
            pair_uri = f"macdeck://pair?host={lan}&port={cfg['port']}&token={cfg['token']}&os=mac&fp={urllib.parse.quote(fp)}"
            print(f"HTTPS URL : https://{lan}:{cfg['port']}")
            print(f"Share Dir : {cfg['root']}")
            print(f"Token     : {cfg['token']}")
            print(f"Cert SHA256: {fp}")
            print(f"Pair URI  : {pair_uri}")
            try:
                if shutil.which("qrencode"):
                    subprocess.run(["qrencode", "-t", "ANSIUTF8", pair_uri], check=False)
            except Exception:
                pass
        return

    run_server(cfg)


if __name__ == "__main__":
    main()
