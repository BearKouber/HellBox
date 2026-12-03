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
import sys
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
# Google 表单（2026-11-26 用户建好，1.12 换录制页时去掉了；2026-11-28 用户要放回来）：
# 玩家登录 Google 后把录像拖进去，文件进作者的 Google 云端硬盘
UPLOAD_URL = "https://docs.google.com/forms/d/e/1FAIpQLSfTbShoWIusLMwF212jy7lJqG-GzW9qCq0IClvBBR8lGilFmA/viewform"
# 2026-11-28 用户：开发者模式开着、每局录像关着时，每次打开 HellBox（和刚打开开发者模式时）弹一次；开了录制就不再弹
# 2026-11-28 用户：只要不是普通模式（开发者模式、K-ON）都弹；K-ON 没有「战绩」页，说明里不提回放
ASK_TEXT = ("作者正在做潜兵 AI（会自己打的队友），需要真人的对局录像来训练。\n\n"
            "打开「每局自动录」后，每局任务都会录下来；"
            "愿意帮忙的话，可以在「录制」页把录像上传到作者的 Google 云端硬盘。\n\n"
            "开启录制后，这个窗口不会再打开。")
# 2026-11-28 用户：「录下每局」里的解释文字都删掉（打开开关时弹的提示保留）；说明改放悬停底栏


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
    total, newest = 0, 0.0
    for p in files:
        try:
            st = p.stat()
        except OSError:
            continue
        total += st.st_size
        newest = max(newest, st.st_mtime)
    return len(files), total, newest


def _size_text(n):
    if n >= 1024 ** 3:
        return f"{n / 1024 ** 3:.1f} GB"
    if n >= 1024 ** 2:
        return f"{n / 1024 ** 2:.0f} MB"
    return f"{n / 1024:.0f} KB"


class PathLabel(ui.ElideLabel):
    """文件夹路径：太长时省略中间（盘符和最后一层都看得到），悬停看全路径。"""

    def _shown_full(self):
        w = self.rect().adjusted(3, 0, -3, 0).width()
        return ui._fm(self.font()).horizontalAdvance(self._text) <= w

    def paintEvent(self, _e):
        with ui.painter(self) as p:
            p.setFont(self.font())
            p.setPen(ui.qc(self._fg))
            r = self.rect().adjusted(3, 0, -3, 0)
            s = ui._fm(self.font()).elidedText(self._text, ui.Qt.TextElideMode.ElideMiddle, r.width())
            self._update_tip(s == self._text)
            p.drawText(r, ui.Qt.AlignmentFlag.AlignLeft | ui.Qt.AlignmentFlag.AlignVCenter, s)


def _when_text(ts):
    import time
    lt, now = time.localtime(ts), time.localtime()
    hm = time.strftime("%H:%M", lt)
    if lt[:3] == now[:3]:
        return T("今天 {0}", hm)
    if time.localtime(time.time() - 86400)[:3] == lt[:3]:
        return T("昨天 {0}", hm)
    return time.strftime("%m-%d ", lt) + hm


class RecordPage(Page):
    key = "record"
    tab = "录制"
    when = "开着时每局自动录，可在战绩里回放"

    def build(self):
        # 2026-11-28 用户：说明文字删了以后开关那块太空 → Claude 重排：两张通栏卡片，统一用「名字 + 右边控件」的行，
        # 说明都放进悬停底栏（和其它页一样）；录了多少、最近一局放到开关下面，顺手给一个去「战绩」的按钮。
        self.on = ui.Var(netrec_index.is_recording_enabled())

        main = ui.Card(self.view, "REC", "录下每局", fill=ui.SALMON)
        self.toggle = ui.Toggle(None, self.on, command=self.flip)
        self.state = ui.Label("", font=ui.f_zh(9), fg=ui.MUTED)
        main.row("每局自动录", self.state, 12, self.toggle, name_w=120,
                 help="开着时每进一局任务就自动录下来，不用按键，不影响游戏。录好的局在「战绩」里点开，按「回放」重看。")
        self.count = ui.Label("", font=ui.f_zh(10, True))
        self.btn_results = ui.Button(None, "去战绩看回放", lambda: self.app.show_page("results"),
                                     font=ui.f_zh(9, True), padx=10, pady=2, shadow=2)
        main.row("已经录了", self.count, 12, self.btn_results, name_w=120,
                 help="录像文件夹里现在有几局、一共多大、最近一局是什么时候录的。")
        self.view.row(main)

        files = ui.Card(self.view, "FILES", "录像文件夹", fill=ui.SKY)
        self.where = ui.Label("", font=ui.f_zh(9), fg=ui.MUTED)
        self.btn_default = ui.Button(None, "恢复默认", self.reset_folder, font=ui.f_zh(9, True), padx=10, pady=2, shadow=2)
        files.row("存放位置", self.where, 12,
                  ui.Button(None, "打开文件夹", self.open_folder, font=ui.f_zh(9, True), padx=10, pady=2, shadow=2), 8,
                  ui.Button(None, "换位置…", self.pick_folder, font=ui.f_zh(9, True), padx=10, pady=2, shadow=2), 8,
                  self.btn_default, name_w=120,
                  help="换位置可以把录像放到别的盘（不占 C 盘）；换了之后录制和「战绩」里的回放都用新位置，"
                       "原来的录像可以一起搬过去。")
        self.folder = PathLabel("", font=ui.f_mono(9), fg=ui.INK)
        box = ui.Box(None, fill=ui.INSET, border=2, shadow=0, pad=(8, 4, 8, 4), vertical=False)
        box.lay.addWidget(self.folder, 1)
        files.add(box, top=2)
        self.view.row(files)

        # 2026-11-28 用户：录像文件夹下面放上传地址（以前 1.10 录制页「发给作者」那张）
        send = ui.Card(self.view, "SEND", "上传给作者", fill=ui.MINT)
        send.row("上传地址", ui.Label("Google 表单", font=ui.f_zh(9), fg=ui.MUTED), 12,
                 ui.Button(None, "复制地址", self.copy_url, font=ui.f_zh(9, True), padx=10, pady=2, shadow=2), 8,
                 ui.Button(None, "打开上传页", self.open_upload, kind="primary", font=ui.f_zh(9, True), padx=10, pady=2,
                           shadow=2), name_w=120,
                 help="作者在做潜兵 AI，需要真人对局录像来训练。点「打开上传页」会打开录像文件夹和上传表单，"
                      "登录 Google 后把录像（.nrec 文件）拖进表单就会存到作者的 Google 云端硬盘。"
                      "录像是这局的游戏数据（不是视频，没有画面和声音），里面有同局玩家的游戏名。传不传由你决定。")
        self.url = PathLabel(UPLOAD_URL, font=ui.f_mono(9), fg=ui.INK)
        ubox = ui.Box(None, fill=ui.INSET, border=2, shadow=0, pad=(8, 4, 8, 4), vertical=False)
        ubox.lay.addWidget(self.url, 1)
        send.add(ubox, top=2)
        self.view.row(send)

        self.asked_now = False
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
        self.state.config(text=tr("进任务自动开始") if on else tr("关着：不录，战绩里没有回放"),
                          fg=ui.MUTED if on else ui.BAD)
        folder = netrec_index.default_netrec_dir()
        custom = netrec_index.custom_netrec_dir() is not None
        self.folder.config(text=str(folder))
        self.where.config(text=tr("你选的文件夹") if custom else tr("默认位置"))
        self.btn_default.set_enabled(custom)
        n, size, newest = _recordings(folder)
        self.count.config(text=T("{0} 局 · {1} · 最近 {2}", n, _size_text(size), _when_text(newest)) if n
                          else tr("还没有录像"), fg=ui.INK if n else ui.MUTED)
        self.btn_results.set_enabled(bool(n))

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
        n_old, _size, _newest = _recordings(old)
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

    # ------------------------------------------------------------ 上传给作者
    def copy_url(self):
        from PySide6.QtGui import QGuiApplication
        QGuiApplication.clipboard().setText(UPLOAD_URL)
        self.app.say(tr("上传地址已复制。"), "ok")

    def open_upload(self):
        import webbrowser
        self.open_folder()
        try:
            webbrowser.open(UPLOAD_URL)
        except Exception as e:
            self.app.say(T("打不开浏览器：{0}", e), "err")
            return
        self.app.say(tr("已打开录像文件夹和上传页：登录 Google 后把录像拖进表单。"), "ok")

    # ------------------------------------------------------------ 开发者模式提醒
    def set_dev(self, on):
        # 启动时 app.set_dev(quiet=True) 也会走这里，所以「每次打开 HellBox」和「刚打开开发者模式」都会问一次；
        # K-ON 开着启动时 app 也会先调这里（on=False），看 app.kon
        self._maybe_ask(on or getattr(self.app, "kon", False))

    def set_kon(self, on):
        self._maybe_ask(on)

    def _maybe_ask(self, on):
        if on and not self.asked_now and "--check-ui" not in sys.argv:
            self.asked_now = True
            self.app.after(800, self._dev_ask)

    def _dev_ask(self):
        if not (self.app.dev or getattr(self.app, "kon", False)) or netrec_index.is_recording_enabled():
            return
        choice = ui.choose(self.app, tr(ASK_TEXT), tr("开启录制"), tr("去看上传地址"), cancel=tr("以后再说"), kind="info")
        if choice == "first":
            self.on.set(True)
            self.flip()
        elif choice == "second":
            self.app.show_page("record")

    def open_folder(self):
        folder = netrec_index.default_netrec_dir()
        try:
            folder.mkdir(parents=True, exist_ok=True)
            os.startfile(str(folder))
        except OSError as e:
            self.app.say(T("打不开文件夹：{0}", e), "err")
