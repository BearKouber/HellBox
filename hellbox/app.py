"""
HellBox：HD1 工具箱

运行：  .venv\\Scripts\\pythonw hellbox\\app.py [--page quick]
打包：  python hellbox\\make_exe.py
"""

import gc
import os
import queue
import sys
import threading
try:
    from i18n import T, tr
except ImportError:
    def tr(s):
        return s

    def T(template, *args, **kw):
        return template.format(*args, **kw)

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import paths  # noqa: E402

from PySide6.QtCore import Qt, QTimer  # noqa: E402
from PySide6.QtGui import QIcon  # noqa: E402
from PySide6.QtWidgets import QApplication, QStackedWidget, QWidget  # noqa: E402

import alive  # noqa: E402
import hub_telemetry  # noqa: E402
import i18n  # noqa: E402
import logbook  # noqa: E402
import music_engine  # noqa: E402
import netrec_index  # noqa: E402
import ui  # noqa: E402

VERSION = "V1.20.8"  # 2026-12-11 V1.20.8：「更好的怪物平衡」全面重做（取消全局 1.25× 移速、N12～N15 巡逻全非重型等概率随机同刷协同与 N15 重甲、N12～N15 警报与报复波次立体协同重做）；新增「N12～N15 快捷配怪」自定义修正参数（支持官网工坊按 N+N 快捷配巡逻抽奖池与波次分组，分享码节位 20）；三族混编报复关升级为多族并行完整波次与击杀目标按族翻倍；修复巨人模式死亡/复活卡成 1 帧、联机掉帧与闪退；合并 HealthComponent.command_master 单层总线并清理热路径与录屏每帧 GC 分配。
VERSION_NOTE = ""
POLL_MS = 2000
GC_INTERVAL_MS = 30000


class _BgPool:
    """固定数量 daemon 后台线程，避免高频轮询反复创建/销毁线程，且退出不阻塞。"""

    def __init__(self, size=3):
        self._q = queue.Queue()
        for i in range(size):
            threading.Thread(target=self._run, name=f"hellbox-bg-{i}", daemon=True).start()

    def submit(self, fn):
        self._q.put(fn)

    def _run(self):
        while True:
            fn = self._q.get()
            try:
                fn()
            except Exception as e:
                logbook.exception("HellBox 后台", e)
            finally:
                self._q.task_done()


UNKNOWN_HELP = ("HellBox 无法识别游戏脚本（可能装过别的 MOD，或其他版本的 HellBox），为安全起见不会修改。"
                "点击右上角「恢复原版」：有原版备份就直接换回，没有就让 Steam 检查并修复游戏文件。")


class App(QWidget):
    def __init__(self):
        super().__init__()
        self.busy = False
        self.busy_text = ""
        self.busy_since = 0.0
        self.state = {"running": None, "script": None, "cursor": None, "game_dir": ""}
        self.pending_install = False
        self.auto_updated = False
        self.old_told = False
        self.unknown_told = False
        self.bridge = ui.Bridge()
        self._bg_pool = _BgPool(size=3)
        self.pages = []
        self.current = None
        self.root = self
        self.version, self.version_note = VERSION, VERSION_NOTE

        self.dev_build = paths.is_dev_build()
        note = VERSION_NOTE
        if not note:
            if self.dev_build:
                note = "开发者全数据版"
            elif "--public-preview" in sys.argv:
                note = "发行版预览"
        self.version_note = note
        self.setWindowTitle(" ".join(x for x in ("HellBox", VERSION, tr(note)) if x))
        ui.filled(self, ui.BG)
        self.resize(980, 700)
        self.setMinimumSize(880, 600)
        for name in ("icon.ico", "icon.png"):
            path = os.path.join(paths.RES, name)
            if os.path.exists(path):
                self.setWindowIcon(QIcon(path))
                break

        outer = ui.QVBoxLayout(self)
        outer.setContentsMargins(18, 16, 12, 12)
        panel = ui.Box(self, fill=ui.PANEL, border=3, shadow=7)
        outer.addWidget(panel)
        lay = panel.lay
        # 开发者版默认直接开启全数据开发者模式；发行版无开发者模式（K-ON 模式已移除）
        self.dev = bool(self.dev_build)
        lay.addWidget(self._build_header())
        lay.addWidget(ui.ink_line(3))

        body, bl = ui.hbox()
        self.nav_slot, self.nav_lay = ui.vbox()
        bl.addWidget(self.nav_slot)
        self.stage = QStackedWidget()
        bl.addWidget(self.stage, 1)
        lay.addWidget(body, 1)
        lay.addWidget(ui.ink_line(2))

        self.footer = ui.Footer()
        ui.set_hint_target(self.footer.hint, self.footer.unhint)
        lay.addWidget(self.footer)

        err = paths.setup()
        if err:
            self._fatal(err)
            return

        if "--check-ui" not in sys.argv:
            clear_split_session()
            try:
                netrec_index.ensure_default_recording()
            except OSError as e:
                logbook.warn("HellBox", f"netrec init failed: {e}")
            try:
                import build
                build.write_live_options()
            except OSError as e:
                logbook.warn("HellBox", f"live options init failed: {e}")

        from pages import DEV_ONLY, NAV, NAV_BOTTOM, PAGES
        self.dev_only = DEV_ONLY
        self.pages = [P(self, self.stage) for P in PAGES]
        for p in self.pages:
            self.stage.addWidget(p.view)
        names = {p.key: p.tab for p in self.pages}
        groups = [(title, [(k, names[k]) for k in keys if k in names]) for title, keys in NAV]
        listed = {k for _t, keys in NAV for k in keys} | set(NAV_BOTTOM)
        extra = [(p.key, p.tab) for p in self.pages if p.key not in listed]
        if extra:
            groups.append(("其他", extra))
        self.nav = ui.NavList(groups, [(k, names[k]) for k in NAV_BOTTOM if k in names], self.show_page)
        self.nav_lay.addWidget(self.nav, 1)
        self.set_dev(self.dev, quiet=True)
        self.show_page(self.pages[0].key)
        self.refresh_status()
        if "--check-ui" not in sys.argv:
            def _startup_records():
                netrec_index.migrate_custom_netrec_dir()
                from pages import results as results_mod
                results_mod.prune_startup()
            self.bg(_startup_records)
            self._telemetry = hub_telemetry.TelemetryWorker(
                VERSION,
                is_game_running=lambda: bool(self.state.get("running")),
            )
            self._telemetry.start()
            if hub_telemetry.should_prompt():
                self.after(900, self._startup_notice)
            self.after(0, self._migrate_backup)
            self.after(2200, self._startup_update_check)
        self._poll_game()

    def _migrate_backup(self):
        """2026-12-03 用户定：原版备份从 C 盘（APPDATA）搬到游戏文件夹。走 self.run，搬的时候别的安装 / 自动更新会等它。"""
        try:
            import build
            import places
            if not os.path.isdir(places.hb("backup")):
                return
            if os.path.normcase(os.path.abspath(build.backup_root())) == os.path.normcase(os.path.abspath(places.hb("backup"))):
                return
        except Exception as e:
            logbook.warn("HellBox", f"backup migrate check failed: {e!r}")
            return

        def work():
            n = build.migrate_backup()
            return T("原版备份已搬到游戏文件夹（{0} 个文件）。", n)
        self.run(work, working="正在把原版备份从 C 盘搬到游戏文件夹…")

    def _startup_notice(self):
        """2026-12-05 用户定：合并启动提示为单窗；默认开启自动上传（只上传修正参数做平台玩法排行榜）与自动录像，可在「关于」页关闭；可勾「不再提醒」，否则每天只提醒一次。"""
        try:
            if not hub_telemetry.should_prompt():
                return
            hub_telemetry.mark_prompted()
        except Exception as e:
            logbook.warn("HellBox", f"startup notice check failed: {e!r}")
            return
        d = ui.MessageDialog(
            self,
            "HellBox 默认开启玩法热度匿名上传（只上传修正参数，方便平台做玩法排行榜，不传玩家名）与每局自动录像（只保留最近 100 局，可在「战绩」页回放）。\n\n"
            "如需关闭，可随时前往「关于」页关闭。",
            "info", "知道了", check="不再提醒", title="使用提示")
        d.exec()
        if d.check_var.get():
            try:
                hub_telemetry.set_no_remind(True)
            except Exception as e:
                logbook.warn("HellBox", f"startup notice no_remind save failed: {e!r}")

    def _about_page(self):
        return next((p for p in getattr(self, "pages", []) if getattr(p, "key", None) == "about"), None)

    def set_header_update(self, info):
        self._header_upd_info = info if (info and info.get("newer")) else None
        if hasattr(self, "btn_update_head"):
            if self._header_upd_info:
                self.btn_update_head.set_text(T("更新 {0}", self._header_upd_info["version"]))
                self.btn_update_head.setVisible(True)
            else:
                self.btn_update_head.setVisible(False)

    def _head_update_click(self):
        info = self._header_upd_info
        if not info or not info.get("newer"):
            return
        about = self._about_page()
        self.show_page("about")
        if about is not None:
            about.set_update_info(info)
            about._update_install(info)

    def _startup_update_check(self):
        import updater
        if "--check-ui" in sys.argv or not updater.auto_check_enabled():
            return

        def done(ok, res):
            if not ok or not isinstance(res, dict) or not res.get("newer"):
                return
            self.set_header_update(res)
            about = self._about_page()
            if about is not None:
                about.set_update_info(res)
            app_dir = paths.EXE_DIR if paths.FROZEN else paths.ROOT
            if updater.can_self_update(app_dir) is not None:
                return
            if res["version"] == updater.skipped_version():
                return
            self._prompt_startup_update(res)

        self.bg(lambda: updater.check(VERSION), done)

    def _prompt_startup_update(self, info):
        import updater
        if QApplication.activeModalWidget() is not None:
            self.after(2000, lambda: self._prompt_startup_update(info))
            return
        if self.busy:
            self.after(2000, lambda: self._prompt_startup_update(info))
            return
        ok, skip = ui.ask_with_check(
            self,
            T(
                "发现新版本 {0}（当前 {1}），是否现在自动更新？\n\n"
                "点击「立即更新」后将自动下载安装包、校验完成后替换新版并重新打开 HellBox，所有设置和战绩都会保留。",
                info["version"],
                VERSION,
            ),
            "立即更新",
            "稍后再说",
            "此版本不再提醒",
            title="发现新版本",
            kind="info",
        )
        if skip:
            try:
                updater.set_skipped_version(info["version"])
            except OSError:
                pass
        if ok:
            about = self._about_page()
            self.show_page("about")
            if about is not None:
                about.set_update_info(info)
                about._update_install(info, confirmed=True)

    # ------------------------------------------------------------ 顶栏
    def _build_header(self):
        head, hl = ui.hbox(margins=(20, 0, 18, 0))
        head.setFixedHeight(52)
        ui.filled(head, ui.HEADER)
        VC = Qt.AlignmentFlag.AlignVCenter
        hl.addWidget(ui.Label("HELLBOX", font=ui.f_pixel(15)), 0, VC)
        hl.addSpacing(10)
        hl.addWidget(ui.Tag(head, VERSION, fill=ui.CARD, font=ui.f_pixel(8, False)), 0, VC)
        hl.addSpacing(8)
        self.dev_tag = ui.Tag(head, "DEV", fill=ui.SALMON, font=ui.f_pixel(8))
        ui.hover_help(self.dev_tag, "开发者模式", "开启：数据页可修改敌人和武器数据，新增「日志」")
        hl.addWidget(self.dev_tag, 0, VC)
        hl.addSpacing(8)
        self._header_upd_info = None
        self.btn_update_head = ui.Button(head, "发现新版", self._head_update_click, kind="primary",
                                         font=ui.f_zh(9, True), padx=9, pady=2, shadow=2)
        ui.hover_help(self.btn_update_head, "发现新版本", "点击立即自动下载新版 HellBox，校验完成后自动替换并重新打开，所有设置与战绩都会保留。")
        self.btn_update_head.setVisible(False)
        hl.addWidget(self.btn_update_head, 0, VC)
        hl.addStretch(1)
        self.btn_vanilla_head = ui.Button(head, "恢复原版", self._restore_vanilla, kind="danger",
                                          font=ui.f_zh(9, True), padx=9, pady=2, shadow=2)
        self.btn_vanilla_head.setVisible(False)
        hl.addWidget(self.btn_vanilla_head, 0, VC)
        hl.addSpacing(10)

        core_wrap, cl = ui.hbox(head, spacing=6)
        self.core_label = ui.Label("核心", font=ui.f_zh(9, True), fg=ui.INK)
        self.master_on = ui.Var(False)
        self.master_seg = ui.Var("off")
        self.master = ui.Segmented(core_wrap, [("on", "开"), ("off", "关")], self.master_seg,
                                   command=self._flip_master_seg, font=ui.f_zh(9, True), padx=7, pady=2, shadow=2,
                                   color=ui.SALMON)
        self.master.blocked = self._master_blocked
        cl.addWidget(self.core_label, 0, VC)
        cl.addWidget(self.master, 0, VC)
        ui.hover_help(core_wrap, "核心", "HellBox 所有功能的总开关：开 = 装进游戏，关 = 换回原版文件。切换前先关游戏。")
        hl.addWidget(core_wrap, 0, VC)
        hl.addSpacing(14)

        self.lang = ui.Var(i18n.LANG)
        hl.addWidget(ui.Segmented(head, [("zh", "CN"), ("en", "EN")], self.lang, command=self._switch_lang,
                                  font=ui.f_mono(9, True), padx=7, pady=2, shadow=2), 0, VC)
        hl.addSpacing(14)
        self.chip_game = ui.Chip(head, "游戏")
        hl.addWidget(self.chip_game, 0, VC)

        self.btn_vanilla = ui.Button(None, "恢复原版", self._restore_vanilla, font=ui.f_zh(9, True),
                                     padx=9, pady=2, shadow=2)
        return head

    # ------------------------------------------------------------ 开发者模式
    def set_dev(self, on, quiet=False):
        on = bool(on) and bool(getattr(self, "dev_build", False))
        self.dev = on
        self.dev_tag.setVisible(self.dev)
        for p in self.pages:
            p.set_dev(self.dev)
        self._apply_nav()

    def hidden_pages(self):
        return set() if self.dev else set(getattr(self, "dev_only", ()))

    def _apply_nav(self):
        hidden = self.hidden_pages()
        if getattr(self, "nav", None) is not None:
            self.nav.set_labels()
            self.nav.set_hidden(hidden)
        if self.current is not None and self.current.key in hidden:
            self.show_page("about")
        self._drop_hidden()

    def _drop_hidden(self):
        """2026-11-28 用户定：看不到的设置一律按原版。普通模式没有「数据」「玩法」「昵称」，这几页以前的改动清回原版；
        开发者模式只认在开发者模式里点的（数据页的滑条 / K-ON 增强不算），K-ON 只认 K-ON 页上的。
        清掉的不会自己回来，换到别的模式要重新点。启动时和每次换模式都走一遍；界面自检不动设置。"""
        if "--check-ui" in sys.argv or not getattr(self, "pages", None):
            return
        hidden = self.hidden_pages()
        for p in self.pages:
            fn = getattr(p, "drop_hidden_settings", None)
            if fn is None:
                continue
            try:
                fn(p.key in hidden)
            except Exception as e:
                logbook.warn("HellBox", f"drop_hidden {p.key}: {e}")

    def _master_reason(self):
        script = self.state["script"]
        if self.busy:
            return self._busy_hint()
        if script == "unknown":
            return "游戏脚本被其他 MOD 改过，暂不修改；可点「恢复原版」。"
        if self.state.get("cursor") == "unknown":
            return "指针文件被其他 MOD 改过，暂不修改；可点「恢复原版」。"
        if self.state["running"]:
            return "请先关闭游戏再切换。"
        if script is None or self.state["running"] is None:
            return "正在读取游戏状态…"
        return ""

    def _master_blocked(self):
        reason = self._master_reason()
        if reason:
            self.say(reason, "warn")

    def _flip_master_seg(self, val):
        self.master_on.set(val == "on")
        self._flip_master()

    def _flip_master(self):
        on = bool(self.master_on.get())

        def install_all():
            import build
            import cursor_mod
            build.install()
            cursor_mod.apply_saved()
            return "HellBox 已安装"

        def restore_all():
            import build
            import cursor_mod
            left = build.restore()
            cursor_mod.restore(keep_setting=True)
            if left:
                return T("已恢复原版。有 {0} 个地图文件当初选了不备份，还是鬼城配色（不影响正常玩）；"
                         "要完全恢复原版，请在 Steam 里验证游戏文件完整性。", left)
            return "已恢复原版。"

        if on:
            if not self._ask_map_backup():
                self.master_on.set(False)
                self.master_seg.set("off")
                return
            self.run(install_all, working="正在安装 HellBox（第一次可能需要几分钟），请先别开游戏")
        else:
            self.run(restore_all, working="正在还原游戏")

    MAP_BACKUP_TEXT = (
        "第一次开启「核心」时，要给 45 个地图文件换上鬼城配色。请选择是否备份原版地图：\n\n"
        "· 备份地图：多占约 1.3GB，第一次更慢；以后关闭右上角「核心」即可一键恢复原版。\n"
        "· 不备份：快很多；以后要恢复原版地图，需要在 Steam 中「验证游戏文件完整性」"
        "（Steam 会重新下载改过的 45 个地图文件）。\n\n"
        "无论选哪个，游戏脚本的小备份都会保留；以后更新 HellBox 也不受影响。")

    def _ask_map_backup(self):
        import build
        try:
            if build.map_backup_choice() is not None:
                return True
        except OSError:
            return True
        pick = ui.choose(self, self.MAP_BACKUP_TEXT, "备份地图", "不备份")
        if pick is None:
            return False
        try:
            build.set_map_backup_choice(pick == "first")
        except OSError as e:
            self.error(T("没存上：{0}", e))
            return False
        return True

    def _restore_vanilla(self):
        if self.busy or self.state["running"] is not False:
            self.say("请先关闭游戏。", "warn")
            return

        fix_script = self.state.get("script") == "unknown"
        fix_cursor = self.state.get("cursor") == "unknown"

        def check():
            import build
            import cursor_mod
            return ((not fix_script or build.has_vanilla_backup())
                    and (not fix_cursor or cursor_mod.has_vanilla_backup()))

        def restore_parts():
            import build
            import cursor_mod
            if fix_script:
                build.restore()
            if fix_cursor:
                cursor_mod.restore()
            return "已恢复原版"

        def done(ok, has):
            import build
            if not ok:
                self.error(T('没有完成：{0}', has))
            elif has:
                if self.ask("找到了原版备份\n用它还原游戏吗？"):
                    self.run(restore_parts, working="正在恢复原版")
            elif self.ask("这台电脑上没有原版备份。\n要让 Steam 检查并修复游戏文件吗？"):
                try:
                    build.open_steam_verify()
                except OSError as e:
                    self.error(T('打不开 Steam：{0}', e))
                    return
                self.say("已开始验证游戏完整性", "info")
                self._steam_wait(120)

        self.bg(check, done)

    def _steam_wait(self, left):
        if "unknown" not in (self.state.get("script"), self.state.get("cursor")) or left <= 0:
            if self.state.get("script") == "off":
                self.say("Steam 已还原游戏文件", "ok")
            return
        if not self.busy:
            self.refresh_status()
        self.after(5000, lambda: self._steam_wait(left - 1))

    def _switch_lang(self, lang):
        if self.busy:
            self.lang.set(i18n.LANG)
            self.say("正在修改游戏文件，请勿操作", "warn")
            return
        try:
            i18n.set_lang(lang)
        except OSError as e:
            self.lang.set(i18n.LANG)
            self.say(T("没有完成：{0}", e), "err")
            return
        from PySide6.QtCore import QProcess
        extra = ["--page", self.current.key] if self.current else []
        if getattr(sys, "frozen", False):
            QProcess.startDetached(sys.executable, extra)
        else:
            QProcess.startDetached(sys.executable, [os.path.abspath(__file__), *extra])
        alive.keep_on_exit = True  # 换语言重开：新的接着写心跳，中间不算关
        QApplication.quit()

    def mod_on(self):
        return self.state["script"] in ("on", "old")

    def _fatal(self, err):
        page = ui.DotPage()
        self.stage.addWidget(page)
        card = ui.Card(page, "ERROR", "打不开", fill=ui.SALMON)
        card.add(ui.text(card.body, err))
        page.row(card)
        self.say(err.splitlines()[0], "err")

    # ------------------------------------------------------------ 页面
    def show_page(self, key):
        if key in self.hidden_pages():
            key = "about"
        for p in self.pages:
            if p.key == key:
                if self.current is not p:
                    self.current = p
                    self.stage.setCurrentWidget(p.view)
                    self.nav.select(key)
                    p.on_show()
                return

    def master_note(self):
        script = self.state["script"]
        reason = self._master_reason()
        if reason:
            return tr(reason)
        if script == "old":
            return tr("MOD 有新版本，关闭游戏后会自动更新")
        return tr({"on": "已装好", "off": "没开：游戏是原版", "unknown": "无法识别游戏文件"}.get(script, ""))

    def _sync_master_ui(self):
        running = self.state["running"]
        if running is None:
            self.chip_game.set("…", ui.DISABLED)
        else:
            self.chip_game.set("运行中" if running else "未运行", ui.YELLOW if running else ui.DISABLED)
        script = self.state["script"]
        unknown = "unknown" in (script, self.state.get("cursor"))
        on = self.mod_on()
        self.btn_vanilla_head.setVisible(not self.busy and unknown)
        self.btn_vanilla_head.set_enabled(unknown and not self.busy and running is False)
        if not self.busy:
            if self.master_on.get() != on:
                self.master_on.set(on)
            want_seg = "on" if on else "off"
            if self.master_seg.get() != want_seg:
                self.master_seg.set(want_seg)
        self.master.set_color(ui.MINT if on else ui.SALMON)
        self.core_label.config(fg=ui.BAD if (script in ("off", "unknown") or unknown) else ui.INK)
        self.master.set_enabled(not self.busy and running is False and script not in (None, "unknown"))
        self.btn_vanilla.set_enabled(unknown and not self.busy and running is False)

    def sync(self):
        running = self.state["running"]
        script = self.state["script"]
        unknown = "unknown" in (script, self.state.get("cursor"))
        self._sync_master_ui()
        tip = tr(UNKNOWN_HELP) if unknown and not self.busy else ""
        if tip and not self.unknown_told:
            self.unknown_told = True
            self.say(UNKNOWN_HELP, "warn")
        if script == "old" and running and not self.old_told:
            self.old_told = True
            self.say("游戏里还是旧版 MOD，新加的功能在游戏里用不了。关掉游戏后 HellBox 会自动更新。", "warn")
        if script == "old" and running is False and not self.busy and not self.auto_updated and "--check-ui" not in sys.argv:
            import build
            self.auto_updated = True
            self.after(0, lambda: self.run(build.install, "HellBox 已更新到最新版本。", "HellBox 是旧版本，正在更新…"))
        for p in self.pages:
            try:
                p.sync()
            except Exception as e:
                logbook.exception("HellBox", e)

    # ------------------------------------------------------------ 后台任务
    def later(self, fn):
        try:
            self.bridge.call.emit(fn)
        except RuntimeError:
            pass

    def after(self, ms, fn):
        return ui.after(ms, fn)

    def bg(self, work, done=None):
        def go():
            try:
                res = (True, work())
            except Exception as e:
                logbook.exception("HellBox", e)
                res = (False, e)
            if done:
                self.later(lambda: done(*res))
        self._bg_pool.submit(go)

    def _busy_hint(self):
        import time
        sec = int(time.monotonic() - self.busy_since)
        step = getattr(self, "busy_step", None)
        if step:
            return T('{0}（鬼城地图：{1} / {2}，{3} 秒）', self.busy_text.rstrip('…'), step[0], step[1], sec)
        return T('{0}（{1} 秒）', self.busy_text.rstrip('…'), sec)

    def _busy_tick(self):
        if not self.busy:
            return
        self.footer.say(self._busy_hint(), "warn")
        self.after(1000, self._busy_tick)

    def run(self, action, ok_msg=None, working="处理中…"):
        import time
        if self.busy:
            return
        self.busy = True
        self.busy_text = working
        self.busy_since = time.monotonic()
        self.busy_step = None
        try:
            import build
            build.PROGRESS = lambda i, n: setattr(self, "busy_step", (i, n))
        except ImportError:
            pass
        self.say(working, "info")
        self.sync()
        self._busy_tick()

        def done(ok, res):
            self.busy = False
            self.busy_text = ""
            if ok:
                self.say(res if isinstance(res, str) else (ok_msg or "完成。"), "ok")
            else:
                self.say(T('没有完成：{0}', i18n.tr(str(res))), "err")
                ui.message(self, str(res), "error")
            self.refresh_status()

        self.bg(action, done)

    def say(self, text, kind="info"):
        if kind == "err":
            logbook.error("HellBox", text)
        elif kind == "warn":
            logbook.warn("HellBox", text)
        self.footer.say(text, kind)

    # ------------------------------------------------------------ 弹窗（页面用）
    def warn(self, text):
        logbook.warn("HellBox", text)
        ui.message(self, text, "warn")

    def error(self, text):
        logbook.error("HellBox", text)
        ui.message(self, text, "error")

    def ask(self, text):
        return ui.message(self, text, "ask", ok="是", cancel="否")

    # ------------------------------------------------------------ 状态
    def refresh_status(self):
        def work():
            import build
            import cursor_mod
            out = {"game_dir": build.game_dir()}
            for key, fn in (("script", build.status), ("cursor", cursor_mod.status)):
                try:
                    out[key] = fn()
                except Exception:
                    out[key] = "unknown"
            return out

        def done(ok, res):
            if ok:
                self.state.update(res)
            else:
                self.say(T('读取游戏失败：{0}', res), "err")
            self.sync()

        self.bg(work, done)

    def _poll_game(self):
        def work():
            import build
            return build.game_running()

        def done(ok, running):
            if ok:
                self._on_game(running)
            self.after(POLL_MS, self._poll_game)

        self.bg(work, done)

    _admin_asked = False

    def _check_admin(self):
        """先开 HellBox、后开管理员身份的游戏：问一次要不要以管理员身份重启（见 elevate.py）。"""
        import elevate
        if self._admin_asked or not elevate.may_ask():
            return

        def done(ok, need):
            if not (ok and need) or self._admin_asked:
                return
            if self.busy:
                self.after(5000, self._check_admin)
                return
            self._admin_asked = True
            if not self.ask(T("游戏是以管理员身份运行的，HellBox 的权限比它低：游戏开着时改名字、改潜兵页的设置会失败。\n"
                              "现在以管理员身份重新打开 HellBox 吗？")):
                return
            extra = ["--page", self.current.key] if self.current else []
            try:
                if elevate.relaunch(extra):
                    alive.keep_on_exit = True  # 以管理员身份重开：新的接着写心跳，中间不算关
                    QApplication.quit()
            except OSError as e:
                self.say(T("没法以管理员身份启动：{0}", e), "err")

        self.bg(elevate.needs_admin, done)

    def _on_game(self, running):
        changed = running != self.state["running"]
        self.state["running"] = running
        if changed:
            self.sync()
            if not self.busy:
                self.refresh_status()
            if running:
                self._check_admin()
        if running is False and changed:
            def told(ok, msg):
                if ok and msg:
                    self.say(msg, "warn")
            self.bg(logbook.check_probe, told)
        if not running and self.pending_install and not self.busy:
            import build
            self.pending_install = False
            self.run(build.install, "新设置已安装", "正在安装新设置")


def clear_split_session():
    """「分头行动」只在这次 HellBox 开着时有效：启动时清掉上次留下的，正常退出时也清（见 play_modes.clear_split）。"""
    try:
        from pages import play_modes
        if play_modes.clear_split():
            logbook.write("INFO", "HellBox", "split (分头行动) cleared: it only lasts while HellBox is open")
    except Exception as e:
        logbook.warn("HellBox", f"clearing split (分头行动) failed: {e}")


def main():
    if sys.stdout is None:
        try:
            sys.stdout = open(os.devnull, "w", encoding="utf-8")
        except OSError:
            pass
    if sys.platform == "win32":
        try:
            import ctypes
            ctypes.windll.shell32.SetCurrentProcessExplicitAppUserModelID("HellBox.HD1")
        except (AttributeError, OSError):
            pass
        if "--check-ui" not in sys.argv:
            # 游戏以管理员（High）开着时，Medium 的 HellBox 连它的写句柄都打不开（热改名会失败），
            # 所以默认以管理员身份运行；判据是实测一次写句柄，不看 IsUserAnAdmin（关 UAC 时它会说谎）
            try:
                import elevate
                elevate.ensure_admin()
            except OSError as e:
                logbook.warn("HellBox", T("没法以管理员身份启动：{0}", e))
    logbook.install()
    qapp = QApplication(sys.argv[:1])
    qapp.setWheelScrollLines(1)
    ui.load_fonts(paths.FONTS)
    qapp.setFont(ui.f_zh(10))
    qapp.setStyleSheet(ui.TIP_STYLE)
    app = App()
    if "--page" in sys.argv and app.pages:
        i = sys.argv.index("--page") + 1
        key = sys.argv[i] if i < len(sys.argv) else ""
        if any(p.key == key for p in app.pages):
            app.show_page(key)
    app.show()
    if "--check-ui" in sys.argv:
        qapp.processEvents()
        for page in app.pages:
            app.show_page(page.key)
            page.sync()
            qapp.processEvents()
        raise SystemExit(0 if app.pages else 1)
    # 2026-12-02 加固：关闭后台线程自动循环 GC，改由主线程事件循环定时 gc.collect()，
    # 避免主线程在 Shiboken SbkDeallocWrapper 释放 GIL 析构 Qt 对象时被后台线程 GC 抢占。
    gc.disable()
    gc_timer = QTimer(app)
    gc_timer.setInterval(GC_INTERVAL_MS)
    gc_timer.timeout.connect(gc.collect)
    gc_timer.start()
    # 2026-11-25 用户定：HellBox 关了，游戏里影响平衡的东西马上按原版（心跳见 alive.py / mod/src/hellbox_alive.lua）
    alive.start()
    music_engine.start()
    try:
        code = qapp.exec()
    finally:
        gc_timer.stop()
        music_engine.stop()
        alive.stop()
        if app.pages and "--check-ui" not in sys.argv:
            clear_split_session()
        gc.enable()
    sys.exit(code)


if __name__ == "__main__":
    main()
