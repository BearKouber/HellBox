r"""界面自检：离屏打开 HellBox 的每一页、截图，不碰游戏、不碰真实设置。整理代码时前后各跑一次，截图应该一样。

    python tools\ui_smoke.py run <输出目录> [--modes public,dev,kon] [--lang zh|en]
    python tools\ui_smoke.py compare <输出目录A> <输出目录B>

run：把仓库（hellbox\ mod\ ai\，git 管着的 + 没被忽略的新文件，不带本机设置）复制到临时文件夹，
     APPDATA / LOCALAPPDATA 也指到临时文件夹，Qt 用离屏模式，然后：
       - 装核心、还原、编译、查游戏进程、心跳、后台线程、状态轮询全部换成空函数（App.run / App.bg / App.sync 等）；
       - 假装：游戏没开、核心已装好、指针原版；
       - 按模式（public = 发行版 / dev = 开发者全数据版 / kon = K-ON）各开一次窗口，逐页显示并截整页图；
       - 截图和报错写进 <输出目录>\<模式>\<页>.png、errors.txt。
compare：两次 run 的截图逐像素比较，列出不一样的页。
不运行 HellBox.exe、不装 MOD、不写游戏目录。
"""
import os
import shutil
import subprocess
import sys
import tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


def repo_files():
    r = subprocess.run(["git", "-C", ROOT, "ls-files", "-co", "--exclude-standard", "--", "hellbox", "mod", "ai"],
                       capture_output=True, text=True, encoding="utf-8", check=True)
    return [f for f in r.stdout.splitlines()
            if f and not f.startswith(("mod/out/", "mod/backup/")) and os.path.isfile(os.path.join(ROOT, f))]


CHILD = r'''
import os, sys, traceback
root, out, modes, lang = sys.argv[1], sys.argv[2], sys.argv[3].split(","), sys.argv[4]
os.environ["QT_QPA_PLATFORM"] = "offscreen"
sys.argv = [os.path.join(root, "hellbox", "app.py"), "--check-ui"]
sys.path.insert(0, os.path.join(root, "hellbox"))
sys.path.insert(0, os.path.join(root, "mod"))
if lang:
    d = os.path.join(os.environ["LOCALAPPDATA"], "HellBox")
    os.makedirs(d, exist_ok=True)
    open(os.path.join(d, "language.txt"), "w", encoding="ascii").write(lang)
errors = []
def hook(t, v, tb):
    errors.append("".join(traceback.format_exception(t, v, tb)))
sys.excepthook = hook

from PySide6.QtCore import qInstallMessageHandler
from PySide6.QtGui import QFontDatabase
from PySide6.QtWidgets import QApplication
def qt_msg(kind, ctx, msg):
    if not any(s in msg for s in ("propagateSizeHints", "This plugin does not support", "Cannot find font directory")):
        errors.append("Qt: " + msg)
qInstallMessageHandler(qt_msg)

import paths, alive, logbook, ui, build, cursor_mod
import app as hb_app

def refuse(*a, **k):
    raise RuntimeError("ui_smoke: not allowed")
build.install = build.restore = build.build = refuse
cursor_mod.apply_saved = cursor_mod.restore = refuse
build.game_running = lambda: False
build.status = lambda: "on"
cursor_mod.status = lambda: "off"
fake_game = os.path.join(root, "fake-game")
os.makedirs(os.path.join(fake_game, "contents"), exist_ok=True)
build.game_dir = lambda: fake_game
alive.start = alive.stop = lambda *a, **k: None
hb_app.App.run = lambda self, *a, **k: None
hb_app.App.bg = lambda self, *a, **k: None
hb_app.App.sync = lambda self, *a, **k: None
hb_app.App.refresh_status = lambda self: None
hb_app.App._poll_game = lambda self: None
hb_app.App._check_admin = lambda self: None
ui.after = lambda ms, fn: None

qapp = QApplication([sys.argv[0]])
qapp.setWheelScrollLines(1)
ui.load_fonts(paths.FONTS)
win = os.path.join(os.environ.get("WINDIR", r"C:\Windows"), "Fonts")
for f in ("msyh.ttc", "msyhbd.ttc", "consola.ttf", "consolab.ttf"):
    if os.path.isfile(os.path.join(win, f)):
        QFontDatabase.addApplicationFont(os.path.join(win, f))
qapp.setFont(ui.f_zh(10))
qapp.setStyleSheet(ui.TIP_STYLE)

real_dev = paths.is_dev_build
for mode in modes:
    paths.is_dev_build = (lambda: True) if mode == "dev" else real_dev
    hb_app.load_kon = (lambda: True) if mode == "kon" else (lambda: False)
    d = os.path.join(out, mode)
    os.makedirs(d, exist_ok=True)
    try:
        app = hb_app.App()
    except Exception:
        errors.append(mode + ": App() failed\n" + traceback.format_exc())
        continue
    app.state.update({"running": False, "script": "on", "cursor": "off", "game_dir": fake_game})
    if hasattr(app, "_sync_master_ui"):
        app._sync_master_ui()
    app.resize(980, 700)
    app.show()
    for _ in range(4):
        qapp.processEvents()
    hidden = app.hidden_pages()
    for p in app.pages:
        if p.key in hidden:
            continue
        try:
            app.show_page(p.key)
            p.sync()
            for _ in range(4):
                qapp.processEvents()
            inner = p.view.widget() if hasattr(p.view, "widget") and p.view.widget() is not None else p.view
            inner.grab().save(os.path.join(d, p.key + ".png"))
            app.grab().save(os.path.join(d, p.key + "-window.png"))
        except Exception:
            errors.append(f"{mode}/{p.key}:\n" + traceback.format_exc())
    print(mode, "pages:", ",".join(p.key for p in app.pages if p.key not in hidden))
    app.close()
    app.deleteLater()
    qapp.processEvents()
with open(os.path.join(out, "errors.txt"), "w", encoding="utf-8") as f:
    f.write("\n\n".join(errors))
print("errors:", len(errors))
'''


def run(out, modes, lang):
    out = os.path.abspath(out)
    os.makedirs(out, exist_ok=True)
    # 固定的临时文件夹名：界面上会显示 APPDATA 下的路径，名字每次随机的话截图对不上
    tmp = os.path.join(tempfile.gettempdir(), "hellbox-ui-smoke")
    if os.path.isdir(tmp):
        shutil.rmtree(tmp)
    os.makedirs(tmp)
    try:
        for f in repo_files():
            dst = os.path.join(tmp, f)
            os.makedirs(os.path.dirname(dst), exist_ok=True)
            shutil.copy2(os.path.join(ROOT, f), dst)
        env = dict(os.environ)
        env["APPDATA"] = os.path.join(tmp, "appdata")
        env["LOCALAPPDATA"] = os.path.join(tmp, "localappdata")
        os.makedirs(env["APPDATA"], exist_ok=True)
        os.makedirs(env["LOCALAPPDATA"], exist_ok=True)
        env["PYTHONDONTWRITEBYTECODE"] = "1"
        env["PYTHONIOENCODING"] = "utf-8"
        r = subprocess.run([sys.executable, "-I", "-c", CHILD, tmp, out, modes, lang], env=env, cwd=tmp)
    finally:
        shutil.rmtree(tmp, ignore_errors=True)
    with open(os.path.join(out, "errors.txt"), encoding="utf-8") as f:
        text = f.read().strip()
    print(text[:3000] if text else "没有报错")
    return 1 if (r.returncode or text) else 0


def compare(a, b):
    os.environ.setdefault("QT_QPA_PLATFORM", "offscreen")
    from PySide6.QtGui import QImage
    from PySide6.QtWidgets import QApplication
    _app = QApplication([])  # noqa: F841
    names = set()
    for d in (a, b):
        for sub, _dirs, files in os.walk(d):
            for n in files:
                if n.endswith(".png"):
                    names.add(os.path.relpath(os.path.join(sub, n), d))
    bad = 0
    for n in sorted(names):
        pa, pb = os.path.join(a, n), os.path.join(b, n)
        if not (os.path.isfile(pa) and os.path.isfile(pb)):
            print(f"只有一边有：{n}")
            bad += 1
            continue
        ia, ib = QImage(pa), QImage(pb)
        if ia.size() != ib.size():
            print(f"大小不一样：{n}（{ia.width()}x{ia.height()} -> {ib.width()}x{ib.height()}）")
            bad += 1
        elif ia != ib:
            print(f"画面不一样：{n}")
            bad += 1
    print(f"比较了 {len(names)} 张，" + ("全部一样" if not bad else f"{bad} 张不一样"))
    return 1 if bad else 0


def main():
    args = sys.argv[1:]

    def opt(name, default):
        if name in args:
            i = args.index(name)
            v = args[i + 1]
            del args[i:i + 2]
            return v
        return default

    modes = opt("--modes", "public,dev,kon")
    lang = opt("--lang", "")
    if len(args) == 2 and args[0] == "run":
        return run(args[1], modes, lang)
    if len(args) == 3 and args[0] == "compare":
        return compare(args[1], args[2])
    print(__doc__)
    return 2


if __name__ == "__main__":
    raise SystemExit(main())
