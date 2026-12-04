"""Exercise a new support ticket through the APK and independently verify its Go record.
Run against a disposable seeded Go server on loopback with the USB debug preview.
"""
import json
import re
import sys
import time
from urllib.request import Request, urlopen
from xml.etree import ElementTree

from device_upgrade import PACKAGE, adb, click, wait_for_label

ORIGIN = "http://127.0.0.1:8000/api/v1/"
PASSWORD = "Noviman-demo-2026!"


def api(path, payload=None, token=None):
    headers = {"Content-Type": "application/json"}
    if token:
        headers["Authorization"] = "Bearer " + token
    data = json.dumps(payload).encode() if payload is not None else None
    with urlopen(Request(ORIGIN + path, data=data, headers=headers), timeout=10) as response:
        return json.load(response)


def fill(index, value):
    adb("shell", "uiautomator", "dump", "/sdcard/window.xml")
    tree = ElementTree.fromstring(adb("exec-out", "cat", "/sdcard/window.xml"))
    fields = [n for n in tree.iter("node") if n.get("class") == "android.widget.EditText"]
    x, y, right, bottom = map(int, re.findall(r"\d+", fields[index].get("bounds")))
    adb("shell", "input", "tap", str((x + right) // 2), str((y + bottom) // 2))
    adb("shell", "input", "text", value)
    adb("shell", "input", "keyevent", "4")


def start():
    adb("shell", "am", "start", "-n", PACKAGE + "/io.flutter.embedding.android.FlutterActivity")


def support():
    click("باز کردن منو پیمایش")
    click("پشتیبانی")
    wait_for_label("درخواست جدید")


if __name__ == "__main__":
    subject = "Android-" + str(time.time_ns())
    body = "Device-ticket-message"
    adb("reverse", "tcp:8000", "tcp:8000")
    adb("install", sys.argv[1])
    start()
    click("حساب کاربری")
    wait_for_label("نام کاربری یا ایمیل")
    fill(0, "reader")
    fill(1, PASSWORD)
    click("ورود")
    support()
    click("درخواست جدید")
    wait_for_label("موضوع")
    fill(0, subject)
    fill(1, body)
    click("ارسال")
    wait_for_label(body)
    token = api("session", {"login": "reader", "password": PASSWORD})["token"]
    rows = api("tickets", token=token)["data"]
    saved, = [row for row in rows if row["subject"] == subject]
    assert saved["status"] == "باز"
    assert api("tickets/" + str(saved["id"]), token=token)["data"][0]["body"] == body
    wait_for_label(saved["reference"])
    adb("shell", "am", "force-stop", PACKAGE)
    start()
    support()
    wait_for_label(saved["reference"])
    click(subject)
    wait_for_label(body)
    adb("uninstall", PACKAGE)
    print("Android submitted a new ticket, displayed its server reference and status, and reopened it after restart.")
