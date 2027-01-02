"""配る前の検問。送ろうとしている版が、すべての自動検査に合格しているときだけ通す。
台帳に、見張りの付け替え待ちが 1 件でも残っている間も、通さない。

GitHub に残っている検査の結果(1 行に 1 件の JSON)を、標準入力から受け取る。
"""
import json
import sys
import tomllib

from check_bugs import LEDGER

# ios.yml と checks.yml の仕事の名前。食い違うと tests/test_checks.py が落ちる。
REQUIRED = [
    "bug-ledger",
    "test (macos-26)", "test (xcode-27)", "test (macos-15-intel)",
    "open-page (macos-26-intel)", "open-page (xcode-27)", "open-page (macos-15-intel)",
]


def blockers(runs: list[dict]) -> list[str]:
    """送ってはいけない理由。なければ空。"""
    newest = {}
    for run in sorted(runs, key=lambda run: run["id"]):
        if run["app"]["slug"] == "github-actions":  # ほかの人やアプリが付けた「合格」は数えない
            newest[run["name"]] = run
    found = []
    for name in REQUIRED:
        run = newest.get(name)
        if run is None:
            found.append(f"まだ検査していません: {name}")
        elif run["status"] != "completed":
            found.append(f"検査が終わっていません: {name}")
        elif run["conclusion"] != "success":
            found.append(f"検査に合格していません({run['conclusion']}): {name}")
    return found


def waiting(ledger: str) -> list[str]:
    """見張りのテストの付け替えを待っている不具合。配る前に、かならず付ける"""
    return [f"台帳の {number} 件目は、見張りの付け替え待ちです({bug['waiting']['until']}): {bug['what']}"
            for number, bug in enumerate(tomllib.loads(ledger)["bug"], 1) if "waiting" in bug]


def main() -> int:
    found = blockers([json.loads(line) for line in sys.stdin if line.strip()]) + waiting(LEDGER.read_text("utf-8"))
    for reason in found:
        print(f"::error::{reason}")
    print("この版は送りません。上の理由がすべてなくなってから、もう一度始めてください。" if found
          else f"{len(REQUIRED)} 個の検査に、すべて合格しています")
    return 1 if found else 0


if __name__ == "__main__":
    sys.exit(main())
