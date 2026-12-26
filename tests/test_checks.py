"""検査のプログラム(checks/)が、本当に見落としを見つけるかを確かめる。"""
import json
import re
import subprocess
import sys

import pytest

from conftest import ROOT

sys.path.insert(0, str(ROOT / "checks"))
import check_bugs  # noqa: E402
import gate  # noqa: E402


# ---------------------------------------------------------------- 不具合の台帳
BUG = '[[bug]]\ndate = 2026-12-25\nwhat = "落ちる"\ncause = "早く作りすぎた"\ntests = ["{}"]\n'
SWIFT = "ios/AppTests/OpenTests.swift::OpenTests.testOpens"
PYTHON = "tests/test_start.py::test_starts"


@pytest.fixture
def project(tmp_path):
    (tmp_path / "ios/AppTests").mkdir(parents=True)
    (tmp_path / "ios/AppTests/OpenTests.swift").write_text(
        "final class OpenTests: XCTestCase {\n    func testOpens() {}\n}\n"
        "final class OtherTests: XCTestCase {\n    func testOther() async throws {}\n}\n", "utf-8")
    (tmp_path / "tests").mkdir()
    (tmp_path / "tests/test_start.py").write_text("def test_starts():\n    pass\n", "utf-8")
    return tmp_path


@pytest.mark.parametrize("test", [SWIFT, PYTHON, "ios/AppTests/OpenTests.swift::OtherTests.testOther"])
def test_a_bug_with_an_existing_test_is_fine(project, test):
    assert check_bugs.problems(BUG.format(test), project) == []


@pytest.mark.parametrize("ledger,reason", [
    ("", "1 件もありません"),
    ('[[bug]]\ndate = 2026-12-25\nwhat = "落ちる"\ncause = "早い"\n', "tests"),
    ('[[bug]]\ndate = 2026-12-25\nwhat = "落ちる"\ncause = "早い"\ntests = []\n', "tests"),
    ('[[bug]]\ndate = 2026-12-25\nwhat = "落ちる"\ncause = " "\ntests = ["tests/test_start.py::test_starts"]\n', "cause"),
    (BUG.format("ios/AppTests/NoFile.swift::OpenTests.testOpens"), "ファイルがありません"),
    (BUG.format("ios/AppTests/OpenTests.swift::OpenTests.testOpen"), "テストがありません"),
    (BUG.format("ios/AppTests/OpenTests.swift::OtherTests.testOpens"), "テストがありません"),
    (BUG.format("tests/test_start.py::test_start"), "テストがありません"),
    (BUG.format("tests/test_start.py"), "書き方"),
    ("[[bug]\n", "読めません"),
])
def test_a_bug_nobody_watches_is_reported(project, ledger, reason):
    found = check_bugs.problems(ledger, project)
    assert found and reason in found[0]


XCODE = "2026-12-25T12:24:24Z Test Case '-[AppTests.OpenTests testOpens]' {} (0.003 seconds).\n"


@pytest.mark.parametrize("test,log", [
    (SWIFT, "noise\n" + XCODE.format("passed")),
    (PYTHON, "tests/test_start.py::test_starts PASSED                     [ 10%]\n"),
    (PYTHON, "tests/test_start.py::test_starts[a b] PASSED [ 10%]\ntests/test_start.py::test_starts[c] PASSED [ 20%]\n"),
])
def test_watching_tests_that_passed_are_fine(project, test, log):
    assert check_bugs.not_passed(BUG.format(test), test.rsplit("/", 1)[0], log) == []


@pytest.mark.parametrize("test,log", [
    (SWIFT, "動いていない"),
    (SWIFT, XCODE.format("skipped")),
    (SWIFT, XCODE.format("failed")),
    (SWIFT, XCODE.format("passed") + XCODE.format("failed")),
    (SWIFT, XCODE.format("passed").replace("testOpens", "testOpensAll")),
    (SWIFT, XCODE.format("passed").replace("OpenTests", "OtherTests")),
    (PYTHON, "tests/test_start.py::test_starts SKIPPED (ffmpeg not installed) [ 10%]\n"),
    (PYTHON, "tests/test_start.py::test_starts[a] PASSED [ 10%]\ntests/test_start.py::test_starts[b] SKIPPED (x) [ 20%]\n"),
    (PYTHON, "tests/test_start.py::test_starts_again PASSED [ 10%]\n"),
])
def test_watching_tests_that_did_not_pass_are_reported(project, test, log):
    assert test in check_bugs.not_passed(BUG.format(test), test.rsplit("/", 1)[0], log)[0]


def test_only_tests_of_the_given_folder_are_expected():
    assert check_bugs.not_passed(BUG.format(SWIFT), "tests", "") == []


def run(*args, stdin=None):
    return subprocess.run([sys.executable, *args], cwd=ROOT, capture_output=True, encoding="utf-8", input=stdin)


def test_the_real_ledger_has_a_test_for_every_bug():
    result = run("checks/check_bugs.py")
    assert result.returncode == 0, result.stdout


def test_the_command_fails_when_a_watching_test_did_not_run(tmp_path):
    log = tmp_path / "empty.log"
    log.write_text("", "utf-8")
    result = run("checks/check_bugs.py", "--passed", str(log), "--in", "tests")
    assert result.returncode == 1 and "::error::" in result.stdout


# ---------------------------------------------------------------- 配る前の検問
def checked(name, conclusion="success", id=1, status="completed", app="github-actions"):
    return {"id": id, "name": name, "status": status, "conclusion": conclusion, "app": {"slug": app}}


ALL_GREEN = [checked(name) for name in gate.REQUIRED]


def test_gate_opens_only_when_everything_passed():
    assert gate.blockers(ALL_GREEN) == []


@pytest.mark.parametrize("name", gate.REQUIRED)
@pytest.mark.parametrize("change,reason", [
    (lambda name: [], "まだ検査していません"),
    (lambda name: [checked(name, None, status="in_progress")], "終わっていません"),
    (lambda name: [checked(name, "failure")], "合格していません"),
    (lambda name: [checked(name, "cancelled")], "合格していません"),
    (lambda name: [checked(name, "skipped")], "合格していません"),
    (lambda name: [checked(name, "neutral")], "合格していません"),
    (lambda name: [checked(name, app="someone-else")], "まだ検査していません"),
    (lambda name: [checked(name, "failure", id=9), checked(name, id=8)], "合格していません"),
])
def test_gate_stays_closed_otherwise(name, change, reason):
    found = gate.blockers([c for c in ALL_GREEN if c["name"] != name] + change(name))
    assert len(found) == 1 and name in found[0] and reason in found[0]


def test_gate_looks_at_the_newest_result():
    name = gate.REQUIRED[0]
    assert gate.blockers(ALL_GREEN[1:] + [checked(name, id=9), checked(name, "failure", id=8)]) == []


def test_gate_command_reads_one_result_per_line():
    lines = "\n".join(json.dumps(c) for c in ALL_GREEN)
    assert run("checks/gate.py", stdin=lines).returncode == 0
    closed = run("checks/gate.py", stdin="")
    assert closed.returncode == 1 and "::error::" in closed.stdout


def jobs(workflow):
    """自動テストの手順書から、結果に付く名前(仕事の名前と、機械の種類)を取り出す"""
    text = (ROOT / ".github/workflows" / workflow).read_text("utf-8")
    names = []
    for job, body in re.findall(r"(?ms)^  ([\w-]+):\n(.*?)(?=^  [\w-]+:\n|\Z)", text.split("\njobs:\n")[1]):
        machines = re.search(r"os: \[(.+)\]", body)
        names += [f"{job} ({os})" for os in machines[1].split(", ")] if machines else [job]
    return names


def test_gate_requires_every_automatic_check():
    assert sorted(gate.REQUIRED) == sorted(jobs("ios.yml") + jobs("checks.yml"))


def test_upload_waits_for_the_gate():
    text = (ROOT / ".github/workflows/testflight.yml").read_text("utf-8")
    assert jobs("testflight.yml") == ["gate", "upload"]
    assert "python3 checks/gate.py" in text and re.search(r"(?m)^  upload:\n    needs: gate$", text)


@pytest.mark.parametrize("workflow", ["ios.yml", "checks.yml"])
def test_checks_run_on_the_very_commit_that_is_delivered(workflow):
    # 何も書かないと、GitHub は「取り込んだあとの形」を検査する。配るのは枝の先頭そのものなので、そちらを検査する。
    text = (ROOT / ".github/workflows" / workflow).read_text("utf-8")
    assert text.count("actions/checkout@") == text.count("ref: ${{ github.event.pull_request.head.sha || github.sha }}") > 0


# ---------------------------------------------------------------- 画面のテストが始まらなかったとき
NOT_STARTED = 'echo "Runner encountered an error (The test runner failed to initialize for UI testing.)" >&2; exit 65'
PASSED = """echo "Test Case '-[OpenPageTests testOpens]' passed (1.0 seconds)."; exit 0"""
FAILED = """echo "Test Case '-[OpenPageTests testOpens]' failed (1.0 seconds)."; exit 65"""


def operate(tmp_path, *results):
    """手順書の「画面から操作する」を、にせの xcodebuild で動かす。results は、1 回目、2 回目…の結果。終了の番号と、始めた回数を返す。"""
    text = (ROOT / ".github/workflows/ios.yml").read_text("utf-8")
    step = re.search(r"(?ms)^      - name: 画面から操作する\n.*?^        run: \|\n(.*?)(?=^      - )", text)[1]
    tries = "".join(f"  {n}) {result} ;;\n" for n, result in enumerate(results, 1))
    fake = tmp_path / "xcodebuild"
    fake.write_text(f'#!/bin/bash\necho "$1" >> tries\ncase $(grep -c . tries) in\n{tries}esac\nexit 99\n', "utf-8")
    fake.chmod(0o755)
    env = {"PATH": f"{tmp_path}:/usr/bin:/bin", "TEST_RUNNER_SHOTS": str(tmp_path / "shots"), "UDID": "x", "LANG": "C.UTF-8"}
    done = subprocess.run(["bash", "-e", "-c", step], cwd=tmp_path, env=env, capture_output=True, text=True)
    return done.returncode, len((tmp_path / "tries").read_text().split())


def test_ui_tests_start_again_when_none_could_start(tmp_path):
    assert operate(tmp_path, NOT_STARTED, PASSED) == (0, 2)


def test_ui_tests_that_never_start_are_a_failure(tmp_path):
    code, tries = operate(tmp_path, NOT_STARTED, NOT_STARTED)
    assert code != 0 and tries == 2


@pytest.mark.parametrize("result", [FAILED, FAILED.replace("; exit", "; " + NOT_STARTED.split(";")[0] + "; exit"), "exit 70"])
def test_failed_ui_tests_are_not_tried_again(tmp_path, result):
    code, tries = operate(tmp_path, result, PASSED)
    assert code != 0 and tries == 1


def test_ui_tests_do_not_film_the_screen():
    """何も書かないと、XcodeGen は、画面のテストの間ずっと動画を撮る設定にする。遅い Mac では、それだけで時間切れになる。写真は、テストが自分で残す"""
    text = (ROOT / "ios/project.yml").read_text("utf-8")
    scheme = re.search(r"(?ms)^  KeyChangerUI:\n(.*?)(?=^  \S)", text)[1]
    assert re.search(r"(?m)^      captureScreenshotsAutomatically: false\b", scheme)


# ---------------------------------------------------------------- テストに使う iPhone
def runtime(name, version, *phones, platform="iOS"):
    return {"identifier": name, "platform": platform, "version": version, "isAvailable": True,
            "supportedDeviceTypes": [{"identifier": phone, "name": phone.replace("-", " "), "productFamily": "iPhone"} for phone in phones]}


@pytest.mark.parametrize("runtimes,chosen", [
    ([runtime("iOS-26-5", "26.5", "iPhone-17"), runtime("iOS-27-2", "27.2", "iPhone-17", "iPhone-11")], "iPhone-11 iOS-27-2"),
    # 折りたたみの iPhone には画面が 2 つあり、画像を撮る命令がどちらか選べずに止まる
    ([runtime("iOS-27-2", "27.2", "iPhone-11"), runtime("iOS-27-2-Duo", "27.2", "iPhone-Duo")], "iPhone-11 iOS-27-2"),
    ([runtime("iOS-27-2", "27.2", "iPhone-11", "iPhone-Duo")], "iPhone-11 iOS-27-2"),
    # ほかになければ、あるものを使う
    ([runtime("iOS-27-2-Duo", "27.2", "iPhone-Duo")], "iPhone-Duo iOS-27-2-Duo"),
])
def test_tests_use_an_ordinary_iphone(tmp_path, runtimes, chosen):
    (tmp_path / "runtimes.json").write_text(json.dumps({"runtimes": runtimes}), "utf-8")
    (tmp_path / "xcodebuild").write_text("#!/bin/bash\n", "utf-8")
    (tmp_path / "xcrun").write_text(
        '#!/bin/bash\ncase "$*" in\n  *show-sdk-version*) echo 27.2 ;;\n  "simctl list runtimes"*) cat runtimes.json ;;\n'
        '  "simctl create"*) echo "$4 $5" > created; echo ID ;;\nesac\n', "utf-8")
    for name in ("xcodebuild", "xcrun"):
        (tmp_path / name).chmod(0o755)
    env = {"PATH": f"{tmp_path}:/usr/bin:/bin", "GITHUB_ENV": str(tmp_path / "env")}
    subprocess.run([ROOT / "ios/ci/boot-simulator.sh"], cwd=tmp_path, env=env, check=True, capture_output=True)
    assert (tmp_path / "created").read_text().strip() == chosen
    assert (tmp_path / "env").read_text() == "UDID=ID\n"
