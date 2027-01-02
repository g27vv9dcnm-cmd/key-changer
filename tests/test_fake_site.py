"""iPhone 版の自動検査で使う、にせのサイト(ios/ci/fake-site.py)のテスト"""
import http.client
import pathlib
import shutil
import socket
import ssl
import subprocess
import sys
import time

import pytest

SITE = pathlib.Path(__file__).resolve().parent.parent / "ios/ci/fake-site.py"


@pytest.fixture
def port(tmp_path):
    if not shutil.which("openssl"):
        pytest.skip("証明書を作る道具(openssl)がない")
    key, cert = tmp_path / "site.key", tmp_path / "site.pem"
    subprocess.run(["openssl", "req", "-x509", "-newkey", "rsa:2048", "-nodes", "-keyout", key, "-out", cert, "-days", "1", "-subj", "/CN=test"],
                   check=True, capture_output=True)
    with socket.socket() as free:
        free.bind(("127.0.0.1", 0))
        number = free.getsockname()[1]
    site = subprocess.Popen([sys.executable, SITE, cert, key, str(number)], stderr=subprocess.DEVNULL)
    try:
        for _ in range(100):
            try:
                socket.create_connection(("127.0.0.1", number), timeout=1).close()
                break
            except OSError:
                time.sleep(0.1)
        yield number
    finally:
        site.kill()
        site.wait()


def ask(port, path, host="media.test"):
    page = http.client.HTTPSConnection("127.0.0.1", port, timeout=5, context=ssl._create_unverified_context())
    page.request("GET", path, headers={"Host": host})
    reply = page.getresponse()
    return reply.status, reply.read()


def test_answers_while_another_client_stays_silent(port):
    """iPhone は、先につないでおくだけの通信を作ることがある。それが黙っていても、ほかの返事を止めない"""
    assert ask(port, "/media/split/master.m3u8")[0] == 200
    with socket.create_connection(("127.0.0.1", port)):
        time.sleep(0.2)
        status, body = ask(port, "/media/split/master.m3u8")
    assert status == 200
    assert body.startswith(b"#EXTM3U")


def test_pages_watch_the_decoder(port):
    """動画のページとブログが、音を波に戻す部品の見張り(fake-decoder.js)を読み込める"""
    assert ask(port, "/fake-decoder.js")[0] == 200
    for name in ("fake-site.html", "fake-blog.html"):
        assert 'src="/fake-decoder.js"' in (SITE.parent / name).read_text(encoding="utf-8")


def test_sample_movie_is_light(port):
    """仮の動画は、1 秒に 5 コマまで。コマが替わるたびに画面を描き直すので、多いと、遅い Mac では画面のテストが時間切れになる"""
    movie = ask(port, "/picture.mp4")[1]
    tables = [part[4:8] for part in movie.split(b"trun")[1:]]  # 細切れごとの表。4 バイト目からがコマの数
    assert 0 < sum(int.from_bytes(count, "big") for count in tables) <= 12 * 5


def test_youtube_has_a_home_and_search_results(port):
    """アプリは、初めに YouTube のホームを開き、言葉は YouTube の中で探す。見つけた動画へも進める"""
    status, body = ask(port, "/", host="m.youtube.com")
    assert status == 200 and "YouTube のホーム" in body.decode()
    status, body = ask(port, "/results?search_query=abc%20def%3Cb%3E", host="m.youtube.com")
    page = body.decode()
    assert status == 200 and "「abc defb」の検索結果" in page, "探した言葉が、そのまま出ない"
    assert 'href="/watch?v=' in page and 'src="/fake-decoder.js"' in page
    assert ask(port, "/", host="media.test")[0] == 404, "ほかの名前でも、ホームが出てしまう"
