"""
录制页（2026-11-28 用户定：旧的录制（ai/recorder.py 那套，发给作者的训练录像）不要了，换成新的每局录像）。

- 开关就是 netrec 的每局录像：%APPDATA%\\Arrowhead\\Helldivers\\hellbox\\netrec-on.txt / netrec-off.txt（netrec_index.py），
  游戏里 mod/src/netrec.lua 看到开着就录，录像放 hellbox\\netrec\\*.nrec。
- 开着时可以在「战绩」里点开一局按「回放」重看；这些录像也是训练 AI 队友的数据（用户要求说明里写上，请玩家留着）。
- 2026-11-28 用户要求录像文件夹可选：默认还是原来的位置（更新后也找得到旧录像、可以自己删），可以换到别的盘；
  选的文件夹写进 hellbox\\netrec-dir.txt（netrec_index.set_netrec_dir），游戏录制和战绩回放都跟着走。
- find_pid 留在这里：netrec_index.is_game_running 用它判断游戏有没有开（发布版不带 pymem，用 ctypes）。
"""
import ctypes
import os
from ctypes import wintypes

import netrec_index
import ui
from pages.base import Page
try:
    from i18n import T, tr
except ImportError:
    def tr(s):
        return s

    def T(template, *args, **kw):
        return template.format(*args, **kw)

POLL_MS = 3000
EXPLAIN = [
    "开着时每局自动录像：自己单人、当房主、去别人房间都会录，不用按任何键。",
    "录下来的局可以在「战绩」里点开，按「回放」重看：进游戏看到的就是当时的画面，能暂停、拖进度条。",
    "这些录像也是训练 AI 队友的数据，请尽量开着、别删。",
    "录像只存在这台电脑上，不会上传。最多保留最近 {0} 局，更早的自动删掉。",
]


# ---------------------------------------------------------------- 找游戏进程（netrec_index.is_game_running 用）
class PROCESSENTRY32W(ctypes.Structure):
    _fields_ = [("dwSize", wintypes.DWORD), ("cntUsage", wintypes.DWORD), ("th32ProcessID", wintypes.DWORD),
                ("th32DefaultHeapID", ctypes.c_size_t), ("th32ModuleID", wintypes.DWORD),
                ("cntThreads", wintypes.DWORD), ("th32ParentProcessID", wintypes.DWORD),
                ("pcPriClassBase", ctypes.c_long), ("dwFlags", wintypes.DWORD),
                ("szExeFile", ctypes.c_wchar * 260)]


def find_pid(name):
    k32 = ctypes.WinDLL("kernel32", use_last_error=True)
    k32.CreateToolhelp32Snapshot.restype = wintypes.HANDLE
    k32.CreateToolhelp32Snapshot.argtypes = [wintypes.DWORD, wintypes.DWORD]
    k32.Process32FirstW.argtypes = [wintypes.HANDLE, ctypes.POINTER(PROCESSENTRY32W)]
    k32.Process32NextW.argtypes = [wintypes.HANDLE, ctypes.POINTER(PROCESSENTRY32W)]
    k32.CloseHandle.argtypes = [wintypes.HANDLE]
    snap = k32.CreateToolhelp32Snapshot(0x2, 0)  # TH32CS_SNAPPROCESS
    if not snap or snap == wintypes.HANDLE(-1).value:
        return None
    try:
        e = PROCESSENTRY32W()
        e.dwSize = ctypes.sizeof(e)
        ok = k32.Process32FirstW(snap, ctypes.byref(e))
        while ok:
            if e.szExeFile.lower() == name.lower():
                return e.th32ProcessID
            ok = k32.Process32NextW(snap, ctypes.byref(e))
    finally:
        k32.CloseHandle(snap)
    return None


def _recordings(folder=None):
    folder = folder or netrec_index.default_netrec_dir()
    try:
        files = [p for p in folder.glob("*.nrec") if p.is_file()]
    except OSError:
        files = []
    total = 0
    for p in files:
        try:
            total += p.stat().st_size
        except OSError:
            pass
    return len(files), total


def _size_text(n):
    if n >= 1024 ** 3:
        return f"{n / 1024 ** 3:.1f} GB"
    if n >= 1024 ** 2:
        return f"{n / 1024 ** 2:.0f} MB"
    return f"{n / 1024:.0f} KB"


class RecordPage(Page):
    key = "record"
    tab = "录制"
    when = "开着时每局自动录，可在战绩里回放"

    def build(self):
        self.on = ui.Var(netrec_index.is_recording_enabled())

        main = ui.Card(self.view, "REC", "录下每局", fill=ui.SALMON)
        self.toggle = ui.Toggle(None, self.on, command=self.flip)
        w, lay = ui.hbox()
        lay.addWidget(self.toggle, 0, ui.Qt.AlignmentFlag.AlignVCenter)
        lay.addSpacing(14)
        self.state = ui.text(None, "", bold=True)
        lay.addWidget(self.state, 1)
        main.add(w)
        for n, line in enumerate(EXPLAIN):
            text = T(line, netrec_index.DEFAULT_KEEP) if "{0}" in line else tr(line)
            main.add(ui.text(main.body, "· " + text, size=9), top=14 if n == 0 else 6)

        files = ui.Card(self.view, "FILES", "录像", fill=ui.SKY)
        files.add(ui.text(files.body, "录像存在：", bold=True, size=9))
        self.folder = files.add(ui.text(files.body, "", size=9), top=2)
        self.folder.setFont(ui.f_mono(9))
        self.count = files.add(ui.text(files.body, "", muted=True, size=9), top=6)
        w, lay = ui.hbox()
        lay.addWidget(ui.Button(None, "打开文件夹", self.open_folder, padx=10, pady=3))
        lay.addSpacing(8)
        lay.addWidget(ui.Button(None, "换位置…", self.pick_folder, padx=10, pady=3))
        lay.addSpacing(8)
        self.btn_default = ui.Button(None, "恢复默认位置", self.reset_folder, padx=10, pady=3)
        lay.addWidget(self.btn_default)
        lay.addStretch(1)
        files.add(w, top=10)
        files.add(ui.text(files.body, "换位置可以把录像放到别的盘（不占 C 盘）；换了之后录制和「战绩」里的回放都跟着用新位置。"
                                      "想看哪一局，去「战绩」页点开那局，按「回放」。", muted=True, size=9), top=8)
        self.view.row(main, files)
        self._render()
        self.app.after(POLL_MS, self._tick)

    def flip(self):
        want = bool(self.on.get())
        try:
            actual = netrec_index.set_recording_enabled(want)
        except OSError as e:
            self.on.set(netrec_index.is_recording_enabled())
            self.app.say(T("没有完成：{0}", e), "err")
            return
        self.on.set(actual)
        self.app.say(tr("已开启每局录像：下次进任务自动录。") if actual else tr("已关闭每局录像。"), "ok")
        self._render()

    def _render(self):
        on = netrec_index.is_recording_enabled()
        if bool(self.on.get()) != on:
            self.on.set(on)
        self.state.config(text=tr("开着：进任务自动录") if on else tr("关着：不会录，战绩里也就没有回放"),
                          fg=ui.INK if on else ui.MUTED)
        folder = netrec_index.default_netrec_dir()
        custom = netrec_index.custom_netrec_dir() is not None
        self.folder.config(text=str(folder) + ("" if custom else "  " + tr("（默认位置）")))
        self.btn_default.set_enabled(custom)
        n, size = _recordings(folder)
        self.count.config(text=T("现在有 {0} 个录像，共 {1}", n, _size_text(size)) if n else tr("还没有录像"))

    def _tick(self):
        if self.app.current is self:
            self._render()
        self.app.after(POLL_MS, self._tick)

    def on_show(self):
        self._render()

    def pick_folder(self):
        from PySide6.QtWidgets import QFileDialog
        old = netrec_index.default_netrec_dir()
        start = str(old if old.is_dir() else old.parent)
        chosen = QFileDialog.getExistingDirectory(self.view, tr("选一个文件夹放录像"), start)
        if chosen:
            self._switch_to(chosen)

    def reset_folder(self):
        self._switch_to(None)

    def _switch_to(self, chosen):
        old = netrec_index.default_netrec_dir()
        new = netrec_index.builtin_netrec_dir() if chosen is None else os.path.abspath(chosen)
        if os.path.normcase(os.path.abspath(str(old))) == os.path.normcase(os.path.abspath(str(new))):
            return
        if chosen is not None:
            why = netrec_index.check_netrec_dir(new)
            if why:
                self.app.say(tr(why), "err")
                self.app.warn(tr(why))
                return
        n_old, _size = _recordings(old)
        move = False
        if n_old:
            move = self.app.ask(T("原来的文件夹里有 {0} 个录像，要一起搬到新位置吗？\n\n"
                                  "选「否」：它们留在原来的文件夹（{1}），战绩里就看不到了；不想要的话可以自己打开那个文件夹删掉。",
                                  n_old, old))
        try:
            now = netrec_index.set_netrec_dir(chosen)
        except OSError as e:
            self.app.say(T("没有完成：{0}", e), "err")
            return
        msg = T("录像以后存到：{0}", now)
        if netrec_index.is_game_running():
            msg += tr("（游戏开着：正在录的这一局还存在原来的地方，下一局起用新位置）")
        self.app.say(msg, "ok")
        self._render()
        if move:
            def done(ok, res):
                if ok:
                    moved, skipped = res
                    if skipped:
                        self.app.say(T("搬过去 {0} 个录像，{1} 个没搬（正在写或新位置已有同名文件）", moved, skipped), "warn")
                    else:
                        self.app.say(T("搬过去 {0} 个录像", moved), "ok")
                else:
                    self.app.say(T("搬录像没有完成：{0}", res), "err")
                self._render()
            self.app.say(tr("正在搬录像…"), "info")
            self.app.bg(lambda: netrec_index.move_recordings(old, now), done)

    def open_folder(self):
        folder = netrec_index.default_netrec_dir()
        try:
            folder.mkdir(parents=True, exist_ok=True)
            os.startfile(str(folder))
        except OSError as e:
            self.app.say(T("打不开文件夹：{0}", e), "err")
