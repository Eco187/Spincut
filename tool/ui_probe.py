"""Tap Flutter widgets by accessibility label and verify the resulting tree.

Requires a fully unlocked device with SpinCut in the foreground -- a dump taken
from the shade or lock screen reports a stale tree, and uiautomator bounds match
screencap pixels 1:1 on this device, so no coordinate scaling is applied.

The wireless ADB transport dies often; `adb mdns services` shows the current
ip:port and `adb connect <mdns-name>` restores it without re-pairing.
"""

import re
import subprocess
import sys
import time
from xml.etree import ElementTree as ET

ADB = r"C:\Users\Razor_Nash\AppData\Local\Android\Sdk\platform-tools\adb.exe"
DEV = "10.0.115.81:40585"
REMOTE = "/sdcard/probe.xml"
LOCAL = r"C:\Users\Razor_Nash\develop\spincut\_probe.xml"


def shell(*args):
    return subprocess.run([ADB, "-s", DEV, "shell", *args], capture_output=True, text=True)


def dump():
    shell("uiautomator", "dump", REMOTE)
    subprocess.run([ADB, "-s", DEV, "pull", REMOTE, LOCAL], capture_output=True)
    with open(LOCAL, encoding="utf-8") as handle:
        return handle.read()


def nodes(xml_text):
    out = []
    for match in re.finditer(r"<node ([^>]*?)/>", xml_text):
        attrs = dict(re.findall(r'([\w-]+)="([^"]*)"', match.group(1)))
        label = attrs.get("text") or attrs.get("content-desc") or ""
        bounds = re.match(r"\[(\d+),(\d+)\]\[(\d+),(\d+)\]", attrs.get("bounds", ""))
        if not bounds:
            continue
        left, top, right, bottom = (int(g) for g in bounds.groups())
        out.append(
            {
                "label": label,
                "center": ((left + right) // 2, (top + bottom) // 2),
                "clickable": attrs.get("clickable") == "true",
            }
        )
    return out


def find(label):
    for node in nodes(dump()):
        if node["label"] == label:
            return node
    return None


def tap(label=None, xy=None):
    node = find(label) if label else None
    x, y = xy if xy else node["center"]
    shell("input", "tap", str(x), str(y))
    time.sleep(2)
    return x, y


def labels():
    return [n["label"] for n in nodes(dump()) if n["label"]]


if __name__ == "__main__":
    action = sys.argv[1] if len(sys.argv) > 1 else "labels"
    if action == "labels":
        print(labels())
    elif action == "tap":
        print("tapped", tap(label=sys.argv[2]))
        print("now:", labels())
