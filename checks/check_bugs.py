"""不具合の台帳(bugs.toml)を調べ、見張るテストのない不具合が 1 件でもあれば失敗する。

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


def problems(ledger: str, root: Path) -> list[str]:
    """台帳の書きもれと、存在しないテストを探す"""
    try:
        bugs = tomllib.loads(ledger).get("bug", [])
    except tomllib.TOMLDecodeError as error:
        return [f"台帳を読めません: {error}"]
    if not bugs:
        return ["台帳に不具合が 1 件もありません"]
    found = []
    for number, bug in enumerate(bugs, 1):
        name = f"{number} 件目「{bug.get('what', '')}」"
        found += [f"{name}: {item} が書かれていません" for item in ("date", "what", "cause", "tests")
                  if not str(bug.get(item) or "").strip()]
        found += [f"{name}: {reason}" for test in bug.get("tests") or [] if (reason := missing(test, root))]
    return found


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
    tests = {test for bug in tomllib.loads(ledger)["bug"] for test in bug["tests"] if test.startswith(folder + "/")}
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
    ledger = LEDGER.read_text("utf-8")
    found = problems(ledger, ROOT)
    if not found and options.passed:
        found = not_passed(ledger, options.folder, options.passed.read_text("utf-8", errors="replace"))
    for problem in found:
        print(f"::error::{problem}")
    if not found:
        print(f"台帳の不具合 {len(tomllib.loads(ledger)['bug'])} 件に、見張りのテストがあります")
    return 1 if found else 0


if __name__ == "__main__":
    sys.exit(main())
