#!/usr/bin/env python3
"""自动追番 in the real app: its programs are downloaded and started, shows are listed, then the module is switched off,
on and removed. Nothing is subscribed, so nothing is shared with anybody.

  python3 Tools/check-anirss-app.py Aroha.app [PICTURES]

Runs a disposable copy with an empty profile. Its window comes to the front and the process that starts this needs
the accessibility permission, so it is meant for the machines of .github/workflows/release-build.yml.
"""
from importlib.util import module_from_spec, spec_from_file_location
import json
import os
from pathlib import Path
import re
import shutil
import signal
import subprocess as sp
import sys
import tempfile
import time
from types import SimpleNamespace
import uuid

sys.dont_write_bytecode = True
REPO = Path(__file__).resolve().parents[1]
MODULE = "aroha.anirss"
# The disposable copy of the app works the same way in both checks.
spec = spec_from_file_location("playback", REPO / "Tools/check-release-playback.py")
copies = module_from_spec(spec)
spec.loader.exec_module(copies)
failed = False


def expect(what, ok, detail=""):
    global failed
    failed = failed or not ok
    print(f"{time.strftime('%H:%M:%S')} {'ok  ' if ok else 'FAIL'} {what}" + ("" if ok else f":\n{detail}"), flush=True)
    return ok


class Copy:
    def __init__(self, app, work, pictures):
        self.work, self.pictures = work, pictures
        self.domain = "win.aroha.anirsscheck." + uuid.uuid4().hex
        self.app, self.exe, version = copies.prepare(
            SimpleNamespace(app=app, entitlements=REPO / "App/ArohaLocal.entitlements"), work, self.domain)
        self.profile = work / "profile"
        self.profile.mkdir(mode=0o700)
        self.support = self.profile / "Library/Application Support/Aroha"
        self.root = self.support / "services/ani-rss"
        self.reader = work / "ax"
        sp.run(["swiftc", "-O", REPO / "Tools/ax.swift", "-o", self.reader], check=True)
        print("Aroha", version, flush=True)

    def install_module(self):
        """As the catalog installs it: the receipt inside manifest.json says that it is the official one."""
        catalog = json.loads((REPO / "modules/catalog-v2.json").read_text())
        entry = next(p for p in catalog["plugins"] if p["manifest"]["id"] == MODULE)
        folder = self.support / "Plugins/Catalog" / f"{MODULE}.arohaplugin"
        folder.mkdir(parents=True)
        shutil.copy(REPO / entry["path"] / "main.js", folder / "main.js")
        (folder / "manifest.json").write_text(
            json.dumps({**entry["manifest"], "catalogSHA256": entry["sha256"]}, ensure_ascii=False))
        sp.run(["/usr/bin/defaults", "write", self.domain, f"plugin.{MODULE}.enabled", "-bool", "true"], check=True)

    def pid(self):
        return next(copies.copied_pids(self.exe), None)

    def launch(self, appearance):
        sp.run(["/usr/bin/open", "-n", "-a", self.app, "--env", f"CFFIXED_USER_HOME={self.profile}", "--args",
                "-SUEnableAutomaticChecks", "<false/>", "-NSQuitAlwaysKeepsWindows", "<false/>",
                "-appearance.mode", appearance], check=True, timeout=20)

    def ax(self, command, *args):
        pid = self.pid()
        if not pid:
            return ""
        return sp.run([self.reader, command, str(pid), *map(str, args)], capture_output=True, text=True, timeout=60).stdout

    def tree(self):
        return self.ax("tree")

    def press(self, label, n=0):
        self.ax("pressx", label, n)
        time.sleep(.3)

    def wait(self, *texts, seconds=30):
        """What the window says once it has any of `texts`, or None when that takes too long."""
        end = time.monotonic() + seconds
        while time.monotonic() < end:
            now = self.tree()
            if any(text in now for text in texts):
                return now
            time.sleep(1)
        return None

    def picture(self, name):
        if not self.pictures:
            return
        windows = re.findall(r"(?m)^(\d+) on screen: (?:1|true) -?\d+,-?\d+ (\d+)x(\d+)", self.ax("windows"))
        if windows:
            window = max(windows, key=lambda w: int(w[1]) * int(w[2]))[0]
            sp.run(["/usr/sbin/screencapture", "-x", "-o", "-l", window, self.pictures / f"{name}.png"], timeout=20)

    def programs(self):
        """What runs with this copy's data folder in its arguments."""
        lines = sp.check_output(["/bin/ps", "-axww", "-o", "command="], text=True).splitlines()
        return [line.strip() for line in lines if str(self.root) in line]

    def both_run(self):
        """ani-rss and the downloader, once each. The shell that starts them names them too, but not these paths."""
        running = self.programs()
        return all(sum(f"{option} {self.root}/{path}" in p for p in running) == 1
                   for option, path in (("-jar", "app/ani-rss.jar"), ("-g", "transmission")))

    def settle(self, running, seconds=60):
        end = time.monotonic() + seconds
        while bool(self.programs()) != running and time.monotonic() < end:
            time.sleep(1)
        return bool(self.programs()) == running

    def open_module_settings(self):
        self.press("模块")
        page = self.wait("启用自动追番")
        if not page:
            return None
        # All these buttons read the same. The one wanted is the first after the switch of this module.
        before = page.split("启用自动追番")[0].splitlines()
        self.press("配置", sum("[press]" in line and "配置" in line for line in before))
        return self.wait("卸载此插件", seconds=10)


def check(c):
    c.launch("dark")
    # Without a media server: somebody with a page of their own goes straight in.
    if not expect("the page is in the sidebar", c.wait("自动追番"), c.tree()):
        return
    c.press("自动追番")
    page = c.wait("开始使用")
    if not expect("before installing it offers to begin", page and "115 MB" in page, c.tree()):
        return
    c.picture("1-before")
    expect("nothing is there before the click", not (c.root / "jre").exists() and not c.programs(), c.programs())

    begun = time.monotonic()
    c.press("开始使用")
    expect("then it says what it is doing", c.wait("正在准备", seconds=15), c.tree())
    page = c.wait("其他正在播出的番", "再试一次", "重新启动", seconds=900)
    if not expect(f"installed and running after {time.monotonic() - begun:.0f} s", page and "其他正在播出的番" in page, c.tree()):
        return
    time.sleep(8)  # The posters.
    c.picture("2-running")
    page = c.tree()
    expect("shows of this season can be subscribed", page.count("订阅") >= 5, page)
    expect("both programs run", c.both_run(), c.programs())
    page = c.open_module_settings()
    expect("its settings show where the shows go", page and "下载到" in page, c.tree())
    c.picture("3-settings")
    c.press("关闭")

    # The app ends without a goodbye: the programs have to notice by themselves.
    os.kill(c.pid(), signal.SIGKILL)
    expect("nothing is left after the app was killed", c.settle(False), c.programs())
    c.launch("light")
    c.wait("自动追番")
    c.press("自动追番")
    begun = time.monotonic()
    page = c.wait("其他正在播出的番", "再试一次", "重新启动", seconds=120)
    expect(f"it is back {time.monotonic() - begun:.0f} s after the next launch", page and "其他正在播出的番" in page, c.tree())
    time.sleep(8)
    c.picture("4-light")

    c.press("模块")
    c.wait("启用自动追番")
    c.press("启用自动追番")
    expect("switched off, its programs stop", c.settle(False), c.programs())
    c.press("启用自动追番")
    expect("switched on, they start again", c.settle(True))

    c.open_module_settings()
    c.press("卸载此插件")
    expect("removing it says what goes", c.wait("下载的程序会一起删除", seconds=10), c.tree())
    c.picture("5-remove")
    c.press("卸载")
    expect("its programs stop when it is removed", c.settle(False), c.programs())
    end = time.monotonic() + 60
    while ((c.root / "jre").exists() or (c.root / "app").exists()) and time.monotonic() < end:
        time.sleep(1)
    expect("and are deleted", not (c.root / "jre").exists() and not (c.root / "app").exists(), list(c.root.glob("*")))
    page = c.tree()
    expect("the page is gone", page and "启用自动追番" not in page, page)


def main():
    if len(sys.argv) not in (2, 3):
        sys.exit(__doc__)
    pictures = Path(sys.argv[2]).resolve() if len(sys.argv) == 3 else None
    if pictures:
        pictures.mkdir(parents=True, exist_ok=True)
    movies = Path.home() / "Movies/Aroha"
    before = movies.exists()
    # The real path: the programs are found by it.
    with tempfile.TemporaryDirectory(prefix="aroha-anirss-", dir="/private/tmp") as work:
        c = Copy(Path(sys.argv[1]), Path(work), pictures)
        c.install_module()
        try:
            check(c)
        finally:
            if failed:
                c.picture("failed")
            copies.stop_copy(c.exe)
            expect("nothing of it still runs", c.settle(False), c.programs())
            log = c.profile / "Library/Logs/Aroha/aroha.log"
            if pictures and log.is_file():
                shutil.copy(log, pictures)
            sp.run(["/usr/bin/defaults", "delete", c.domain], capture_output=True)
    expect("the user's own Movies folder is as before", movies.exists() == before, movies)
    print("FAIL" if failed else "PASS")
    sys.exit(failed)


if __name__ == "__main__":
    main()
