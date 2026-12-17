#!/bin/bash
# ==============================================================================
# web.sh — a page that names its cloud, served on port 80
#
# The VM has no internet path, so nothing is installed: python3 is already on
# the Ubuntu image. The page shows the VM's private IP and the address the
# request came from, so a request across the VPN shows the other cloud's
# private IP.
# ==============================================================================

set -euo pipefail

mkdir -p /opt/vpn-lab

cat > /opt/vpn-lab/server.py <<'PY'
import socket
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

CLOUD = "${cloud}"
COLOR = "${color}"


def my_ip():
    s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    try:
        s.connect(("10.255.255.255", 1))
        return s.getsockname()[0]
    finally:
        s.close()


class Handler(BaseHTTPRequestHandler):
    def do_GET(self):
        ip = my_ip()
        peer = self.client_address[0]
        if self.path == "/text":
            body = f"{CLOUD} {ip} from {peer}\n"
            ctype = "text/plain"
        else:
            body = f"""<!DOCTYPE html>
<html><head><meta charset="utf-8"><title>Hello from {CLOUD}</title>
<style>
body {{ font-family: system-ui, sans-serif; background: #0f172a; color: #e2e8f0;
       display: flex; align-items: center; justify-content: center; height: 100vh; margin: 0; }}
.card {{ border-top: 8px solid {COLOR}; background: #1e293b; padding: 48px 64px;
        border-radius: 12px; text-align: center; }}
h1 {{ color: {COLOR}; font-size: 48px; margin: 0 0 16px; }}
p {{ font-size: 22px; margin: 8px 0; }}
</style></head>
<body><div class="card">
<h1>Hello from {CLOUD}</h1>
<p>This VM: {ip}</p>
<p>Request came from: {peer}</p>
</div></body></html>
"""
            ctype = "text/html"
        data = body.encode()
        self.send_response(200)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def log_message(self, fmt, *args):
        pass


ThreadingHTTPServer(("0.0.0.0", 80), Handler).serve_forever()
PY

cat > /etc/systemd/system/vpn-lab-web.service <<'UNIT'
[Unit]
Description=VPN lab web page
After=network-online.target

[Service]
ExecStart=/usr/bin/python3 /opt/vpn-lab/server.py
Restart=always

[Install]
WantedBy=multi-user.target
UNIT

systemctl daemon-reload
systemctl enable --now vpn-lab-web.service

touch /opt/vpn-lab/ready
