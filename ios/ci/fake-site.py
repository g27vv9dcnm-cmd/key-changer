"""自動テスト用の、にせの YouTube。GitHub の Mac の中だけで動かし、本物の YouTube にはつながない。

使い方: fake-site.py <証明書.pem> <鍵.pem>
"""
import http.server
import pathlib
import ssl
import sys

IOS = pathlib.Path(__file__).resolve().parent.parent
PAGE = (IOS / "ci/fake-site.html").read_bytes()
FILES = {
    "/picture.mp4": (IOS / "KeyChangerTests/Fixtures/picture-fragmented.mp4").read_bytes(),
    "/tone.mp4": (IOS / "KeyChangerTests/Fixtures/tone-fragmented.mp4").read_bytes(),
}
# 本物と同じように、ページの外から来たプログラムを厳しく禁じる
RULES = "script-src 'nonce-test'; worker-src 'self'; require-trusted-types-for 'script'"


class Site(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def do_GET(self):
        path = self.path.split("?")[0]
        if path == "/watch" and "app=m" not in self.path:
            self.reply(302, headers={"Location": self.path + "&app=m"})
        elif path == "/watch":
            self.reply(200, PAGE, "text/html; charset=utf-8", {"Content-Security-Policy": RULES})
        elif path in FILES:
            self.reply(200, FILES[path], "video/mp4")
        elif path == "/frame":
            self.reply(200, b"<p>frame", "text/html")
        else:
            self.reply(404)

    def reply(self, status, body=b"", kind="text/plain", headers={}):
        self.send_response(status)
        for name, value in {"Content-Type": kind, "Content-Length": str(len(body)), **headers}.items():
            self.send_header(name, value)
        self.end_headers()
        self.wfile.write(body)


server = http.server.ThreadingHTTPServer(("0.0.0.0", 443), Site)
context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
context.load_cert_chain(sys.argv[1], sys.argv[2])
server.socket = context.wrap_socket(server.socket, server_side=True)
server.serve_forever()
