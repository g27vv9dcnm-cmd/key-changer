"""アプリが落ちたときに Mac に残る記録から、原因を調べるのに要るところだけを表示する。"""
import json
import pathlib

for path in sorted((pathlib.Path.home() / "Library/Logs/DiagnosticReports").rglob("KeyChanger*.ips")):
    head, body = path.read_text().split("\n", 1)
    report = json.loads(body)
    print("CRASH", path.name, report.get("osVersion", {}).get("train"), report.get("exception"), report.get("termination"))
    print("  asi:", report.get("asi"))
    images = report["usedImages"]

    def show(frames):
        for frame in frames[:40]:
            image = images[frame["imageIndex"]].get("name", "?")
            print("   ", image, frame.get("symbol", hex(frame["imageOffset"])), frame.get("sourceFile", ""), frame.get("sourceLine", ""))

    show(report.get("lastExceptionBacktrace") or [])
    for thread in report["threads"]:
        if thread.get("triggered"):
            print("  thread:", thread.get("queue") or thread.get("name"))
            show(thread["frames"])
