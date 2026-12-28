"""
关于页：版本、设置、出问题了、鸣谢。
"""
import os
import sys
import time

from PySide6.QtCore import Qt
from PySide6.QtGui import QGuiApplication

import hub_telemetry
import logbook
import netrec_index
import paths
import ui
import updater
from pages import data_blocks as db
from pages.base import Page
from PySide6.QtWidgets import QSizePolicy
try:
    from i18n import T, tr
except ImportError:
    def tr(s):
        return s

    def T(template, *args, **kw):
        return template.format(*args, **kw)

TAPS = 10
TAP_GAP = 1.5

AUTHOR = "07"
HOME_URL = "https://hellbox.auroraascent.cyou"
SOURCE_URL = "https://github.com/BearKouber/HellBox"
THANKS = [
    ("部分排版", "91"),
    ("增强数据来源", "吃大份"),
    ("分屏", "HalfSugar"),
    ("QoL Mod", "SomeDoggo"),
    ("Dive Harder", "Oct0pu5"),
    ("文本", "Oct0pu5"),
    ("丢战备", "Lhgrzr"),
    ("总体规划与代码", "Claude / Gemini"),
    ("内测名单", "91、HalfSugar、吃大份、K-ON!、Kent、QiQi、Lhgrzr、Six、深海のひとつ星、鬼鬼、Oct0pu5、Chis303、三九 - 塔达林高阶领主、金蒲公英、跑起来！、feng-ye、zz_pleia、Hardmod高难插件生化人、Asyralle、BJ"),
]
NOTICE = ("· HellBox 完全免费且开源，源码: https://www.github.com/BearKouber/HellBox。如果你是花钱买到的，请找卖家退款。\n"
          "· 可以自由修改、再发布，但请保留作者 07 的署名和授权说明（LICENSE），并注明原发布页。\n"
          "· 收录的他人作品归原作者，转发时请一并注明。\n"
          "· 非官方 MOD，与游戏官方无关。使用 MOD 有风险，出了问题可以点击上面的「恢复原版」。\n"
          "· 用到的开源组件：Python、PySide6 / Qt、LuaJIT、Silkscreen 字体，授权说明见 LICENSE。")
CLOSING = ("希望大家能在游戏里找到它本身的乐趣，也希望这个工具能让你玩得开心。\n"
           "请不要滥用，不要影响别的玩家的体验。")


class VersionLabel(ui.Label):
    def __init__(self, text, on_tap):
        super().__init__(text, font=ui.f_zh(9), fg=ui.MUTED)
        self.on_tap = on_tap

    def mousePressEvent(self, e):
        if e.button() == Qt.MouseButton.LeftButton:
            self.on_tap()


class AboutPage(Page):
    key = "about"
    tab = "关于"
    when = ""
    when_color = ui.MINT

    def build(self):
        a = self.app
        self.taps, self.last_tap = 0, 0.0
        note = " ".join(x for x in (a.version, tr(a.version_note)) if x)
        info = ui.Card(self.view, "HELLBOX", "HellBox", fill=ui.YELLOW)
        info.head_lay.addWidget(VersionLabel(note, self.tap), 0, Qt.AlignmentFlag.AlignVCenter)
        info.add(ui.text(info.body, "HELLDIVERS（1 代）MOD 工具：带箱子上车、给好友点赞、刷新星球、选图、玩法、数据修改、指针、语音、战绩等。"))
        info.row("作者", ui.Label(AUTHOR, font=ui.f_zh(11, True)), help="HellBox 的作者（MOD 开发者）。")
        if HOME_URL:
            info.row("发布页", ui.Button(None, "去看看", self._open_home, font=ui.f_zh(9, True), padx=9, pady=2, shadow=2),
                     sub=HOME_URL, help="HellBox 的发布页：下载新版、看更新说明、反馈问题。")
        info.row("源码", ui.Button(None, "去看看", self._open_source, font=ui.f_zh(9, True), padx=9, pady=2, shadow=2),
                 sub=SOURCE_URL, help="HellBox 的源码（MIT 授权，开源）")
        self.upd_info, self.upd_busy = None, False
        self.upd_note = ui.Label("", font=ui.f_zh(9), fg=ui.MUTED)
        self.btn_update = ui.Button(None, "检查更新", self._update_click, kind="accent", font=ui.f_zh(9, True),
                                    padx=9, pady=2, shadow=2)
        info.row("更新", self.btn_update, sub=self.upd_note,
                 help="优先通过官网加速镜像检查与下载新版（失败自动回退 GitHub）。有新版时点「更新」：自动下载校验，HellBox 关掉换上新版再自己打开，设置都保留。")
        self.view.row(info)
        a.after(1500, self._update_result)

        s = ui.Card(self.view, "SET", "设置", fill=ui.MINT)
        self.dev_var = ui.Var(a.dev)
        self.dev_row = s.row("开发者模式", ui.Toggle(None, self.dev_var, command=self._dev_flip),
                             help="开发者版专属：开启完整「数据（修正参数工坊）」与「日志」，可细改潜兵/怪物/出怪/武器/战备/战场机制/触发规则，并导出分享码给发行版玩家。")
        self.dev_row.setVisible(bool(getattr(a, "dev_build", False)))
        allow_plain = bool(getattr(a, "dev_build", False)) and self._load_allow_plain_join()
        self.plain_gate_unlocked = allow_plain
        self.plain_gate_var = ui.Var(allow_plain)
        self.plain_gate_row = s.row(
            "关闭无 MOD 玩家检测",
            ui.Toggle(None, self.plain_gate_var, command=self._plain_gate_flip),
            help="开发者全数据版隐藏开关：开启后你当房主时不再拦截无 MOD 玩家进房，也不会因房内有普通玩家而暂停玩法/数据/修正参数（多人拓展在房内 ≤ 4 人且无额外出发舱座位时同步放行）。点关闭即可恢复检测，热生效。",
        )
        self.plain_gate_row.setVisible(bool(getattr(a, "dev_build", False)) and self.plain_gate_unlocked)
        self.auto_upd_var = ui.Var(updater.auto_check_enabled())
        s.row("启动自动检查更新", ui.Toggle(None, self.auto_upd_var, command=self._auto_upd_flip),
              help="默认开启：打开 HellBox 时自动在后台检查新版（优先官网镜像），发现新版弹出提醒，一键自动下载替换并重启。")
        self.where = ui.Label("", font=ui.f_mono(9), fg=ui.MUTED)
        self.btn_open = ui.Button(None, "打开文件夹", self._open_game, font=ui.f_zh(9, True), padx=9, pady=2, shadow=2)
        s.row("游戏位置", self.btn_open, sub=self.where, help="HellBox 自己找到的游戏文件夹。")
        self.hub_var = ui.Var(hub_telemetry.is_enabled())
        s.row(
            "玩法热度排行",
            ui.Toggle(None, self.hub_var, command=self._hub_flip),
            8,
            ui.Button(None, "查看榜单", self._open_hub, font=ui.f_zh(9, True), padx=9, pady=2, shadow=2),
            sub=hub_telemetry.HUB_URL,
            help="默认开启：打完 5 分钟以上的一局（训练场不算）后，只匿名上传修正参数方便平台做玩法排行榜，不传玩家名，断网自动跳过，可随时关闭。",
        )
        self.view.row(s)

        up = ui.Card(self.view, "REC", "录像", fill=ui.SKY)
        self.rec_var = ui.Var(netrec_index.is_recording_enabled())
        up.row("每局自动录像", ui.Toggle(None, self.rec_var, command=self._rec_flip),
               help="每局对局自动录成回放（游戏数据，不是视频），在「战绩」页点回放就能看。只保留最近 100 局，更早的连同战绩自动删掉。")
        up.row("一键上传", ui.Label("自动压缩直传（支持多选，免翻墙）", font=ui.f_zh(9), fg=ui.MUTED), 8,
               ui.Button(None, "去战绩批量上传", self._open_batch_upload, kind="primary", font=ui.f_zh(9, True), padx=9, pady=2, shadow=2),
               help="作者在做潜兵 AI，需要真人对局录像。点「去战绩批量上传」可直接勾选一局或多局战绩，自动压缩并发送给作者（仅含游戏内数据，无画面和声音，仅作者可见）。传不传由你决定。")
        up.add(ui.text(up.body, "对局默认自动录制并保留最近 100 局。作者在做潜兵 AI，需要真人对局录像；传不传完全由你决定。",
                       muted=True, size=9), top=6)
        self.view.row(up)

        h = ui.Card(self.view, "HELP", "出问题了", fill=ui.SALMON)
        h.row("发给作者", ui.Button(None, "复制诊断信息", self._copy_diag, kind="accent", font=ui.f_zh(9, True),
                                  padx=9, pady=2, shadow=2),
              help="把版本、游戏状态和最近的日志一起复制下来，反馈问题时直接粘贴就行。")
        self.vanilla_note = ui.Label("", font=ui.f_zh(9), fg=ui.MUTED)
        h.row("无法识别游戏文件", a.btn_vanilla, sub=self.vanilla_note,
              help="HellBox 无法识别游戏脚本（可能装过别的 MOD，或其他版本的 HellBox），为安全起见不会修改。点击「恢复原版」：有原版备份就直接换回，没有就让 Steam 检查并修复游戏文件。")
        h.row("卸载", ui.Label("关闭游戏 → 关闭顶部「核心」→ 删除 HellBox 文件夹", font=ui.f_zh(9), fg=ui.MUTED))
        self.view.row(h)

        t = ui.Card(self.view, "THANKS", "鸣谢", fill=ui.TAN)
        for role, names in THANKS:
            if len(names) > 20:
                lbl = ui.Label(names, font=ui.f_zh(10, True), wrap=True)
                lbl.setAlignment(Qt.AlignmentFlag.AlignRight | Qt.AlignmentFlag.AlignVCenter)
                r = t.row(role, lbl)
                # 去掉中间的弹性空白，把剩余宽度全交给可换行文本（右对齐自动折行）
                stretch = r.lay.takeAt(r.lay.count() - 2)
                del stretch
                r.lay.insertSpacing(r.lay.count() - 1, 16)
                r.lay.setStretchFactor(lbl, 1)
            else:
                t.row(role, ui.Label(names, font=ui.f_zh(10, True)))
        # 2026-11-27 用户：「不分先后」从标题挪到卡片右下角，灰色小字（放在卡片的弹性空白后面 = 贴底）
        order = ui.Label("不分先后", font=ui.f_zh(9), fg=ui.MUTED)
        order.setContentsMargins(2, 0, 16, 10)
        t.lay.addWidget(order, 0, Qt.AlignmentFlag.AlignRight)
        d = ui.Card(self.view, "NOTICE", "声明", fill=ui.SKY)
        d.add(ui.text(d.body, NOTICE, size=9))
        self.view.row(t)
        self.view.row(d)

        last = ui.Card(self.view, "LAST", "写在最后", fill=ui.MINT)
        last.add(ui.text(last.body, CLOSING, size=10))
        last.add(ui.Label("—— " + AUTHOR, font=ui.f_zh(10, True), fg=ui.MUTED), top=4, align=Qt.AlignmentFlag.AlignRight)
        self.view.row(last)

    # ---------------------------------------------------------------- 开发者模式与全数据版无 MOD 检测隐藏开关
    def _load_allow_plain_join(self):
        if not getattr(self.app, "dev_build", False):
            return False
        try:
            import hellbox_options
            return bool(hellbox_options.load().get("allow_plain_join", False))
        except Exception:
            return False

    def tap(self):
        if not getattr(self.app, "dev_build", False):
            return
        now = time.monotonic()
        self.taps = self.taps + 1 if now - self.last_tap <= TAP_GAP else 1
        self.last_tap = now
        if self.plain_gate_var.get():
            if self.taps >= 3:
                self.app.say("已关闭无 MOD 玩家检测（可在「设置」中点开关恢复检测）。", "info")
            return
        left = TAPS - self.taps
        if left <= 0:
            self.taps = 0
            self.plain_gate_unlocked = True
            self.plain_gate_row.setVisible(True)
            self.plain_gate_var.set(True)
            self._plain_gate_flip()
        elif left <= 5:
            self.app.say(T("还需点击 {0} 次即可关闭无 MOD 玩家检测。", left), "info")

    def _plain_gate_flip(self):
        if not getattr(self.app, "dev_build", False):
            self.plain_gate_var.set(False)
            self.plain_gate_row.setVisible(False)
            return
        on = bool(self.plain_gate_var.get())
        self.plain_gate_unlocked = True
        self.plain_gate_row.setVisible(True)
        if "--check-ui" not in sys.argv:
            try:
                import build
                import hellbox_options
                hellbox_options.save({"allow_plain_join": on})
                build.write_live_options()
            except OSError as e:
                self.app.say(T("保存失败：{0}", e), "err")
                self.plain_gate_var.set(self._load_allow_plain_join())
                return
        self.app.say(
            "已关闭无 MOD 玩家检测（热生效）：当房主时不再拦截无 MOD 玩家，玩法与数据照常生效；可在「设置」中点开关恢复检测。"
            if on else
            "已恢复无 MOD 玩家检测（热生效）：将重新拦截无 MOD 玩家并在有普通玩家时自动暂停玩法。",
            "ok",
        )

    def _dev_flip(self):
        if not getattr(self.app, "dev_build", False):
            self.dev_var.set(False)
            return
        on = bool(self.dev_var.get())
        self.app.set_dev(on)
        self.dev_row.setVisible(True)
        self.app.say("开发者模式已开启：开放完整「数据（修正参数工坊）」与「日志」。" if self.app.dev else "已切换为发行版视图（数据编辑器与日志已隐藏）。", "ok")

    def set_dev(self, on):
        if self.dev_var.get() != on:
            self.dev_var.set(on)
        self.dev_row.setVisible(bool(getattr(self.app, "dev_build", False)))

    # ---------------------------------------------------------------- 上传回放
    def _open_batch_upload(self):
        self.app.show_page("results")
        res_page = next((p for p in getattr(self.app, "pages", []) if getattr(p, "key", None) == "results"), None)
        if res_page is not None and hasattr(res_page, "_open_batch_upload"):
            self.app.after(120, res_page._open_batch_upload)

    # ---------------------------------------------------------------- 其他
    def _open_home(self):
        import webbrowser
        webbrowser.open(HOME_URL)

    def _open_source(self):
        import webbrowser
        webbrowser.open(SOURCE_URL)

    def _rec_flip(self):
        on = bool(self.rec_var.get())
        try:
            netrec_index.set_recording_enabled(on)
        except OSError as e:
            self.app.say(T("录像开关没改成：{0}", e), "err")
            self.rec_var.set(netrec_index.is_recording_enabled())
            return
        self.app.say("已开启每局自动录像，下一局生效。" if on else "已关闭每局自动录像，下一局生效。", "ok")

    def _open_hub(self):
        import webbrowser
        webbrowser.open(hub_telemetry.HUB_URL)

    def _hub_flip(self):
        on = bool(self.hub_var.get())
        try:
            hub_telemetry.set_enabled(on)
        except OSError as e:
            self.app.say(T("保存失败：{0}", e), "err")
            return
        self.app.say("已开启匿名玩法热度统计。" if on else "已关闭玩法热度统计，并清空本地待传队列。", "ok")

    def _auto_upd_flip(self):
        on = bool(self.auto_upd_var.get())
        try:
            updater.set_auto_check_enabled(on)
        except OSError as e:
            self.app.say(T("保存失败：{0}", e), "err")
            self.auto_upd_var.set(updater.auto_check_enabled())
            return
        self.app.say("已开启启动自动检查更新。" if on else "已关闭启动自动检查更新（仍可在「关于」页手动检查）。", "ok")

    # ---------------------------------------------------------------- 检查更新（2026-11-26 用户要）
    def _app_dir(self):
        return paths.EXE_DIR if paths.FROZEN else paths.ROOT

    def set_update_info(self, info):
        self.upd_info = info
        if info and info.get("newer"):
            self.upd_note.config(text=T("有新版 {0}（现在 {1}）", info["version"], self.app.version), fg=ui.BAD)
            self.btn_update.set_text(T("更新到 {0}", info["version"]))
        elif info:
            self.upd_note.config(text=T("已经是最新（最新是 {0}）", info["version"]), fg=ui.MUTED)

    def _update_click(self):
        if self.upd_busy:
            return
        info = self.upd_info
        if info and info["newer"]:
            self._update_install(info)
        else:
            self._update_check()

    def _update_check(self):
        self.upd_busy = True
        self.btn_update.set_enabled(False)
        self.upd_note.config(text="正在检查…", fg=ui.MUTED)

        def done(ok, res):
            self.upd_busy = False
            self.btn_update.set_enabled(True)
            if not ok:
                self.upd_note.config(text=str(res), fg=ui.BAD)
                self.app.say(T("检查更新失败：{0}", res), "warn")
                return
            self.set_update_info(res)
            if hasattr(self.app, "set_header_update"):
                self.app.set_header_update(res)
            if res["newer"]:
                self.app.say(T("有新版 {0}，点「更新到 {0}」就能更新。", res["version"]), "info")
            else:
                self.app.say("已经是最新版。", "ok")

        self.app.bg(lambda: updater.check(self.app.version), done)

    def _update_install(self, info, *, confirmed=False):
        if self.upd_busy:
            return
        app_dir = self._app_dir()
        why = updater.can_self_update(app_dir)
        if why:
            self.app.warn(T("{0}\n\n新版下载页：{1}", why, info["page"]))
            return
        if self.app.busy:
            self.app.say("正在修改游戏文件，请等它做完再更新。", "warn")
            return
        if not confirmed and not self.app.ask(T("更新到 {0}？\n\n下载好以后 HellBox 会自己关掉，换上新版再打开，设置都保留。\n"
                                                "游戏开着也没关系，新版的游戏内功能等关掉游戏后自动装上。", info["version"])):
            return
        self.upd_busy = True
        self.btn_update.set_enabled(False)
        self.upd_note.config(text="正在下载…", fg=ui.MUTED)
        last = [0.0]

        def progress(got, total):
            now = time.monotonic()
            if now - last[0] < 0.3 and got < total:
                return
            last[0] = now
            pct = min(100, got * 100 // total)
            self.app.later(lambda: self.upd_note.config(text=T("正在下载… {0}%（{1:.1f} / {2:.1f} MB）", pct, got / 1e6, total / 1e6)))

        def work():
            zip_path = updater.download(info, progress)
            self.app.later(lambda: self.upd_note.config(text="正在解压…"))
            return updater.unpack(zip_path)

        def done(ok, res):
            self.upd_busy = False
            self.btn_update.set_enabled(True)
            if not ok:
                self.upd_note.config(text=str(res), fg=ui.BAD)
                self.app.error(T("更新没完成：{0}\n\n也可以去下载页手动换新版：{1}", res, info["page"]))
                return
            try:
                updater.launch_swap(res, app_dir, info["version"])
            except OSError as e:
                self.app.error(T("更新没完成：{0}", e))
                return
            self.upd_note.config(text="HellBox 马上关掉，换上新版后自动打开…")
            logbook.write("INFO", "HellBox", f"update to {info['version']}: restarting")
            import alive
            from PySide6.QtWidgets import QApplication
            alive.keep_on_exit = True  # 更新完新版接着写心跳，中间不算关
            self.app.after(600, QApplication.quit)

        self.app.bg(work, done)

    def _update_result(self):
        res = updater.take_result()
        if not res:
            return
        status, version, detail = res
        same = updater.parse_version(version) == updater.parse_version(self.app.version)
        if status == "ok" and same:
            updater.cleanup()
            self.app.say(T("已更新到 {0}。", version), "ok")
        elif status == "ok":
            self.app.warn(T("更新到 {0} 好像没成功：现在还是 {1}。可以去下载页手动换新版：{2}", version, self.app.version, updater.PAGE))
        else:
            self.app.error(T("更新到 {0} 没完成（{1}），现在还是旧版，设置没动。\n"
                             "多半是文件被占用：关掉杀毒软件拦截或重启电脑后再点一次，也可以去下载页手动换新版：{2}",
                             version, detail, updater.PAGE))

    def _open_game(self):
        d = self.app.state.get("game_dir")
        if d and os.path.isdir(d):
            os.startfile(d)

    def _copy_diag(self):
        st = self.app.state
        head = [f"HellBox {self.app.version} {self.app.version_note}",
                f"script={st.get('script')} cursor={st.get('cursor')} running={st.get('running')}",
                f"game_dir={st.get('game_dir')}", f"dev={self.app.dev}", ""]

        def work():
            from pages.logs import line
            return [line(r) for r in logbook.entries()[-200:]]

        def done(ok, lines):
            text = "\n".join(head + (lines if ok else [T("(读日志失败：{0})", lines)]))
            QGuiApplication.clipboard().setText(text)
            self.app.say("诊断信息已复制，可直接粘贴到群聊中。", "ok")

        self.app.bg(work, done)

    def sync(self):
        st = self.app.state
        where = st.get("game_dir") or "…"
        drive, rest = os.path.splitdrive(where)
        if drive:
            where = drive.upper() + rest
        self.where.config(text=where)
        self.btn_open.set_enabled(bool(st.get("game_dir")))
        unknown = "unknown" in (st.get("script"), st.get("cursor"))
        self.vanilla_note.config(text="无法识别：点击右侧「恢复原版」" if unknown else "现在没问题",
                                 fg=ui.BAD if unknown else ui.MUTED)
