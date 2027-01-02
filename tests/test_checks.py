"""検査のプログラム(checks/)が、本当に見落としを見つけるかを確かめる。"""
import json
import re
import shutil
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


# ---------------------------------------------------------------- 廃止した機能と、付け替え待ち
LINK = "https://example.com/ok"
REMOVED = f'[[removed]]\nfeature = "リピート"\napproval = "{LINK}"\nmarks = ["RepeatPicker"]\n'
RETIRED = {"feature": "リピート", "reason": "使わない", "version": "0.5", "old_tests": ["RepeatTests.testRepeats"],
           "impact": "なし", "replacements": [], "approval": LINK}
WAITING = {"until": "段階 4", "reason": "調べる画面がまだない", "old_tests": ["OpenTests.testNotice"]}


def no_guard(form, fields, tests=()):
    """見張りのない行。form は retired(廃止)か waiting(付け替え待ち)"""
    lines = "".join(f"{key} = {json.dumps(value, ensure_ascii=False)}\n" for key, value in fields.items())
    return f'[[bug]]\ndate = 2026-12-25\nwhat = "戻る"\ncause = "早い"\ntests = {json.dumps(list(tests))}\n[bug.{form}]\n{lines}'


@pytest.mark.parametrize("ledger", [
    no_guard("retired", RETIRED),
    no_guard("retired", RETIRED | {"impact": "速さの操作も見張っていた", "replacements": [PYTHON]}),
    no_guard("waiting", WAITING),
])
def test_a_bug_without_a_guard_is_fine_when_the_reason_is_complete(project, ledger):
    assert check_bugs.problems(ledger, project, REMOVED) == []


@pytest.mark.parametrize("key", RETIRED)
@pytest.mark.parametrize("change", ["ない", "空"])
def test_a_retired_bug_needs_every_item(project, key, change):
    fields = {k: v for k, v in RETIRED.items() if k != key}
    if change == "空":
        fields[key] = " " if isinstance(RETIRED[key], str) else []
        if key == "replacements":  # 代わりが要らないのは、残す機能への影響が「なし」のときだけ
            fields["impact"] = "速さの操作も見張っていた"
    found = check_bugs.problems(no_guard("retired", fields), project, REMOVED)
    assert found and key in found[0]


@pytest.mark.parametrize("ledger,reason", [
    (no_guard("retired", RETIRED | {"impact": "ある", "replacements": ["tests/test_start.py::test_gone"]}), "テストがありません"),
    (no_guard("retired", RETIRED | {"feature": "キーの変更"}), "消した機能の一覧"),  # 残っている機能を、廃止とは書けない
    (no_guard("retired", RETIRED | {"approval": "聞いた"}), "approval"),
    (no_guard("retired", RETIRED, tests=[PYTHON]), "どちらか"),
    (no_guard("waiting", WAITING, tests=[PYTHON]), "どちらか"),
    (no_guard("retired", RETIRED) + "[bug.waiting]\n" + 'until = "4"\nreason = "x"\nold_tests = ["x"]\n', "どちらか"),
    (no_guard("retired", RETIRED | {"note": "x"}), "note"),
    *[(no_guard("waiting", {k: v for k, v in WAITING.items() if k != key}), key) for key in WAITING],
])
def test_a_wrong_reason_is_reported(project, ledger, reason):
    found = check_bugs.problems(ledger, project, REMOVED)
    assert found and reason in found[0]


@pytest.fixture
def app(tmp_path):
    (tmp_path / "ios/KeyChanger/Web").mkdir(parents=True)
    (tmp_path / "ios/KeyChanger/Panel.swift").write_text("struct Panel {}\n", "utf-8")
    (tmp_path / "ios/KeyChanger/PageScript.swift").write_text(
        'private static let shared = ["play-log", "mp4"]\nprivate static let parts = [\n    (page, shared + ["page-media"]),\n]\n', "utf-8")
    for name in ("play-log", "mp4", "page-media"):
        (tmp_path / f"ios/KeyChanger/Web/{name}.js").write_text("// x\n", "utf-8")
    return tmp_path


def test_removed_features_leave_no_trace(app):
    assert check_bugs.leftovers(REMOVED, app) == []


@pytest.mark.parametrize("file", ["ios/KeyChanger/Panel.swift", "ios/KeyChanger/Web/mp4.js"])
def test_a_trace_of_a_removed_feature_is_reported(app, file):
    (app / file).write_text("// 1\nlet x = RepeatPicker()\n", "utf-8")
    found = check_bugs.leftovers(REMOVED, app)
    assert len(found) == 1 and "リピート" in found[0] and f"{file}:2" in found[0]


def test_a_removed_file_is_reported_while_it_exists(app):
    (app / "ios/KeyChanger/RepeatPicker.swift").write_text("", "utf-8")
    assert "RepeatPicker.swift" in check_bugs.leftovers(REMOVED, app)[0]


@pytest.mark.parametrize("removed,reason", [
    (REMOVED.replace(LINK, ""), "approval"),
    (REMOVED.replace(LINK, "聞いた"), "approval"),
    (REMOVED.replace('["RepeatPicker"]', "[]"), "marks"),
    (REMOVED.replace('["RepeatPicker"]', '[" "]'), "marks"),  # 空の目印は、どのファイルにも当たってしまう
    (REMOVED.replace("リピート", ""), "feature"),
    (REMOVED + REMOVED, "2 回"),
    ("[[removed]\n", "読めません"),
])
def test_a_wrong_list_of_removed_features_is_reported(app, removed, reason):
    found = check_bugs.leftovers(removed, app)
    assert found and reason in found[0]


def test_page_files_match_the_list_in_the_app(app):
    assert check_bugs.page_files(app) == []
    (app / "ios/KeyChanger/Web/mp4.js").unlink()  # 名前だけ残ると、アプリは開いたとたんに落ちる
    (app / "ios/KeyChanger/Web/old.js").write_text("", "utf-8")
    found = check_bugs.page_files(app)
    assert len(found) == 2 and "mp4" in found[0] and "old" in found[1]


def test_page_files_are_not_checked_against_an_empty_list(app):
    (app / "ios/KeyChanger/PageScript.swift").write_text("// 書き方が変わった\n", "utf-8")
    assert "読み取れません" in check_bugs.page_files(app)[0]


def test_bugs_without_a_guard_are_counted_out_loud(project):
    ledger = BUG.format(PYTHON) + no_guard("retired", RETIRED) + no_guard("waiting", WAITING) * 2
    assert check_bugs.summary(ledger) == "台帳の不具合 4 件: 見張りのテストあり 1、廃止 1、付け替え待ち 2"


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


def test_gate_stays_closed_while_a_bug_waits_for_its_guard():
    ledger = BUG.format(PYTHON) + no_guard("waiting", WAITING)
    found = gate.waiting(ledger)
    assert len(found) == 1 and "2 件目" in found[0] and "段階 4" in found[0]
    assert gate.waiting(BUG.format(PYTHON) + no_guard("retired", RETIRED)) == []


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


@pytest.fixture
def gate_command(tmp_path):
    """本物の検問を、別の台帳で動かす。本物の台帳に付け替え待ちがある間は、本物の検問は開かない"""
    (tmp_path / "checks").mkdir()
    for name in ("gate.py", "check_bugs.py"):
        shutil.copy(ROOT / "checks" / name, tmp_path / "checks")

    def start(ledger, lines):
        (tmp_path / "checks/bugs.toml").write_text(ledger, "utf-8")
        return run(str(tmp_path / "checks/gate.py"), stdin=lines)
    return start


def test_gate_command_reads_one_result_per_line(gate_command):
    lines = "\n".join(json.dumps(c) for c in ALL_GREEN)
    assert gate_command(BUG.format(PYTHON), lines).returncode == 0
    closed = gate_command(BUG.format(PYTHON), "")
    assert closed.returncode == 1 and "::error::" in closed.stdout


def test_gate_command_reads_the_ledger_too(gate_command):
    closed = gate_command(no_guard("waiting", WAITING), "\n".join(json.dumps(c) for c in ALL_GREEN))
    assert closed.returncode == 1 and "付け替え待ち" in closed.stdout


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
