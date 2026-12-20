#!/usr/bin/env python3
"""
Local UDP log receiver for MacScreenShare420.
Listens on UDP 0.0.0.0:15909 and writes client logs to ./client_debug.log
so both you and Gemini can inspect them directly.
"""
import datetime
import os
import socket
import sys

PORT = int(sys.argv[1]) if len(sys.argv) > 1 else 15909
LOG_PATH = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "client_debug.log")

sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
sock.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
sock.bind(("0.0.0.0", PORT))

print(f"[log_receiver] Listening on UDP :{PORT} -> {LOG_PATH}", flush=True)
with open(LOG_PATH, "a", encoding="utf-8", buffering=1) as f:
    f.write(f"\n=== Session started {datetime.datetime.now().isoformat()} ===\n")
    while True:
        data, addr = sock.recvfrom(4096)
        text = data.decode("utf-8", errors="replace").rstrip("\r\n")
        ts = datetime.datetime.now().strftime("%H:%M:%S.%f")[:-3]
        line = f"{ts} ({addr[0]}) {text}"
        print(line, flush=True)
        f.write(line + "\n")
