"""Exercise a signed-in-place upgrade and a fresh install with a local public catalog fixture."""
import json
import os
import re
import sqlite3
import subprocess
import sys
import tempfile
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from xml.etree import ElementTree

PACKAGE = "ir.noviman.reader.debug"
TITLE = "مسیر ستاره‌ها A12"
TEXT = "این یک متن آزمایشی برای خواندن است."
SYNOPSIS = "خلاصه اثر آزمایشی"
NOVEL = dict(id=1, title=TITLE, author="نویمَن", synopsis=SYNOPSIS,
             genres=["آزمایشی"], cover=1, chapters=1)
VARIANT = dict(id=1, number=1, group_id=1, group="ماه‌نویس", title="گذرگاه",
               price=0, owned=False)


class Catalog(BaseHTTPRequestHandler):
    def do_GET(self):
        path = self.path.split("?")[0]
        pages = {"/api/v1/novels": [NOVEL], "/api/v1/novels/1/chapters": [VARIANT]}
        if path in pages:
            body = json.dumps(dict(data=pages[path], more=False)).encode()
        elif path == "/api/v1/novels/1":
            body = json.dumps(NOVEL).encode()
        elif path == "/api/v1/translations/1/content":
            body = json.dumps(dict(
                id=1, revision=1, body=TEXT,
                neighbors=dict(before=[], after=[]),
            )).encode()
        elif path == "/assets/covers/1.svg":
            body = b'<svg xmlns="http://www.w3.org/2000/svg" width="32" height="48"><rect width="32" height="48" fill="#775588"/></svg>'
        else:
            self.send_error(404)
            return
        self.send_response(200)
        self.send_header("Content-Type", "image/svg+xml" if path.endswith(".svg") else "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)


def adb(*args, timeout=120):
    return subprocess.run(["adb", *args], check=True, capture_output=True, timeout=timeout).stdout


def wait_for_label(label, tap=False):
    deadline = time.monotonic() + 90
    xml = b""
    while time.monotonic() < deadline:
        try:
            adb("shell", "uiautomator", "dump", "/sdcard/window.xml", timeout=15)
            xml = adb("exec-out", "cat", "/sdcard/window.xml", timeout=10)
            tree = ElementTree.fromstring(xml)
        except (ElementTree.ParseError, subprocess.TimeoutExpired):
            time.sleep(.4)
            continue
        for node in tree.iter("node"):
            if label in (node.get("content-desc", "") + node.get("text", "")):
                x, y, x2, y2 = map(int, re.findall(r"\d+", node.get("bounds")))
                if tap:
                    adb("shell", "input", "tap", str((x+x2)//2), str((y+y2)//2))
                return
        time.sleep(.4)
    raise RuntimeError("Missing accessibility label: " + label + "\n" + xml.decode())


def click(label):
    wait_for_label(label, tap=True)


def launch():
    adb("shell", "am", "start", "-n", PACKAGE + "/io.flutter.embedding.android.FlutterActivity")
    click(TITLE)
    wait_for_label(SYNOPSIS)
    # On small screens and at larger font sizes only the edge of the chapter
    # row may be visible. Scroll it away from Android's navigation bar.
    sizes = re.findall(r"(\d+)x(\d+)", adb("shell", "wm", "size").decode())
    width, height = map(int, sizes[-1])
    adb("shell", "input", "swipe", str(width // 2), str(height * 3 // 4),
        str(width // 2), str(height // 3), "400")
    click("گذرگاه")
    wait_for_label(TEXT)


def assert_saved(expected_version):
    adb("shell", "am", "force-stop", PACKAGE)
    with tempfile.TemporaryDirectory() as tmp:
        directory = Path(tmp)
        for suffix in ("", "-wal", "-shm"):
            name = "noviman.db" + suffix
            try:
                data = adb("exec-out", "run-as", PACKAGE, "cat", "databases/" + name)
            except subprocess.CalledProcessError:
                continue
            (directory / name).write_bytes(data)
        with sqlite3.connect(directory / "noviman.db") as db:
            assert db.execute("pragma user_version").fetchone() == (expected_version,)
            assert db.execute("select complete from marks where translation=1").fetchone() == (1,)


if __name__ == "__main__":
    server = ThreadingHTTPServer(("127.0.0.1", 8000), Catalog)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    adb("reverse", "tcp:8000", "tcp:8000")
    adb("install", sys.argv[1], timeout=360)
    launch()
    click("این فصل را خواندم")
    time.sleep(1)
    assert_saved(2)
    # Stage the full replacement before asking the package manager to update.
    adb("install", "--no-streaming", "-r", sys.argv[2], timeout=360)
    launch()
    assert_saved(8)
    adb("uninstall", PACKAGE)
    adb("install", sys.argv[2], timeout=360)
    adb("shell", "settings", "put", "system", "font_scale", "1.3")
    launch()
    output=Path(os.environ.get("RUNNER_TEMP", tempfile.gettempdir())) / "reader-qualification"
    output.mkdir(exist_ok=True)
    (output / "reader.png").write_bytes(adb("exec-out","screencap","-p"))
    (output / "meminfo.txt").write_bytes(adb("shell","dumpsys","meminfo",PACKAGE))
    (output / "gfxinfo.txt").write_bytes(adb("shell","dumpsys","gfxinfo",PACKAGE))
    assert_saved(8)
    server.shutdown()
