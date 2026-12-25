"""実験用のサイト。page.test(ふつうのページ)、cdn.test(別の場所にあるファイル。許可なし)、cors.test(別の場所。許可あり)を1つで受け持つ。"""
import http.server
import pathlib
import re
import ssl
import sys

ROOT = pathlib.Path(__file__).resolve().parent
KINDS = {".mp4": "video/mp4", ".m4s": "video/mp4", ".m4a": "audio/mp4", ".mp3": "audio/mpeg", ".ts": "video/mp2t",
         ".m3u8": "application/vnd.apple.mpegurl", ".js": "text/javascript", ".html": "text/html; charset=utf-8"}


class Site(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def do_GET(self):
        host, path = self.headers.get("Host", "").split(":")[0], self.path.split("?")[0]
        file = (ROOT / path.lstrip("/")).resolve()
        if ROOT not in file.parents or not file.is_file():
            return self.reply(404, b"")
        data, headers = file.read_bytes(), {"Content-Type": KINDS.get(file.suffix, "application/octet-stream"), "Accept-Ranges": "bytes"}
        if host == "cors.test":
            headers["Access-Control-Allow-Origin"] = "*"
        if file.name == "strict.html":
            headers["Content-Security-Policy"] = "script-src 'self'; worker-src 'self'; connect-src 'self'"
        wanted = re.match(r"bytes=(\d+)-(\d*)", self.headers.get("Range", ""))
        if not wanted:
            return self.reply(200, data, headers)
        first, last = int(wanted[1]), min(int(wanted[2] or len(data) - 1), len(data) - 1)
        headers["Content-Range"] = f"bytes {first}-{last}/{len(data)}"
        self.reply(206, data[first:last + 1], headers)

    do_HEAD = do_GET

    def reply(self, status, body, headers={}):
        self.send_response(status)
        for name, value in {**headers, "Content-Length": str(len(body))}.items():
            self.send_header(name, value)
        self.end_headers()
        if self.command != "HEAD":
            self.wfile.write(body)


server = http.server.ThreadingHTTPServer(("0.0.0.0", 443), Site)
context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
context.load_cert_chain(sys.argv[1], sys.argv[2])
server.socket = context.wrap_socket(server.socket, server_side=True)
server.serve_forever()
