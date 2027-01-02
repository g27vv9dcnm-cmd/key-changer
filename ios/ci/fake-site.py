"""自動テスト用の、にせのサイト。GitHub の Mac の中だけで動かし、本物の YouTube や Google にはつながない。

使い方: fake-site.py <証明書.pem> <鍵.pem> [番号。書かなければ 443]  (起動は start-fake-site.sh がまとめて行う)

  m.youtube.com・www.youtube.com … ホーム(/)、言葉で探した結果(/results)、動画のページ(fake-site.html)、ほかのページに埋め込む動画(/embed/番号)
  media.test                     … 音のファイル(/media/…)と、それを 1 つ鳴らすページ(/play?src=…)。/silent は、1 分間、返事をしない
  blog.test                      … 音声や埋め込みの動画があるブログ(fake-blog.html)
  www.google.com                 … 言葉で探したときの結果
"""
import array
import http.server
import io
import math
import pathlib
import re
import ssl
import sys
import time
import urllib.parse
import wave

CI = pathlib.Path(__file__).resolve().parent
FIXTURES = CI.parent / "KeyChangerTests/Fixtures"
KINDS = {".mp4": "video/mp4", ".m4s": "video/mp4", ".m4a": "audio/mp4", ".mp3": "audio/mpeg", ".ts": "video/mp2t", ".wav": "audio/wav",
         ".m3u8": "application/vnd.apple.mpegurl", ".bin": "application/octet-stream", ".js": "text/javascript; charset=utf-8"}
# 本物と同じように、ページの外から来たプログラムを厳しく禁じる
RULES = "script-src 'nonce-test'; worker-src 'self'; require-trusted-types-for 'script'"
HTML = "text/html; charset=utf-8"


def make_wave():
    """0〜6 秒が 440Hz、6〜12 秒が 660Hz の音。ほかの見本(media フォルダ)と同じ中身"""
    rate, sound = 44100, array.array("h")
    for i in range(12 * rate):
        value = round(11800 * math.sin(2 * math.pi * (440 if i < 6 * rate else 660) * i / rate))
        sound.extend((value, value))
    file = io.BytesIO()
    with wave.open(file, "wb") as out:
        out.setparams((2, 2, rate, 0, "NONE", ""))
        out.writeframes(sound.tobytes())
    return file.getvalue()


def load_files():
    files = {"/picture.mp4": FIXTURES / "picture-fragmented.mp4", "/tone.mp4": FIXTURES / "tone-fragmented.mp4", "/fake-decoder.js": CI / "fake-decoder.js"}
    files |= {"/" + path.relative_to(CI).as_posix(): path for path in (CI / "media").rglob("*") if path.is_file()}
    found = {name: (path.read_bytes(), KINDS[path.suffix]) for name, path in files.items()}
    found["/media/tone.wav"] = (make_wave(), KINDS[".wav"])
    # 終わりに曲名などの情報(APE と ID3)が付いた mp3
    song, kind = found["/media/cbr.mp3"]
    found["/media/tagged.mp3"] = (song + b"APETAGEX" + bytes(40000) + b"TAG" + bytes(125), kind)
    # 終わりの印がない一覧は、生放送になる
    body, kind = found["/media/ts/index.m3u8"]
    found["/media/ts/live.m3u8"] = (body.replace(b"#EXT-X-ENDLIST", b""), kind)
    return found


def asked_word(query, name):
    """探している言葉。ページの中に書くので、印(< > &)は除く"""
    return re.sub(r"[<>&]", "", urllib.parse.parse_qs(query).get(name, [""])[0])


def youtube_page(title):
    """動画のない YouTube のページ。見つけた動画へのリンクが 1 つある"""
    return (f'<!doctype html><meta charset="utf-8"><meta name="viewport" content="width=device-width"><title>{title}</title>'
            f'<body style="font:18px sans-serif"><p>{title}<p style="padding:16px 0"><a href="/watch?v=NNNNNNNNNNN">見つけた動画へ</a>'
            '<script src="/fake-decoder.js"></script>').encode()


class Site(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    files = load_files()

    def do_GET(self):
        path, _, query = self.path.partition("?")
        host = self.headers.get("Host", "").split(":")[0]
        if path == "/media/radio.mp3":
            self.send_radio()
        elif path == "/silent":
            time.sleep(60)  # 返事をしない相手
            self.close_connection = True
        elif path in self.files:
            self.reply_file(*self.files[path])
        elif host == "media.test" and path in ("/play", "/empty"):
            self.reply(200, (CI / "fake-player.html").read_bytes(), HTML)
        elif host == "blog.test" and path in ("/", "/embed", "/second"):
            self.reply(200, (CI / "fake-blog.html").read_bytes(), HTML)
        elif host == "www.google.com" and path == "/search":
            text = asked_word(query, "q")
            self.reply(200, f'<!doctype html><meta name="viewport" content="width=device-width"><title>{text} - 検索</title>'
                            f'<p>「{text}」の検索結果<p><a href="https://blog.test/">テストのブログへ</a>'.encode(), HTML)
        elif host.endswith("youtube.com") and path == "/":
            self.reply(200, youtube_page("YouTube のホーム"), HTML)
        elif host.endswith("youtube.com") and path == "/results":
            self.reply(200, youtube_page(f"「{asked_word(query, 'search_query')}」の検索結果"), HTML)
        elif host.endswith("youtube.com") and path.startswith("/embed/"):
            self.reply(200, (CI / "fake-site.html").read_bytes(), HTML, {"Content-Security-Policy": RULES})
        elif path == "/watch" and "app=m" not in query:
            self.reply(302, headers={"Location": self.path + "&app=m"})
        elif path == "/watch":
            self.reply(200, (CI / "fake-site.html").read_bytes(), HTML, {"Content-Security-Policy": RULES})
        elif path == "/frame":
            self.reply(200, b"<p>frame", "text/html")
        else:
            self.reply(404)

    def send_radio(self):
        """終わりのない、ラジオのような音。長さを伝えず、鳴る速さに合わせて送り続ける"""
        data, second = self.files["/media/cbr.mp3"][0][512:], 12000  # 1 秒は 96kbps で 12000 バイト
        self.send_response(200)
        self.send_header("Content-Type", KINDS[".mp3"])
        self.send_header("Connection", "close")
        self.end_headers()
        self.close_connection = True
        try:
            self.wfile.write(data[:second * 5])
            for i in range(5, 120):
                start = i * second % (len(data) - second)
                self.wfile.write(data[start:start + second])
                time.sleep(1)
        except OSError:
            pass  # 聴くのをやめた

    def reply_file(self, data, kind):
        """「何バイト目から何バイト目まで」と頼まれたら、そこだけを返す"""
        asked = re.fullmatch(r"bytes=(\d+)-(\d*)", self.headers.get("Range", ""))
        if not asked:
            self.reply(200, data, kind, {"Accept-Ranges": "bytes"})
            return
        first, last = int(asked[1]), min(int(asked[2] or len(data)), len(data) - 1)
        if first > last:
            self.reply(416, headers={"Content-Range": f"bytes */{len(data)}"})
            return
        self.reply(206, data[first:last + 1], kind, {"Accept-Ranges": "bytes", "Content-Range": f"bytes {first}-{last}/{len(data)}"})

    def reply(self, status, body=b"", kind="text/plain", headers={}):
        self.send_response(status)
        for name, value in {"Content-Type": kind, "Content-Length": str(len(body)), **headers}.items():
            self.send_header(name, value)
        self.end_headers()
        self.wfile.write(body)


class Server(http.server.ThreadingHTTPServer):
    request_queue_size = 128  # 一度にたくさん頼まれても、受け付けを断らない

    def finish_request(self, request, client_address):
        # 暗号のあいさつは、相手ごとの係(スレッド)で行う。受け付けの係で行うと、つないだまま黙っている相手が
        # 1 つあるだけで、ほかのすべての返事が止まる(iPhone は、先につないでおくだけの通信を作ることがある)
        request.settimeout(120)
        request.do_handshake()
        super().finish_request(request, client_address)


if __name__ == "__main__":
    server = Server(("0.0.0.0", int(sys.argv[3]) if len(sys.argv) > 3 else 443), Site)
    context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    context.load_cert_chain(sys.argv[1], sys.argv[2])
    server.socket = context.wrap_socket(server.socket, server_side=True, do_handshake_on_connect=False)
    server.serve_forever()
