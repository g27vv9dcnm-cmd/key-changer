"""不具合の台帳(bugs.toml)を調べ、見張るテストのない不具合が 1 件でもあれば失敗する。
見張りがなくてよいのは、機能ごと消したとき(廃止)と、その機能がまだなく、あとの版で見張りを付けるときだけ。
消した機能の一覧(removed.toml)の機能が、アプリに残っていないかと、あとの版で移すテストの一覧(later.toml)も調べる。

  python3 checks/check_bugs.py                               台帳に書かれたテストが本当にあるか
  python3 checks/check_bugs.py --passed 記録 --in フォルダ   そのフォルダのテストが、実際に動いて合格したか
"""
import argparse
import re
import sys
import tomllib
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
LEDGER = ROOT / "checks/bugs.toml"
REMOVED = ROOT / "checks/removed.toml"
LATER = ROOT / "checks/later.toml"
APP = "ios/KeyChanger"

# 廃止の行に、かならず書くこと。1 つでも空なら合格しない
RETIRED = {"feature": "廃止する機能", "reason": "理由", "version": "廃止した版", "old_tests": "見張っていたテストの名前",
           "impact": "残す機能への影響。なければ「なし」", "replacements": "影響があるときの、代わりのテスト", "approval": "本人の承認へのリンク"}


def problems(ledger: str, root: Path, removed: str = "", later: str = "") -> list[str]:
    """台帳の書きもれと、存在しないテストを探す"""
    try:
        bugs = tomllib.loads(ledger).get("bug", [])
    except tomllib.TOMLDecodeError as error:
        return [f"台帳を読めません: {error}"]
    if not bugs:
        return ["台帳に不具合が 1 件もありません"]
    features = {item.get("feature") for item in tomllib.loads(removed).get("removed", [])}
    listed = {test for group in tomllib.loads(later).get("later", []) for test in group.get("tests") or []}
    found = []
    for number, bug in enumerate(bugs, 1):
        name = f"{number} 件目「{bug.get('what', '')}」"
        if "retired" in bug and (bug.get("tests") or bug.get("later")):
            found.append(f"{name}: 見張りのテスト(tests・later)と、廃止(retired)は、どちらか 1 つだけ書きます")
        needed = ["date", "what", "cause"] + (["tests"] if not bug.get("later") and "retired" not in bug else [])
        found += [f"{name}: {item} が書かれていません" for item in needed if is_empty(bug.get(item))]
        if "retired" in bug:
            found += [f"{name}: {reason}" for reason in not_retired(bug["retired"], features)]
        found += [f"{name}: あとの版で移すテストの一覧(later.toml)にありません: {test}" for test in bug.get("later") or [] if test not in listed]
        found += [f"{name}: {reason}" for test in guards(bug) if (reason := missing(test, root))]
    return found


def is_empty(value) -> bool:
    return not str(value or "").strip()


def not_retired(fields: dict, features: set) -> list[str]:
    """廃止の行の、書きもれ"""
    empty = [key for key in RETIRED if is_empty(fields.get(key))]
    if fields.get("impact") == "なし" and fields.get("replacements") == []:
        empty.remove("replacements")
    found = [f"retired の {key}({RETIRED[key]})が書かれていません" for key in empty]
    found += [f"retired に、知らない項目があります: {key}" for key in fields if key not in RETIRED]
    if not found:
        if fields["feature"] not in features:
            found.append(f"消した機能の一覧(removed.toml)にない機能は、廃止にできません: {fields['feature']}")
        if not is_link(fields["approval"]):
            found.append("retired の approval が、リンクではありません")
    return found


def is_link(text) -> bool:
    return bool(re.fullmatch(r"https://\S+", str(text)))


def guards(bug: dict) -> list[str]:
    """その不具合のために、合格していなければならないテスト"""
    return (bug.get("tests") or []) + (bug.get("retired", {}).get("replacements") or [])


def coming(later: str, root: Path) -> list[str]:
    """あとの版で移すテストの一覧の書きもれと、もう移し終えたのに残っている名前"""
    try:
        groups = tomllib.loads(later).get("later", [])
    except tomllib.TOMLDecodeError as error:
        return [f"あとの版で移すテストの一覧を読めません: {error}"]
    found, seen = [], set()
    for number, group in enumerate(groups, 1):
        name = f"あとの版で移すテスト {number}「{group.get('step', '')}」"
        found += [f"{name}: {item} が書かれていません" for item in ("step", "why", "tests") if is_empty(group.get(item))]
        for test in group.get("tests") or []:
            if not re.fullmatch(r"\S+::\S+", test):
                found.append(f"{name}: テストの書き方が「ファイル::名前」ではありません: {test}")
            elif test in seen:
                found.append(f"{name}: 2 回書かれています: {test}")
            elif missing(test, root) is None:
                found.append(f"{name}: もうあります。一覧から消し、台帳の later から tests へ移します: {test}")
            seen.add(test)
    return found


def leftovers(removed: str, root: Path) -> list[str]:
    """消した機能の一覧の書きもれと、アプリに残っている、消したはずの機能の目印"""
    try:
        items = tomllib.loads(removed).get("removed", [])
    except tomllib.TOMLDecodeError as error:
        return [f"消した機能の一覧を読めません: {error}"]
    files = sorted(path for path in (root / APP).rglob("*") if path.suffix in (".swift", ".js"))
    found, seen = [], set()
    for number, item in enumerate(items, 1):
        feature, marks = item.get("feature"), item.get("marks") or []
        name = f"消した機能 {number}「{feature}」"
        if is_empty(feature):
            found.append(f"{name}: feature が書かれていません")
        if feature in seen:
            found.append(f"{name}: 2 回書かれています")
        seen.add(feature)
        if not is_link(item.get("approval")):
            found.append(f"{name}: approval(本人の承認へのリンク)が書かれていません")
        if not marks or any(is_empty(mark) for mark in marks):
            found.append(f"{name}: marks(探す目印)が書かれていません")
            continue
        for path in files:
            place = path.relative_to(root)
            found += [f"{name}が残っています: {place}" for mark in marks if mark in path.name]
            for line, text in enumerate(path.read_text("utf-8").splitlines(), 1):
                found += [f"{name}が残っています: {place}:{line}({mark})" for mark in marks if mark in text]
    return found


def page_files(root: Path) -> list[str]:
    """ページの中で動かすファイルの名前の一覧(PageScript.swift)と、Web フォルダの食い違い。名前だけ残ると、アプリは開いたとたんに落ちる"""
    lists = re.findall(r"\bfiles = \[([^\]]*)\]", (root / APP / "PageScript.swift").read_text("utf-8"))
    names = set(re.findall(r'"([^"]+)"', " ".join(lists)))
    if not names:
        return ["PageScript.swift から、ページ用のファイルの名前を読み取れません"]
    files = {path.stem for path in (root / APP / "Web").glob("*.js")}
    return [f"PageScript.swift に名前があるのに、ファイルがありません: {name}.js" for name in sorted(names - files)] \
        + [f"どこからも使われていないページ用のファイルです: {name}.js" for name in sorted(files - names)]


def summary(ledger: str, later: str) -> str:
    """見張りのない行がこっそり増えないよう、数を毎回出す"""
    bugs = tomllib.loads(ledger)["bug"]
    retired = sum("retired" in bug for bug in bugs)
    watched = [bug for bug in bugs if bug.get("tests")]
    partly = sum(bool(bug.get("later")) for bug in watched)
    tests = sum(len(group["tests"]) for group in tomllib.loads(later).get("later", []))
    return (f"台帳の不具合 {len(bugs)} 件: いま見張っている {len(watched)}(うち、あとの版でもテストを足す {partly})、"
            f"あとの版で見張りを付ける {len(bugs) - len(watched) - retired}、廃止 {retired}。あとの版で移すテストは {tests} 本")


def missing(test: str, root: Path) -> str | None:
    """「ファイル::テストの名前」のテストがなければ、その理由"""
    file, _, name = test.partition("::")
    if not name:
        return f"テストの書き方が「ファイル::名前」ではありません: {test}"
    if not (root / file).is_file():
        return f"ファイルがありません: {file}"
    text = (root / file).read_text("utf-8")
    return None if name in tests_in(text, is_swift=file.endswith(".swift")) else f"テストがありません: {test}"


def tests_in(text: str, is_swift: bool) -> set[str]:
    if not is_swift:
        return set(re.findall(r"(?m)^(?:async )?def (test_\w+)\(", text))
    names, group = set(), ""
    for new_group, test in re.findall(r"\bclass (\w+)|\bfunc (test\w+)\(", text):
        group = new_group or group
        if test:
            names.add(f"{group}.{test}")
    return names


def not_passed(ledger: str, folder: str, log: str) -> list[str]:
    """台帳のテストのうち、そのフォルダにあるのに、記録の中で合格していないもの"""
    tests = {test for bug in tomllib.loads(ledger)["bug"] for test in guards(bug) if test.startswith(folder + "/")}
    found = []
    for test in sorted(tests):
        file, _, name = test.partition("::")
        if file.endswith(".swift"):
            results = re.findall(rf"Test Case '-\[\w+\.{re.escape(name.replace('.', ' '))}\]' (passed|failed|skipped)", log)
        else:
            results = re.findall(rf"(?m)^{re.escape(test)}(?:\[.*\])? ([A-Z]+)\b", log)
        if {result.lower() for result in results} != {"passed"}:
            found.append(f"見張りのテストが合格していません({'・'.join(sorted(set(results))) or '動いていない'}): {test}")
    return found


def main() -> int:
    options = argparse.ArgumentParser()
    options.add_argument("--passed", type=Path)
    options.add_argument("--in", dest="folder")
    options = options.parse_args()
    ledger, removed, later = (file.read_text("utf-8") for file in (LEDGER, REMOVED, LATER))
    found = leftovers(removed, ROOT) + page_files(ROOT) + coming(later, ROOT)
    found += problems(ledger, ROOT, removed, later) if not found else []
    if not found and options.passed:
        found = not_passed(ledger, options.folder, options.passed.read_text("utf-8", errors="replace"))
    for problem in found:
        print(f"::error::{problem}")
    if not found:
        print(summary(ledger, later))
    return 1 if found else 0


if __name__ == "__main__":
    sys.exit(main())
