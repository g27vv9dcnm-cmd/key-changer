"""配る前の検問。送ろうとしている版が、決めた自動検査に合格しているときだけ通す。

  途中の版(1.0 より前)        … 別のアプリとして、本人の iPhone に入れて試す版。その iPhone の iOS の検査に合格していること
  全部の機能がそろった版(1.0 から) … いま使っている 0.2.0 を置きかえる版。3 つの iOS の検査に合格し、あとで付ける見張りが残っていないこと
  (2027-01-03 に本人が決めた: https://claude.ai/artifact/N7aNcBEgPZjP2bgDzub58k#1a82fa54-5b37 )

GitHub に残っている検査の結果(1 行に 1 件の JSON)を、標準入力から受け取る。
"""
import json
import re
import sys
import tomllib
from typing import NamedTuple

from check_bugs import LATER, LEDGER, ROOT

PHONE = "26"  # 本人の iPhone の iOS

# iOS ごとの、ios.yml の仕事の名前。いまの版に要る分が ios.yml と食い違うと、tests/test_checks.py が落ちる
IOS = {
    "18": ["test (macos-15-intel)", "open-page (macos-15-intel)"],
    "26": ["test (macos-26)", "open-page (macos-26-intel)"],
    "27": ["test (xcode-27)", "open-page (xcode-27)"],
}
COMPLETE_ID = "io.github.g27vv9dcnm-cmd.keychanger"
INTERIM_ID = COMPLETE_ID + "2"


class App(NamedTuple):
    """これから送るアプリの、版と識別名(Apple がアプリを見分ける名前)"""
    version: str
    bundle_id: str

    @property
    def is_interim(self) -> bool:
        return int(self.version.split(".")[0]) < 1


def read_app() -> App:
    text = (ROOT / "ios/project.yml").read_text("utf-8")
    version = re.findall(r'(?m)^ +MARKETING_VERSION: "([^"]*)"', text)
    name = re.findall(r"(?m)^ +PRODUCT_BUNDLE_IDENTIFIER: (\S+)", text)
    return App(version[0], name[0]) if len(version) == len(name) == 1 else App("", "")


def wrong_app(app: App) -> list[str]:
    """版と識別名の組み合わせの間違い"""
    if not re.fullmatch(r"\d+(\.\d+)*", app.version):
        return ["ios/project.yml から、アプリの版と識別名を読み取れません"]
    kind, right = ("途中の版", INTERIM_ID) if app.is_interim else ("全部の機能がそろった版", COMPLETE_ID)
    return [] if app.bundle_id == right else [f"{kind}({app.version})の識別名は {right} です。いまは {app.bundle_id}"]


def required(app: App) -> list[str]:
    """合格していなければならない検査"""
    return ["bug-ledger"] + [name for ios, names in IOS.items() if ios == PHONE or not app.is_interim for name in names]


def blockers(app: App, runs: list[dict]) -> list[str]:
    """送ってはいけない理由。なければ空。"""
    newest = {}
    for run in sorted(runs, key=lambda run: run["id"]):
        if run["app"]["slug"] == "github-actions":  # ほかの人やアプリが付けた「合格」は数えない
            newest[run["name"]] = run
    found = []
    for name in required(app):
        run = newest.get(name)
        if run is None:
            found.append(f"まだ検査していません: {name}")
        elif run["status"] != "completed":
            found.append(f"検査が終わっていません: {name}")
        elif run["conclusion"] != "success":
            found.append(f"検査に合格していません({run['conclusion']}): {name}")
    return found


def unfinished(app: App, ledger: str, later: str) -> list[str]:
    """全部の機能がそろった版なのに、まだ付けていない見張りと、まだ移していないテスト"""
    if app.is_interim:
        return []
    return [f"台帳の {number} 件目に、まだ付けていない見張りがあります: {bug['what']}"
            for number, bug in enumerate(tomllib.loads(ledger)["bug"], 1) if bug.get("later")] \
        + [f"まだ移していないテストがあります({group['step']}): {len(group['tests'])} 本" for group in tomllib.loads(later).get("later", [])]


def main() -> int:
    app = read_app()
    found = wrong_app(app) or blockers(app, [json.loads(line) for line in sys.stdin if line.strip()]) \
        + unfinished(app, LEDGER.read_text("utf-8"), LATER.read_text("utf-8"))
    for reason in found:
        print(f"::error::{reason}")
    print("この版は送りません。上の理由がすべてなくなってから、もう一度始めてください。" if found
          else f"{app.version}: {len(required(app))} 個の検査に、すべて合格しています")
    return 1 if found else 0


if __name__ == "__main__":
    sys.exit(main())
