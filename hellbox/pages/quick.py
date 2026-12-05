"""
选图页：选择地图、出怪方式、运行方式与停止条件，一键启动训练关；后台运行 ai/drill_run.py，状态读 drill_status.json，地图参数在 ai/drill_spec.py。
"""
import copy
import ctypes
import json
import os
import subprocess
import sys
from datetime import datetime

from PySide6.QtCore import Qt
from PySide6.QtWidgets import QBoxLayout, QGridLayout, QVBoxLayout, QWidget

import build
import hellbox_options as options
import paths
import ui
from pages.base import Page
from pages import map_thumbs as mt
from pages import play_modes as pm
from pages import room_desc
from pages import training_slots as slots
from pages.options_widgets import apply as apply_opt
from pages.play import ModeCell
try:
    from i18n import T, tr
except ImportError:
    def tr(s):
        return s

    def T(template, *args, **kw):
        return template.format(*args, **kw)

AI_DIR = os.path.join(paths.ROOT, "ai")
if AI_DIR not in sys.path:
    sys.path.insert(0, AI_DIR)
import drill_spec as ds  # noqa: E402
from pages import map_picker  # noqa: E402
from pages.strong import StrongCard  # noqa: E402

PYTHON = os.path.join(paths.ROOT, ".venv", "Scripts", "python.exe")
RUNNER = os.path.join(AI_DIR, "drill_run.py")
NO_WINDOW = getattr(subprocess, "CREATE_NO_WINDOW", 0)
POLL_MS = 500
VC = Qt.AlignmentFlag.AlignVCenter

MODE_TABS = [("vanilla", "原版"), ("only", "只出选中"), ("seq", "按节奏"), ("wave", "从第 N 波")]
MODE_NOTE = {
    "vanilla": "和正常报复关一样出怪。",
    "only": "只出下面勾的怪，场上保持最多几只，少了隔几秒补上。勾了几种就轮流出。",
    "seq": "一批一批出：这批全打死了，隔几秒出下一批。每批几只照下面填的数轮着来，比如 1,2 = 1 只、2 只、1 只、2 只……",
    "wave": "原版出怪，但第一波就是第 N 波（冲锋虫第 5 波起才有机会刷）。",
}
STATE_TEXT = {
    "idle": ("未开始", ui.DISABLED), "starting": ("准备中", ui.YELLOW), "stopping_old": ("关旧游戏", ui.YELLOW),
    "launching": ("开游戏", ui.YELLOW), "loading": ("进关中", ui.YELLOW), "joining": ("等出场", ui.YELLOW),
    "running": ("进行中", ui.MINT), "stopping": ("收尾中", ui.SALMON), "done": ("已结束", ui.SKY),
}


def pid_alive(pid):
    try:
        k32 = ctypes.windll.kernel32
        h = k32.OpenProcess(0x1000, False, int(pid))
        if not h:
            return False
        code = ctypes.c_ulong()
        ok = k32.GetExitCodeProcess(h, ctypes.byref(code))
        k32.CloseHandle(h)
        return bool(ok) and code.value == 259
    except (OSError, ValueError, TypeError):
        return False


def small(s, size=10, bold=True, fg=ui.INK):
    return ui.Label(s, font=ui.f_zh(size, bold), fg=fg)


class _MapBody(QWidget):

    def __init__(self, left, right, gap=28):
        super().__init__()
        self.left, self.right, self.gap = left, right, gap
        self.lay = QBoxLayout(QBoxLayout.Direction.LeftToRight, self)
        self.lay.setContentsMargins(0, 0, 0, 0)
        self.lay.setSpacing(gap)
        self.lay.addWidget(left, 0, Qt.AlignmentFlag.AlignTop)
        self.lay.addWidget(right, 1)
        self.side = True
        self._need = left.sizeHint().width() + gap + 230

    def resizeEvent(self, e):
        super().resizeEvent(e)
        side = self.width() >= self._need
        if side != self.side:
            self.side = side
            self.lay.setDirection(QBoxLayout.Direction.LeftToRight if side else QBoxLayout.Direction.TopToBottom)
            self.lay.setSpacing(self.gap if side else 10)
            self.updateGeometry()


class _MapRight(QWidget):

    def __init__(self, thumb, text_col):
        super().__init__()
        self.lay = QVBoxLayout(self)
        self.lay.setContentsMargins(0, 0, 0, 0)
        self.lay.setSpacing(6)
        self.lay.addWidget(thumb, 0, Qt.AlignmentFlag.AlignLeft | Qt.AlignmentFlag.AlignTop)
        self.lay.addWidget(text_col, 1)


class _ObjCell(QWidget):
    """选图「大图」自选任务里的单个任务格子：左任务名（点击快速 0/1 切换），右 - / 数量 / +。"""

    def __init__(self, key, name, max_per, on_delta):
        super().__init__()
        self.key, self.max_per, self.on_delta = key, max_per, on_delta
        self.count = 0
        self.lay = QBoxLayout(QBoxLayout.Direction.LeftToRight, self)
        self.lay.setContentsMargins(6, 4, 6, 4)
        self.lay.setSpacing(4)
        self.name_lbl = ui.Label(name, font=ui.f_zh(9, True), fg=ui.INK)
        self.name_lbl.setCursor(Qt.CursorShape.PointingHandCursor)
        self.name_lbl.mousePressEvent = self._toggle
        self.lay.addWidget(self.name_lbl, 1, VC)
        btn_kw = dict(font=ui.f_mono(9, True), padx=6, pady=1, shadow=2)
        self.btn_sub = ui.Button(None, "-", lambda: self.on_delta(self.key, -1), **btn_kw)
        self.cnt_lbl = ui.Label("0", font=ui.f_mono(9, True), fg=ui.MUTED)
        self.cnt_lbl.setFixedWidth(18)
        self.cnt_lbl.setAlignment(Qt.AlignmentFlag.AlignCenter)
        self.btn_add = ui.Button(None, "+", lambda: self.on_delta(self.key, 1), **btn_kw)
        self.lay.addWidget(self.btn_sub, 0, VC)
        self.lay.addWidget(self.cnt_lbl, 0, VC)
        self.lay.addWidget(self.btn_add, 0, VC)

    def _toggle(self, e):
        if e.button() == Qt.MouseButton.LeftButton:
            self.on_delta(self.key, -self.count if self.count > 0 else 1)

    def set_count(self, count, total_full):
        self.count = count
        self.cnt_lbl.config(text=str(count), fg=ui.INK if count > 0 else ui.MUTED)
        self.name_lbl.config(fg=ui.INK if count > 0 else ui.MUTED)
        self.btn_sub.set_enabled(count > 0)
        self.btn_add.set_enabled((not total_full) and count < self.max_per)
        self.update()

    def paintEvent(self, _e):
        with ui.painter(self) as p:
            ui.paint_box(p, self.width(), self.height(), ui.MINT if self.count > 0 else ui.CARD, 2, 0)


class SlotButton(ui.Clickable):

    def __init__(self, index, command):
        super().__init__()
        self.index, self.command = index, command
        self.data, self.selected = None, False
        self.setFixedHeight(62)
        self.setMinimumWidth(120)

    def set_data(self, data, selected):
        self.data, self.selected = data, selected
        self.update()

    def paintEvent(self, _e):
        with ui.painter(self) as p:
            if self.selected:
                fill = ui.MINT
            elif self.data:
                fill = ui.PLAIN_HOVER if self.hovered else ui.WHITE
            else:
                fill = ui.CARD if self.hovered else ui.INSET
            r = ui.paint_box(p, self.width(), self.height(), fill, 2, 3)
            p.fillRect(r.left(), r.top(), 26, 18, ui.qc(ui.INK))
            p.setFont(ui.f_pixel(8))
            p.setPen(ui.qc(ui.CARD))
            p.drawText(ui.QRect(r.left(), r.top(), 26, 18), Qt.AlignmentFlag.AlignCenter, f"{self.index + 1:02d}")
            left = Qt.AlignmentFlag.AlignLeft | Qt.AlignmentFlag.AlignVCenter
            if not self.data:
                p.setFont(ui.f_zh(10, True))
                p.setPen(ui.qc(ui.MUTED))
                p.drawText(r.adjusted(34, 0, -6, 0), left, tr("空"))
                return
            cfg = self.data["cfg"]
            th = r.height() - 8
            mkey = mt.custom_key(cfg["seed"], ds.encode_objectives(cfg["seed"], cfg.get("objectives")))
            mt.paint(p, ui.QRect(r.right() - th - 3, r.top() + 4, th, th), mt.load(mkey), "")
            r = r.adjusted(0, 0, -(th + 6), 0)
            d = ds.decode(cfg["seed"])
            line1 = T('{0} · 难度 {1}', tr(dict(ds.RACES)[ds.race_key(cfg['seed'])]), d['difficulty'])
            line2 = f"{tr(ds.MISSION_NAME.get(d['mission'], ''))} · {tr(ds.ENVS[d['env']][1])} · {tr(ds.TIMES[d['time']][1])}"
            obj_n = sum((cfg.get("objectives") or {}).values()) if d["mission"] == ds.MISSION else 0
            if obj_n:
                line2 += T(" · {0}任务", obj_n)
            if not build.is_public():
                line2 += " · " + tr(dict(MODE_TABS).get(cfg["spawn"]["mode"], ""))
            p.setPen(ui.qc(ui.INK))
            p.setFont(ui.f_zh(10, True))
            fm = p.fontMetrics()
            p.drawText(ui.QRect(r.left() + 34, r.top(), r.width() - 40, 18), left,
                       fm.elidedText(line1, Qt.TextElideMode.ElideRight, r.width() - 40))
            p.setFont(ui.f_zh(9))
            p.setPen(ui.qc(ui.MUTED if not self.selected else ui.INK))
            fm = p.fontMetrics()
            p.drawText(ui.QRect(r.left() + 8, r.top() + 22, r.width() - 14, r.height() - 24), left,
                       fm.elidedText(line2, Qt.TextElideMode.ElideRight, r.width() - 14))

    def mouseReleaseEvent(self, e):
        if e.button() == Qt.MouseButton.LeftButton and self.enabled and self.rect().contains(e.position().toPoint()):
            self.command(self.index)


FRONT_OPTIONS = [("", "关"), ("1", "普通星区"), ("home", "进攻母星"), ("se", "保卫超级地球")]
SE_RACES = [("1", "虫族"), ("2", "生化人"), ("3", "光能者")]
STRIKE_OPTIONS = [("", "原版"), ("0", "0 个"), ("33", "1 个"), ("66", "2 个"), ("100", "3 个")]
REFRESH_KEYS = [(k, v) for k, v in options.ACTIONS.items()]


def _strike_value():
    g = build.get_genocide()
    s = "" if g is None else str(g)
    return s if s in dict(STRIKE_OPTIONS) else ""


class QuickPage(Page):
    key = "quick"
    tab = "选图"
    when = "下一关生效"
    when_note = "单人在飞船上直接进关；有队友就设为下一局，大家照常走出发舱"
    when_color = ui.YELLOW
    needs_core = True

    def build(self):
        self.cfg = ds.load_last()
        if build.is_public() and not os.path.isfile(ds.LAST):
            self.cfg["spawn"]["mode"] = "vanilla"
        self.run_dir = None
        self.proc = None
        self.runner_pid = None
        self.last = {}
        self._race_built = None
        self._obj_key_built = None
        self._poll_timer = None
        self.live_actions = None
        self.reading_actions = False
        self.trial_cfg = pm.load()
        self.trial_cfg.pop("_was_off", None)
        self.trial_status_data = {}
        self.trial_finished = False
        self._t_requested = None

        # ---- 1. 星图卡（从原功能页迁入）
        self.view.row(self._build_star_card())

        # ---- 2. 模式切换条：直接选图 | 试炼场
        self.view_mode = ui.Var("go")
        mode_box = ui.Box(None, fill=ui.CARD, border=2, shadow=5, pad=(16, 10, 16, 10), vertical=False)
        self.seg_mode = ui.Segmented(None, [("go", "直接选图"), ("trial", "试炼场")], self.view_mode,
                                     command=self._switch_mode, font=ui.f_zh(10, True), padx=14, pady=4, shadow=3)
        self.mode_note = ui.Label("", font=ui.f_zh(9), fg=ui.MUTED, wrap=True)
        mode_box.lay.addWidget(self.seg_mode, 0, VC)
        mode_box.lay.addSpacing(14)
        mode_box.lay.addWidget(self.mode_note, 1, VC)
        self.view.row(mode_box)

        d = ds.decode(self.cfg["seed"])
        self.v_mission = ui.Var(str(d["mission"]))
        self.v_race = ui.Var(ds.RACES[d["race"]][0])
        self.v_env = ui.Var(str(d["env"]))
        self.v_time = ui.Var(str(d["time"]))
        self.v_diff = ui.Var(str(d["difficulty"]))
        self.v_seed = ui.Var(str(self.cfg["seed"]))

        sp = self.cfg["spawn"]
        self.v_mode = ui.Var(sp["mode"])
        self.v_max = ui.Var(str(sp["max"]))
        self.v_seq = ui.Var(",".join(map(str, sp["seq"])))
        self.v_gap = ui.Var("%g" % sp["gap"])
        self.v_wave = ui.Var(str(max(2, sp["start_wave"])))
        self.unit_vars = {}

        rn, st = self.cfg["run"], self.cfg["stop"]
        self.v_script = ui.Var(rn["script"])
        self.scripts = []
        self.script_vars = {}
        self.v_primary = ui.Var(bool(rn.get("primary_only")))
        self.v_kill_on = ui.Var(st["kills"] > 0)
        self.v_kills = ui.Var(str(st["kills"] or 20))
        self.v_death = ui.Var(st["first_death"])
        self.v_min_on = ui.Var(st["minutes"] > 0)
        self.v_min = ui.Var("%g" % (st["minutes"] or 10))

        map_card = self._build_map()
        spawn_card = self._build_spawn()
        self.go_rows = []
        if build.is_public():
            spawn_card.hide()
            self.go_rows.append(self.view.row(map_card))
            self.go_rows.append(self.view.row(self._build_train()))
            self.strong = StrongCard(self.view, self.cfg, self._save)  # 2026-11-25「变强」，在存档下面
            self.go_rows.append(self.view.row(self.strong.card))
        else:
            self.go_rows.append(self.view.row(map_card, spawn_card))
            self.go_rows.append(self.view.row(self._build_run(), self._build_status()))

        self._build_trial()
        self._rebuild_units()
        self._sync_map_constraints()
        self._rebuild_objectives()
        self._mode_changed(save=False)
        if not build.is_public():
            self._rebuild_scripts()
            self._attach_current()
        self._refresh_map_text()
        self._switch_mode("go")
        self.app.after(600, self._star_trial_tick)

    # ------------------------------------------------------------ 星图卡
    def _build_star_card(self):
        cfg = options.load()
        seg_kw = dict(font=ui.f_zh(9, True), padx=7, pady=2, shadow=2)
        star = ui.Card(self.view, "STAR", "星图", fill=ui.YELLOW, note="你当房主时管用")
        self.star_card = star
        self._star_open = False
        self.btn_star_fold = ui.Button(None, "展开 ▾", self._toggle_star_fold,
                                       font=ui.f_zh(9, True), padx=8, pady=1, shadow=2)
        star.head_lay.addSpacing(8)
        star.head_lay.addWidget(self.btn_star_fold, 0, ui.Qt.AlignmentFlag.AlignVCenter)
        self.refresh_on = ui.Var(bool(cfg["refresh"]))
        self.refresh_key = ui.Var(cfg["action"] if cfg["action"] in options.ACTIONS else "reload")
        self.seg_refresh_key = ui.Segmented(None, REFRESH_KEYS, self.refresh_key, command=self._set_refresh_key, **seg_kw)
        self.btn_refresh = ui.Button(None, "全部刷新", self._refresh_now, **seg_kw)
        self.refresh_toggle = ui.Toggle(None, self.refresh_on, command=self._toggle_refresh)
        self.key_hint = ui.Label("", font=ui.f_zh(9), fg=ui.BAD)
        self.key_hint.setVisible(False)
        star.row(
            "刷新星球", self.seg_refresh_key, 6, self.btn_refresh, 6, self.refresh_toggle, sub=self.key_hint,
            help="在选星球界面按选好的键换一批星球（要当房主）；光标在母星 / 超级地球上时只重抽这一颗。「全部刷新」三个阵营一起刷。",
        )
        self.strike = ui.Var(_strike_value())
        self.seg_strike = ui.Segmented(None, STRIKE_OPTIONS, self.strike, command=self._set_strike, **seg_kw)
        star.row(
            "报复关数量", self.seg_strike, sub=ui.tags(ui.Scope("later", "新星球生效")),
            help="每颗星球固定带几个报复关（母星 / 超级地球的 5 关也算）。只影响之后新出的星球，想马上生效就刷新星球。",
        )
        mode = build.get_front_mode()
        self.front_mode = ui.Var("se" if mode.startswith("se") else mode)
        self.se_race = ui.Var(mode[2:] if mode.startswith("se") else "1")
        self.seg_front = ui.Segmented(None, FRONT_OPTIONS, self.front_mode, command=self._set_front, **seg_kw)
        self.seg_se = ui.Segmented(None, SE_RACES, self.se_race, command=self._set_front, **seg_kw)
        star.row(
            "解锁其他战线", self.seg_front, sub=ui.tags(ui.Scope("later", "重进星图生效")),
            help="未开放的战线也能选。进攻母星 / 保卫超级地球是本机任务，不算进银河战争。退出战役地图再进一次生效。",
        )
        self.se_race_row = star.row("保卫超级地球阵营", self.seg_se, help="保卫超级地球时选择哪个阵营。")
        self.se_race_row.setVisible(mode.startswith("se"))
        if self.se_race_row.sep is not None:
            self.se_race_row.sep.setVisible(mode.startswith("se"))
        self._apply_star_fold()
        return star

    def _apply_star_fold(self):
        opened = bool(getattr(self, "_star_open", False))
        self.star_card.body.setVisible(opened)
        self.star_card.head_lay.setContentsMargins(16, 13 if opened else 11, 16, 0 if opened else 11)
        self.btn_star_fold.set_text("收起 ▴" if opened else "展开 ▾")

    def _toggle_star_fold(self):
        self._star_open = not bool(getattr(self, "_star_open", False))
        self._apply_star_fold()

    def _toggle_refresh(self):
        apply_opt(self.app, {"refresh": bool(self.refresh_on.get())})

    def _set_refresh_key(self, value):
        apply_opt(self.app, {"action": value})

    def _refresh_now(self):
        from room_name_live import MAGIC_REFRESH, live_set

        def action():
            if not build.game_running():
                raise RuntimeError("刷新星球需要在游戏运行时点击（在飞船中，未进入任务）。")
            live_set("", magic=MAGIC_REFRESH)
            return "已刷新：战役地图打开时立即更换一批新星球；未打开则下次打开地图时更换。"

        self.app.run(action)

    def _set_front(self, _value=None):
        mode = self.front_mode.get()
        if mode == "se":
            mode = "se" + (self.se_race.get() or "1")
        self._campaign(lambda: build.set_front_mode(mode))

    def _set_strike(self, value):
        self._campaign(lambda: build.set_genocide(int(value) if value else None))

    def _campaign(self, update):
        def action():
            update()
            build.write_live_options()
            if build.game_running():
                return "已改，游戏内热生效（战线需退出战役地图再进，报复关对之后新出的星球生效）。"
            return "已改，下次开游戏生效。"

        self.app.run(action)

    def _read_actions(self):
        from room_name_live import MAGIC_REFRESH, live_read
        try:
            sequence, text = live_read(MAGIC_REFRESH, tries=1)
        except RuntimeError:
            return None
        if not sequence:
            return None
        return tuple(a for a in text.split(",") if a and a in options.ACTIONS) + ("",)

    def _got_actions(self, ok, result):
        self.reading_actions = False
        if ok and result is not None:
            self.live_actions = result
        self._sync_star()

    def _sync_star(self):
        on = self.app.mod_on()
        live = not self.app.busy
        for w in (self.refresh_toggle, self.seg_strike, self.seg_front, self.seg_se):
            w.set_enabled(live)
        if self.app.busy:
            return
        cfg = options.load()
        if self.refresh_on.get() != bool(cfg["refresh"]):
            self.refresh_on.set(bool(cfg["refresh"]))
        act = cfg["action"] if cfg["action"] in options.ACTIONS else "reload"
        if self.refresh_key.get() != act:
            self.refresh_key.set(act)
        self.seg_refresh_key.allowed = self.live_actions if self.live_actions is not None else None
        self.seg_refresh_key.set_enabled(live and bool(cfg["refresh"]))
        self.seg_refresh_key.update()
        self.btn_refresh.set_enabled(on and live and bool(self.app.state["running"]))
        sv = _strike_value()
        if self.strike.get() != sv:
            self.strike.set(sv)
        mode = build.get_front_mode()
        fm = "se" if mode.startswith("se") else mode
        if self.front_mode.get() != fm:
            self.front_mode.set(fm)
        if mode.startswith("se") and self.se_race.get() != mode[2:]:
            self.se_race.set(mode[2:])
        is_se = mode.startswith("se")
        self.se_race_row.setVisible(is_se)
        if self.se_race_row.sep is not None:
            self.se_race_row.sep.setVisible(is_se)
        self.seg_se.set_enabled(live and is_se)
        if self.live_actions is None or not act:
            hint = ""
        elif act not in self.live_actions:
            hint = "这个键在你用的键盘 / 手柄上用不了。"
        else:
            hint = ""
        self.key_hint.config(text=hint)
        self.key_hint.setVisible(bool(hint))

    # ------------------------------------------------------------ 试炼场（从原玩法页迁入）
    def _build_trial(self):
        c = self.trial_cfg
        m = ui.Card(self.view, "MAP", "地图", fill=ui.YELLOW)
        self.tv_race = ui.Var(c["race"])
        self.tv_tod = ui.Var(c["tod"])
        self.tv_diff = ui.Var(c["diff"])
        seg = dict(font=ui.f_zh(9, True), padx=7, pady=2, shadow=2)
        m.row("种族", ui.Segmented(None, pm.RACES, self.tv_race, command=lambda v: self._t_set("race", v), **seg), help="打哪个种族。")
        m.row("时间", ui.Segmented(None, pm.TIMES, self.tv_tod, command=lambda v: self._t_set("tod", v), **seg), help="黎明 / 白天 / 黄昏 / 夜晚。")
        m.row("难度", ui.Segmented(None, pm.DIFFS, self.tv_diff, command=lambda v: self._t_set("diff", v), **seg),
              help="试炼场只有三档：简单（难度 5）、中等（难度 9）、困难（难度 15）。有的规则在某些难度不能选。")
        self.t_thumb = map_picker.ClickMap(120, self._pick_trial_terrain)
        m.row("地形", self.t_thumb, help="点击地图挑选地形（需游戏正在运行）。")

        self.t_chal = [ModeCell(k, name, desc, lambda v: self._t_set("chal", v), self._hint_trial)
                       for k, name, desc in pm.CHALLENGES]
        self.t_cond = [ModeCell(k, name, desc, lambda v: self._t_set("pcond", v), self._hint_trial)
                       for k, _g, name, desc, _s in pm.CONDITIONS]
        self.t_mod = [ModeCell(k, name, desc, lambda v: self._t_set("pmod", v), self._hint_trial)
                      for k, name, desc, _s in pm.MODIFIERS]
        c0 = ui.Card(self.view, "GOAL", "目标", fill=ui.TAN)
        c0.add(ui.FlowGrid(self.t_chal))
        c1 = ui.Card(self.view, "RULE", "条件", fill=ui.SALMON)
        c1.add(ui.FlowGrid(self.t_cond))
        c2 = ui.Card(self.view, "EVENT", "试炼场规则", fill=ui.SKY, note="游戏自带的试炼场条件，不是 HellBox 的修正参数")
        c2.add(ui.FlowGrid(self.t_mod))
        self.btn_t_arm = ui.Button(None, "设为下一局", self._t_arm, kind="primary", font=ui.f_zh(11, True), padx=18, pady=5)
        self.btn_t_cancel = ui.Button(None, "取消", self._t_cancel, font=ui.f_zh(10, True), padx=12, pady=4)
        c2.add(ui.line(self.btn_t_arm, 10, self.btn_t_cancel, "<>",
                       ui.Label("打完自动恢复正常飞船", font=ui.f_zh(9), fg=ui.MUTED)), top=12)
        self.trial_status = c2.add(ui.text(c2.body, "", size=10, bold=True), top=8)
        self.t_rows = [self.view.row(c) for c in (m, c0, c1, c2)]

    def _switch_mode(self, mode):
        for r in self.go_rows:
            r.setVisible(mode == "go")
        for r in self.t_rows:
            r.setVisible(mode == "trial")
        self.mode_note.config(text=tr(
            "开一局真正的试炼场：队友不用装 HellBox，全队完整生效。" if mode == "trial" else
            "挑一张图直接去打，打完照常结算、记经验。"
        ))
        self._sync_trial()

    def _hint_trial(self, cell):
        why = self._why_trial_blocked(cell)
        if not why:
            return ""
        item, who = why
        return T("不能开：游戏规定「{0}」不能和「{1}」一起开。", tr(pm.NAMES.get(item, item)), tr(who))

    def _why_trial_blocked(self, cell):
        c = self.trial_cfg
        diff, chal, cond, mod = c["diff"], c["chal"], c["pcond"], c["pmod"]
        if cell in self.t_chal:
            chal = cell.key
        elif cell in self.t_cond:
            cond = cell.key
        else:
            mod = cell.key
        return pm.blocked(diff, chal, cond, mod)

    def _t_save(self, updates, msg=None):
        try:
            self.trial_cfg = pm.update_keys(updates)
        except OSError as e:
            self.app.say(T("保存失败：{0}", e), "err")
            return
        play = next((p for p in getattr(self.app, "pages", ()) if p.key == "play"), None)
        if play is not None and isinstance(getattr(play, "cfg", None), dict):
            play.cfg.update(updates)
            if hasattr(play, "_badge"):
                play._badge()
        room_desc.refresh()
        if msg:
            self.app.say(msg, "ok")
        self._sync_trial()

    def _t_set(self, key, value):
        self._t_save({key: value})

    def _trial_key(self, terrain=None):
        c = self.trial_cfg
        t = int(c["terrain"]) // 10000000 if terrain is None else terrain
        return mt.trial_key(c["race"], c["tod"], c["diff"], c["chal"], t)

    def _trial_thumb(self):
        key = self._trial_key()
        if key != self._t_requested:
            self._t_requested = key
            mt.request([key], owner="play")
        self.t_thumb.set_cells(mt.load(key))

    def _pick_trial_terrain(self):
        c = self.trial_cfg
        cands = [self._trial_key(t) for t in range(pm.TERRAINS)]
        names = dict(pm.RACES), dict(pm.TIMES), dict(pm.DIFFS), {k: n for k, n, _d in pm.CHALLENGES}
        title = " · ".join(tr(x) for x in (T("试炼场"), names[0].get(c["race"], ""), names[1].get(c["tod"], ""),
                                           names[2].get(c["diff"], ""), names[3].get(c["chal"], "")) if x)

        def picked(key):
            self._t_set("terrain", str(cands.index(key) * 10000000))
            self._trial_thumb()

        map_picker.MapPicker(self.view, self._trial_key(), cands, picked,
                             lambda: bool(self.app.state.get("running")), title=title).exec()

    def _t_arm(self):
        c = self.trial_cfg
        bad = pm.blocked(c["diff"], c["chal"], c["pcond"], c["pmod"])
        if bad:
            item, who = bad
            self.app.warn(T("这个组合游戏不让开：「{0}」不能和「{1}」一起。换一张再设。", tr(pm.NAMES.get(item, item)), tr(who)))
            return
        self.trial_finished = False
        self._t_save({"trial": pm.new_trial_id()},
                     "已设为下一局：在飞船上当房主照常进出发舱就是这一关。" if self.app.state["running"]
                     else "已设为下一局：开游戏进飞船后自动设好，照常进出发舱就是这一关。")

    def _t_cancel(self):
        self._t_save({"trial": ""}, "已取消，下一局照常。")

    def _trial_text(self, bad):
        c, st = self.trial_cfg, self.trial_status_data
        if bad:
            item, who = bad
            return T("这个组合游戏不让开：「{0}」不能和「{1}」一起。", tr(pm.NAMES.get(item, item)), tr(who)), ui.BAD
        if not c["trial"]:
            if self.trial_finished:
                return tr("上一局试炼场打完了，已恢复正常。想再来就再点击「设为下一局」。"), ui.MUTED
            return "", ui.MUTED
        if not self.app.state.get("running"):
            return tr("已设好，等待游戏启动。"), ui.WARN
        if st.get("trial") != c["trial"]:
            return tr("已设好，等游戏回应。"), ui.WARN
        state = st.get("state")
        if state == "armed":
            return tr("游戏里已设好：在飞船上进出发舱就是这一关。"), ui.GOOD
        if state == "used":
            return tr("正在打这一关。打完回飞船自动恢复。"), ui.GOOD
        if state == "done":
            return tr("这一关打完了，已恢复正常。想再来一次就再点击「设为下一局」。"), ui.MUTED
        if state == "not_host":
            return tr("你在别人的房间里，只有房主能设。"), ui.BAD
        if state == "bad":
            return tr("游戏没认这个组合，换一张再设。"), ui.BAD
        if st.get("why") == "busy":
            return tr("飞船正在出发，等这一步结束后自动设上。"), ui.WARN
        return tr("已设好，回到飞船后自动设上。"), ui.WARN

    def _sync_trial(self):
        c = self.trial_cfg
        for var, key in ((self.tv_race, "race"), (self.tv_tod, "tod"), (self.tv_diff, "diff")):
            if var.get() != c[key]:
                var.set(c[key])
        if self.view_mode.get() == "trial":
            self._trial_thumb()
        for cells, key in ((self.t_chal, "chal"), (self.t_cond, "pcond"), (self.t_mod, "pmod")):
            for cell in cells:
                cell.set_state(cell.key == c[key], self._why_trial_blocked(cell) is None or cell.key == c[key], "")
        bad = pm.blocked(c["diff"], c["chal"], c["pcond"], c["pmod"])
        text, color = self._trial_text(bad)
        self.trial_status.config(text=text, fg=color)
        self.btn_t_cancel.set_enabled(bool(c["trial"]))

    def _star_trial_tick(self):
        running = bool(self.app.state.get("running"))
        if running:
            self.trial_status_data = pm.read_status()
        else:
            self.trial_status_data = {}
        st = self.trial_status_data
        if self.trial_cfg.get("trial") and st.get("state") == "done" and st.get("trial") == self.trial_cfg["trial"]:
            self.trial_finished = True
            self._t_save({"trial": ""}, "试炼场这一局打完了，飞船已恢复正常。想再来就再点击「设为下一局」。")
        if self.app.current is self and running and not self.reading_actions:
            self.reading_actions = True
            self.app.bg(self._read_actions, self._got_actions)
        if self.app.current is self:
            self._sync_trial()
        self.app.after(1500, self._star_trial_tick)

    # ------------------------------------------------------------ 训练存档
    def _build_train(self):
        card = ui.Card(self.view, "TRAIN", "存档", fill=ui.MINT)
        self.slots = slots.load()
        self.slot_sel = None
        grid_w = QWidget()
        grid = QGridLayout(grid_w)
        grid.setContentsMargins(0, 0, 0, 0)
        grid.setHorizontalSpacing(12)
        grid.setVerticalSpacing(12)
        self.slot_btns = []
        for i in range(slots.COUNT):
            b = SlotButton(i, self._slot_clicked)
            self.slot_btns.append(b)
            grid.addWidget(b, i // 4, i % 4)
        card.add(grid_w)
        self.btn_slot_save = ui.Button(None, "存进选中的格子", self._slot_save, kind="accent", padx=10, pady=3)
        self.btn_slot_clear = ui.Button(None, "清空这一格", self._slot_clear, padx=10, pady=3)
        card.add(ui.line(self.btn_slot_save, 10, self.btn_slot_clear), top=12)
        self._paint_slots()
        return card

    def _paint_slots(self):
        for i, b in enumerate(self.slot_btns):
            b.set_data(self.slots[i], i == self.slot_sel)
        has = self.slot_sel is not None
        self.btn_slot_save.set_enabled(has)
        self.btn_slot_clear.set_enabled(has and bool(self.slots[self.slot_sel]))


    def _slot_clicked(self, i):
        if self.slot_sel == i:
            self.slot_sel = None
            self._paint_slots()
            return
        self.slot_sel = i
        data = self.slots[i]
        if data:
            self._apply_cfg(data["cfg"])
            self.app.say(T('读取了第 {0} 格：{1}', i + 1, ds.describe(self.cfg['seed'])), "ok")
        self._paint_slots()

    def _slot_save(self):
        i = self.slot_sel
        if i is None:
            return
        if self.slots[i] and not self.app.ask(T('第 {0} 格已经有存档了，覆盖吗？', i + 1)):
            return
        self.slots[i] = {"cfg": copy.deepcopy(self._collect())}
        slots.save(self.slots)
        self._paint_slots()
        self.app.say(T('已存进第 {0} 格。', i + 1), "ok")

    def _slot_clear(self):
        i = self.slot_sel
        if i is None or not self.slots[i] or not self.app.ask(T('清空第 {0} 格？', i + 1)):
            return
        self.slots[i] = None
        slots.save(self.slots)
        self._paint_slots()

    def _apply_cfg(self, cfg):
        self.cfg = ds.normalize(copy.deepcopy(cfg))
        sp = self.cfg["spawn"]
        for var, val in ((self.v_mode, sp["mode"]), (self.v_max, str(sp["max"])), (self.v_seq, ",".join(map(str, sp["seq"]))),
                         (self.v_gap, "%g" % sp["gap"]), (self.v_wave, str(max(2, sp["start_wave"])))):
            if var.get() != val:
                var.set(val)
        self._race_built = None
        self._obj_key_built = None
        self._mode_changed(save=False)
        if hasattr(self, "strong"):
            self.strong.load(self.cfg)  # 要在 _set_seed 前面：它会存设置，先把格子里的「变强」放上
        self._set_seed(self.cfg["seed"])

    # ------------------------------------------------------------ 小工具
    def _label(self, text, width=5):
        lab = ui.Label(text, font=ui.f_zh(10, True), fg=ui.MUTED)
        lab.setFixedWidth(max(ui.chars(lab.font(), width), ui._tw(lab.font(), lab.text()) + 8))
        return lab

    def _line(self, card, label=None, pady=4, box=None, left=True):
        w, lay = ui.hbox()
        if left:
            lay.setAlignment(Qt.AlignmentFlag.AlignLeft)
        if label:
            lay.addWidget(self._label(label), 0, VC)
        if box is None:
            card.add(w, top=pady)
        else:
            if pady:
                box.addSpacing(pady)
            box.addWidget(w)
        lay.row_widget = w
        return lay

    def _seg(self, lay, options, var, command, padx=9):
        s = ui.Segmented(None, options, var, command=command, padx=padx, pady=4, shadow=3, font=ui.f_zh(10, True))
        lay.addWidget(s, 0, VC)
        return s

    # ------------------------------------------------------------ 地图
    def _build_map(self):
        card = ui.Card(self.view, "MAP", "地图", fill=ui.YELLOW)
        left = QWidget()
        lv = QVBoxLayout(left)
        lv.setContentsMargins(0, 0, 0, 0)
        lv.setSpacing(0)
        self.seg_mission = self._seg(self._line(card, "类型", 0, box=lv), [(str(v), z) for v, z in ds.MISSIONS],
                                     self.v_mission, lambda v: self._map_changed())
        self.seg_race = self._seg(self._line(card, "种族", 8, box=lv), [(k, z) for k, z in ds.RACES], self.v_race,
                                  lambda v: self._map_changed())
        self.seg_env = self._seg(self._line(card, "环境", 8, box=lv), [(str(i), z) for i, (_k, z) in enumerate(ds.ENVS)],
                                 self.v_env, lambda v: self._map_changed(), padx=7)
        self.seg_time = self._seg(self._line(card, "时间", 8, box=lv), [(str(i), z) for i, (_k, z) in enumerate(ds.TIMES)],
                                  self.v_time, lambda v: self._map_changed(), padx=7)
        lay = self._line(card, "难度", 8, box=lv)
        self.st_diff = ui.Stepper(None, self.v_diff, 1, 15, command=self._map_changed, width=3)
        lay.addWidget(self.st_diff, 0, VC)
        lay.addSpacing(6)
        lay.addWidget(small("（1~15）", 9, False, ui.MUTED), 0, VC)

        lv.addStretch(1)

        text_col = QWidget()
        rl = QVBoxLayout(text_col)
        rl.setContentsMargins(0, 0, 0, 0)
        rl.setSpacing(6)
        self.map_thumb = map_picker.ClickMap(200, self._pick_terrain)
        rl.addSpacing(4)
        self.map_hint = ui.text(None, tr("点此选择地形（需游戏运行中）"), bold=True, size=10)
        rl.addWidget(self.map_hint)
        self.map_objs = ui.text(None, "", size=9)
        rl.addWidget(self.map_objs)
        rl.addStretch(1)
        w = _MapBody(left, _MapRight(self.map_thumb, text_col))
        card.add(w, top=4)
        self._build_objectives(card)
        self.btn_start = ui.Button(None, "开始", self.start, kind="primary", padx=26, pady=6, font=ui.f_zh(11, True))
        card.add(self.btn_start, top=12, align=ui.LEFT)
        self._map_requested = None
        self.app.after(1000, self._map_tick)
        return card

    def _build_objectives(self, card):
        self.obj_wrap = QWidget()
        wl = QVBoxLayout(self.obj_wrap)
        wl.setContentsMargins(0, 0, 0, 0)
        wl.setSpacing(6)
        sep = QWidget()
        sep.setFixedHeight(1)
        ui.filled(sep, ui.DISABLED)
        wl.addWidget(sep)
        self.obj_open = bool(self.cfg.get("objectives"))
        self.obj_sum = ui.Label("", font=ui.f_zh(9, True), fg=ui.INK, wrap=True)
        seg = dict(font=ui.f_zh(9, True), padx=8, pady=2, shadow=2)
        self.obj_clear_btn = ui.Button(None, "原版随机", self._obj_clear, **seg)
        self.obj_fold_btn = ui.Button(None, "展开", self._obj_fold, **seg)
        head, hl = ui.hbox(spacing=8)
        hl.addWidget(self.obj_sum, 1, VC)
        hl.addWidget(self.obj_clear_btn, 0, VC)
        hl.addWidget(self.obj_fold_btn, 0, VC)
        wl.addWidget(head)
        self.obj_panel = QWidget()
        pl = QVBoxLayout(self.obj_panel)
        pl.setContentsMargins(0, 2, 0, 0)
        pl.setSpacing(6)
        grid_host = QWidget()
        self.obj_grid = QGridLayout(grid_host)
        self.obj_grid.setContentsMargins(0, 0, 0, 0)
        self.obj_grid.setHorizontalSpacing(8)
        self.obj_grid.setVerticalSpacing(6)
        for col in range(3):
            self.obj_grid.setColumnStretch(col, 1)
        pl.addWidget(grid_host)
        self.obj_hint = ui.text(None, "", muted=True, size=8)
        pl.addWidget(self.obj_hint)
        wl.addWidget(self.obj_panel)
        self.obj_cells = {}
        card.add(self.obj_wrap, top=10)
        self._obj_show()

    def _obj_fold(self):
        self.obj_open = not self.obj_open
        self._obj_show()

    def _obj_show(self):
        if not hasattr(self, "obj_panel"):
            return
        self.obj_panel.setVisible(self.obj_open)
        self.obj_fold_btn.set_text("收起" if self.obj_open else "展开")

    def _obj_clear(self):
        if not self.cfg.get("objectives"):
            return
        self.cfg["objectives"] = {}
        self._sync_objectives_ui()
        self._map_requested = None
        self._refresh_map_text()
        self._save()

    def _obj_delta(self, key, delta):
        seed = self.cfg["seed"]
        objs = ds.sanitize_objectives(seed, self.cfg.get("objectives"))
        avail = {k: cap for k, _zh, _en, cap in ds.available_objectives(seed)}
        if key not in avail:
            return
        cur = objs.get(key, 0)
        total = sum(objs.values())
        if delta > 0:
            add = min(delta, avail[key] - cur, ds.MAX_CUSTOM_OBJECTIVES - total)
            if add <= 0:
                return
            objs[key] = cur + add
        elif delta < 0:
            nxt = max(0, cur + delta)
            if nxt == 0:
                objs.pop(key, None)
            else:
                objs[key] = nxt
        self.cfg["objectives"] = objs
        self._sync_objectives_ui()
        self._map_requested = None
        self._refresh_map_text()
        self._save()

    def _rebuild_objectives(self):
        if not hasattr(self, "obj_wrap"):
            return
        seed = self.cfg["seed"]
        d = ds.decode(seed)
        is_big = d["mission"] == ds.MISSION
        self.obj_wrap.setVisible(is_big)
        if not is_big:
            return
        key_tuple = (d["race"], d["env"])
        self.cfg["objectives"] = ds.sanitize_objectives(seed, self.cfg.get("objectives"))
        if key_tuple != self._obj_key_built:
            self._obj_key_built = key_tuple
            ui.clear_layout(self.obj_grid)
            self.obj_cells = {}
            avail = ds.available_objectives(seed)
            for i, (k, zh, en, cap) in enumerate(avail):
                cell = _ObjCell(k, ds.objective_name(k), cap, self._obj_delta)
                self.obj_cells[k] = cell
                self.obj_grid.addWidget(cell, i // 3, i % 3)
            self.obj_hint.config(text=T(
                "不选 = 原版随机（兼容无 HellBox 队友）；当前环境与种族共 {0} 种任务可选，同类可叠加（歼灭最多 1 个），单张图最多 {1} 个（单人直接生效，联机需队友也装 HellBox）。",
                len(avail), ds.MAX_CUSTOM_OBJECTIVES,
            ))
        self._sync_objectives_ui()

    def _sync_objectives_ui(self):
        if not hasattr(self, "obj_cells"):
            return
        objs = ds.sanitize_objectives(self.cfg["seed"], self.cfg.get("objectives"))
        self.cfg["objectives"] = objs
        total = sum(objs.values())
        full = total >= ds.MAX_CUSTOM_OBJECTIVES
        for k, cell in self.obj_cells.items():
            cell.set_count(objs.get(k, 0), full)
        self.obj_clear_btn.set_enabled(total > 0)
        if total == 0:
            self.obj_sum.config(text=T("地图任务：原版随机（最多可自选 {0} 个）", ds.MAX_CUSTOM_OBJECTIVES), fg=ui.MUTED)
        else:
            parts = [f"{ds.objective_name(k)}×{objs[k]}" for k, *_ in ds.OBJECTIVES if k in objs]
            self.obj_sum.config(text=T("地图任务：已选 {0} / {1} 个（{2}）", total, ds.MAX_CUSTOM_OBJECTIVES, tr("、").join(parts)), fg=ui.INK)

    def _sync_map_constraints(self):
        d = ds.decode(self.cfg["seed"])
        # 城市地图无原版 Boss 地形（EnvironmentSettings.boss.city 只有占位升旗）：双向置灰互斥项
        self.seg_env.allowed = {"0", "1", "2", "3"} if d["mission"] == ds.BOSS else None
        self.seg_mission.allowed = {str(ds.GENOCIDE), str(ds.MISSION)} if d["env"] == ds.CITY else None
        self.seg_env.update()
        self.seg_mission.update()

    def _map_key(self, seed=None, objs=None):
        s = self.cfg["seed"] if seed is None else seed
        o = self.cfg.get("objectives") if objs is None else objs
        return mt.custom_key(s, ds.encode_objectives(s, o))

    def _map_seeds(self):
        seeds = [self._map_key()]
        for data in getattr(self, "slots", None) or []:
            if data:
                c = data["cfg"]
                seeds.append(self._map_key(c["seed"], c.get("objectives")))
        return seeds

    def _map_tick(self):
        seeds = self._map_seeds()
        if seeds != self._map_requested:
            self._map_requested = seeds
            mt.request(seeds, owner="quick")
        self._refresh_map_text()
        if hasattr(self, "slot_btns"):
            for b in self.slot_btns:
                b.update()
        self.app.after(1500, self._map_tick)

    def _map_changed(self):
        base = int(self.v_seed.get()) if ds.valid_seed(self.v_seed.get()) else self.cfg["seed"]
        env = int(self.v_env.get())
        mission = int(self.v_mission.get())
        if mission == ds.BOSS and env == ds.CITY:
            env = 0
        seed = ds.with_fields(base, race=[k for k, _ in ds.RACES].index(self.v_race.get()), env=env,
                              time=int(self.v_time.get()), difficulty=self.st_diff.value(), mission=mission)
        self._set_seed(seed)

    def _set_seed(self, seed):
        if ds.is_city_boss(seed):
            seed = ds.with_fields(seed, env=0)
        self.cfg["seed"] = seed
        d = ds.decode(seed)
        for var, val in ((self.v_seed, str(seed)), (self.v_mission, str(d["mission"])), (self.v_race, ds.RACES[d["race"]][0]), (self.v_env, str(d["env"])),
                         (self.v_time, str(d["time"])), (self.v_diff, str(d["difficulty"]))):
            if var.get() != val:
                var.set(val)
        self._sync_map_constraints()
        self._rebuild_objectives()
        self._refresh_map_text()
        self._rebuild_units()
        if hasattr(self, "strong"):
            self.strong.refresh(seed)
        self._save()

    def _pick_terrain(self):
        seed = self.cfg["seed"]
        spec = ds.encode_objectives(seed, self.cfg.get("objectives"))

        def picked(chosen):
            real_seed = map_picker._seed_int(chosen)
            if real_seed is None:
                return
            self._set_seed(real_seed)
            self._map_requested = None
            self.app.say(T('换了地形：{0}', ds.describe(real_seed)), "ok")

        cands = [mt.custom_key(s, spec) for s in map_picker.candidates(seed)]
        map_picker.MapPicker(self.view, mt.custom_key(seed, spec), cands, picked,
                             lambda: bool(self.app.state.get("running")), title=ds.describe(seed)).exec()
        self._map_requested = None

    def _default_map(self):
        self._set_seed(ds.DEFAULT["seed"])

    def _format_map_objs(self, layout):
        seed = self.cfg["seed"]
        d = ds.decode(seed)
        if d["mission"] == ds.BOSS:
            return tr("本图任务：击杀阵营首领"), ui.MUTED
        if d["mission"] == ds.GENOCIDE:
            return tr("本图任务：报复打击"), ui.MUTED
        missions, extracts, drops = mt.objective_groups(layout)
        if missions:
            items = [f"{g['index']}. {ds.objective_name(g['name'])}" + (tr("（隐藏）") if g["hidden"] else "") for g in missions]
            legend = tr("黄点=任务 · 蓝点=撤离") + (tr(" · 浅蓝=投递箱") if drops else "")
            head = T("本图任务（共 {0} 个｜{1}）：", len(missions), legend)
            return head + "\n" + "  ".join(items), ui.INK
        objs = ds.sanitize_objectives(seed, self.cfg.get("objectives"))
        if objs:
            parts = [f"{ds.objective_name(k)}×{objs[k]}" for k, *_ in ds.OBJECTIVES if k in objs]
            return T("自选任务（游戏运行中可预览点位）：{0}", tr("、").join(parts)), ui.MUTED
        return tr("本图任务：游戏运行中（主菜单 / 飞船）自动显示"), ui.MUTED

    def _refresh_map_text(self):
        self.map_hint.config(text=tr("点此选择地形（需游戏运行中）"))
        layout = mt.load(self._map_key())
        if hasattr(self, "map_thumb"):
            self.map_thumb.set_cells(layout)
        if hasattr(self, "map_objs"):
            text, fg = self._format_map_objs(layout)
            self.map_objs.config(text=text, fg=fg)

    # ------------------------------------------------------------ 出怪
    def _build_spawn(self):
        card = ui.Card(self.view, "SPAWN", "出怪", fill=ui.SALMON)
        self.seg_mode = self._seg(self._line(card, None, 0), MODE_TABS, self.v_mode, lambda v: self._mode_changed())
        self.mode_note = card.add(ui.text(card.body, "", muted=True, size=9), top=6)

        self.units_box = QWidget()
        ub = QVBoxLayout(self.units_box)
        ub.setContentsMargins(0, 0, 0, 0)
        ub.setSpacing(0)
        ub.addSpacing(8)
        self.units_title = ui.text(None, "", bold=True, size=10)
        ub.addWidget(self.units_title)
        ub.addSpacing(2)
        grid_w = QWidget()
        self.units_grid = QGridLayout(grid_w)
        self.units_grid.setContentsMargins(0, 0, 0, 0)
        self.units_grid.setHorizontalSpacing(10)
        self.units_grid.setVerticalSpacing(4)
        self.units_grid.setColumnStretch(0, 1)
        self.units_grid.setColumnStretch(1, 1)
        ub.addWidget(grid_w)
        ub.addSpacing(4)
        self.units_hint = ui.text(None, "", muted=True, size=8)
        ub.addWidget(self.units_hint)
        card.add(self.units_box)

        self.params = QWidget()
        pl = QVBoxLayout(self.params)
        pl.setContentsMargins(0, 0, 0, 0)
        pl.setSpacing(4)
        card.add(self.params, top=6)

        lay = self._line(None, None, 0, box=pl)
        lay.addWidget(self._label("场上最多", 8), 0, VC)
        self.st_max = ui.Stepper(None, self.v_max, 1, 40, command=self._save, width=3)
        lay.addWidget(self.st_max, 0, VC)
        lay.addSpacing(6)
        lay.addWidget(small("只"), 0, VC)
        self.row_max = lay.row_widget

        lay = self._line(None, None, 0, box=pl)
        lay.addWidget(self._label("每批几只", 8), 0, VC)
        self.seq_box = ui.Entry(None, self.v_seq, width=12, font=ui.f_mono(11, True))
        self.e_seq = self.seq_box.edit
        lay.addWidget(self.seq_box, 0, VC)
        self.e_seq.editingFinished.connect(self._seq_typed)
        lay.addSpacing(8)
        lay.addWidget(small("逗号隔开，轮着来", 9, False, ui.MUTED), 0, VC)
        self.row_seq = lay.row_widget

        lay = self._line(None, None, 0, box=pl)
        self.gap_label = self._label("隔几秒", 8)
        lay.addWidget(self.gap_label, 0, VC)
        self.st_gap = ui.Stepper(None, self.v_gap, 0, 60, command=self._save, width=3, is_float=True)
        lay.addWidget(self.st_gap, 0, VC)
        lay.addSpacing(6)
        lay.addWidget(small("秒"), 0, VC)
        self.row_gap = lay.row_widget

        lay = self._line(None, None, 0, box=pl)
        lay.addWidget(self._label("从第", 8), 0, VC)
        self.st_wave = ui.Stepper(None, self.v_wave, 2, 99, command=self._save, width=3)
        lay.addWidget(self.st_wave, 0, VC)
        lay.addSpacing(6)
        lay.addWidget(small("波开打"), 0, VC)
        self.row_wave = lay.row_widget
        return card

    def _rebuild_units(self):
        race = ds.race_key(self.cfg["seed"])
        if race == self._race_built:
            return
        self._race_built = race
        ui.clear_layout(self.units_grid)
        chosen = set(self.cfg["spawn"]["units"].get(race, []))
        ok, removed = ds.pickable(race)
        self.unit_vars = {}
        for i, m in enumerate(ok):
            var = ui.Var(m["path"] in chosen)
            self.unit_vars[m["path"]] = var
            note = "未实测" if m.get("test") == "untested" else None
            cb = ui.CheckBox(None, ds.label(m), var, command=self._units_changed, note=note)
            self.units_grid.addWidget(cb, i // 2, i % 2, Qt.AlignmentFlag.AlignLeft | VC)
        self.units_title.config(text=T('要出的怪（{0}，只能选这张图的种族）', tr(dict(ds.RACES)[race])))
        hint = tr("名字是游戏里显示的，括号里是我们平时的叫法。")
        if removed:
            hint += T('另有 {0} 种实测刷了会崩或刷不出来，已从清单拿掉。', removed)
        if not ok:
            hint = "没读到怪物清单（ai\\drill_monsters.json）。"
        self.units_hint.config(text=hint)

    def _units_changed(self):
        race = ds.race_key(self.cfg["seed"])
        self.cfg["spawn"]["units"][race] = [p for p, v in self.unit_vars.items() if v.get()]
        self._save()

    def _seq_typed(self):
        seq = ds.parse_seq(self.v_seq.get() or "")
        if seq is None:
            self.v_seq.set(",".join(map(str, self.cfg["spawn"]["seq"])))
            self.app.say("每批几只要填 1~40 的数，用逗号隔开，比如 1,2", "warn")
            return
        self.v_seq.set(",".join(map(str, seq)))
        self._save()

    def _mode_changed(self, save=True):
        mode = self.v_mode.get()
        self.mode_note.config(text=MODE_NOTE[mode])
        self.units_box.setVisible(mode in ("only", "seq"))
        self.row_max.setVisible(mode == "only")
        self.row_seq.setVisible(mode == "seq")
        self.row_gap.setVisible(mode in ("only", "seq"))
        self.row_wave.setVisible(mode == "wave")
        self.params.setVisible(mode != "vanilla")
        if mode == "only":
            self.gap_label.config(text="少了隔")
        elif mode == "seq":
            self.gap_label.config(text="死光后隔")
        lab = self.gap_label
        lab.setFixedWidth(max(ui.chars(lab.font(), 8), ui._tw(lab.font(), lab.text()) + 8))
        if save:
            self._save()

    # ------------------------------------------------------------ 运行
    def _build_run(self):
        card = ui.Card(self.view, "RUN", "运行", fill=ui.MINT)
        lay = self._line(card, None, 0, left=False)
        lay.addWidget(small("用哪个 AI 脚本"), 0, VC)
        lay.addStretch(1)
        lay.addWidget(ui.Button(None, "刷新", self._refresh_scripts, padx=8, pady=1, shadow=2, font=ui.f_zh(9, True)),
                      0, VC)
        self.script_w = QWidget()
        self.script_box = QVBoxLayout(self.script_w)
        self.script_box.setContentsMargins(0, 0, 0, 0)
        self.script_box.setSpacing(4)
        card.add(self.script_w, top=6)
        self.what_note = card.add(ui.text(card.body, "", muted=True, size=9), top=4)
        lay = self._line(card, None, 6)
        self.cb_primary = ui.CheckBox(None, "只用主武器", self.v_primary, command=self._save,
                                      note="开局不叫支援武器，背包、补给照叫")
        lay.addWidget(self.cb_primary, 0, VC)

        card.add(ui.text(card.body, "什么时候停（满足任意一条就收尾、关游戏）", bold=True, size=10), top=10)
        lay = self._line(card, None, 4)
        self.cb_kills = ui.CheckBox(None, "打死", self.v_kill_on, command=self._save)
        lay.addWidget(self.cb_kills, 0, VC)
        lay.addSpacing(8)
        self.st_kills = ui.Stepper(None, self.v_kills, 1, 999, command=self._save, width=4)
        lay.addWidget(self.st_kills, 0, VC)
        lay.addSpacing(6)
        lay.addWidget(small("只"), 0, VC)
        lay = self._line(card, None, 4)
        self.cb_death = ui.CheckBox(None, "她第一次死", self.v_death, command=self._save)
        lay.addWidget(self.cb_death, 0, VC)
        lay = self._line(card, None, 4)
        self.cb_min = ui.CheckBox(None, "超过", self.v_min_on, command=self._save)
        lay.addWidget(self.cb_min, 0, VC)
        lay.addSpacing(8)
        self.st_min = ui.Stepper(None, self.v_min, 1, 600, command=self._save, width=4, is_float=True)
        lay.addWidget(self.st_min, 0, VC)
        lay.addSpacing(6)
        lay.addWidget(small("分钟"), 0, VC)
        card.add(ui.text(card.body, "都不勾就只能手动点击「停止」。时间从有人出场算起。", muted=True, size=9), top=4)

        lay = self._line(card, None, 14)
        self.btn_stop = ui.Button(None, "停止", self.stop, kind="danger", padx=26, pady=6, font=ui.f_zh(11, True))
        lay.addWidget(self.btn_stop, 0, VC)
        self.start_hint = card.add(ui.text(card.body, "", muted=True, size=9), top=10)
        return card

    def _refresh_scripts(self):
        self._rebuild_scripts()
        self.app.say(T('AI 脚本列表重新找了一遍：{0} 个（ai\\hellbox_scripts 和带 hellbox-script 标记的脚本）', len(self.scripts)), "ok")

    def _rebuild_scripts(self):
        self.scripts = ds.list_scripts()
        ui.clear_layout(self.script_box)
        self.script_vars = {}
        ok_ids = [e["id"] for e in self.scripts if not e["problems"]]
        cur = self.v_script.get()
        if cur not in ok_ids:
            if cur:
                self.app.say(T('之前选的 AI 脚本（{0}）找不到了，改选「{1}」', cur, self.scripts[0]['name']), "warn")
            cur = ok_ids[1] if len(ok_ids) > 1 else ok_ids[0]
            self.v_script.set(cur)
        for e in self.scripts:
            var = ui.Var(e["id"] == cur)
            self.script_vars[e["id"]] = var
            if e["problems"]:
                note = tr("用不了：") + "；".join(e["problems"])
            elif e["mtime"]:
                note = T('{0} · 改于 {1}', os.path.basename(e['script']), datetime.fromtimestamp(e['mtime']).strftime('%m-%d %H:%M'))
            else:
                note = None
            cb = ui.CheckBox(None, e["name"], var, command=lambda sid=e["id"]: self._script_picked(sid),
                             note=note, radio=True)
            self.script_box.addWidget(cb, 0, Qt.AlignmentFlag.AlignLeft)
            if e["problems"]:
                cb.set_enabled(False)
        self._what_changed(save=False)

    def _script_picked(self, sid):
        for k, v in self.script_vars.items():
            if v.get() != (k == sid):
                v.set(k == sid)
        self.v_script.set(sid)
        self._what_changed()

    def current_script(self):
        return ds.find_script(self.v_script.get(), self.scripts)

    def _what_changed(self, save=True):
        e = self.current_script()
        self.cb_primary.set_enabled(bool(e) and "primary_only" in e["options"])
        solo = bool(e) and e["players"] == "solo"
        self.cb_death.label.config(text="她第一次死" if solo else "第一次有人死")
        self.what_note.config(text=e["desc"] if e else "")
        if save:
            self._save()

    # ------------------------------------------------------------ 状态
    def _build_status(self):
        card = ui.Card(self.view, "STATUS", "运行状态", fill=ui.SKY)
        self.st_square = ui.Square(color=ui.DISABLED, size=22)
        self.st_word = ui.Label("未开始", font=ui.f_zh(16, True))
        card.add(ui.line(self.st_square, 10, self.st_word))
        self.st_msg = card.add(ui.text(card.body, "选好设置，点击「开始」。", size=10), top=6)
        self.st_nums = card.add(ui.Label("", font=ui.f_mono(11, True)), top=8)
        self.st_types = card.add(ui.text(card.body, "", muted=True, size=9), top=4)

        card.add(ui.Label("这次的设置", font=ui.f_zh(10, True), fg=ui.MUTED), top=10)
        self.st_cfg = card.add(ui.text(card.body, "", size=9))
        card.add(ui.Label("记录文件夹", font=ui.f_zh(10, True), fg=ui.MUTED), top=8)
        self.st_dir = card.add(ui.Label("（尚未开始）", font=ui.f_mono(9), wrap=True, breakable=True))
        self.btn_open = card.add(ui.Button(None, "打开记录文件夹", self.open_dir, padx=10, pady=3), top=8, align=ui.LEFT)
        return card

    # ------------------------------------------------------------ 设置读写
    def _collect(self):
        sp = self.cfg["spawn"]
        sp["mode"] = self.v_mode.get()
        sp["max"] = self.st_max.value()
        seq = ds.parse_seq(self.v_seq.get() or "")
        if seq:
            sp["seq"] = seq
        sp["gap"] = self.st_gap.value()
        sp["start_wave"] = self.st_wave.value()
        if hasattr(self, "strong"):
            self.cfg["strong"] = self.strong.value()
        if not build.is_public():
            self.cfg["run"] = {"script": self.v_script.get(), "primary_only": bool(self.v_primary.get())}
            self.cfg["stop"] = {"kills": self.st_kills.value() if self.v_kill_on.get() else 0,
                                "first_death": bool(self.v_death.get()),
                                "minutes": self.st_min.value() if self.v_min_on.get() else 0}
        self.cfg = ds.normalize(self.cfg)
        return self.cfg

    def _save(self):
        try:
            ds.save_last(self._collect())
        except OSError:
            pass
        if not build.is_public() and not self.running():
            self.st_cfg.config(text=self._cfg_text(self.cfg))

    # ------------------------------------------------------------ 开始 / 停止
    def running(self):
        return bool(self.runner_pid and pid_alive(self.runner_pid))

    def start(self):
        if build.is_public():
            self.start_public()
            return
        if self.running():
            return
        cfg = self._collect()
        bad = ds.problems(cfg)
        if bad:
            self.app.warn("\n".join(bad))
            return
        if self.app.state.get("script") != "on":
            self.app.warn("游戏内的 MOD 不是最新版（或未开启），出怪设置不会生效。\n请先在「关于」页开启「核心」开关（需先关闭游戏）。")
            return
        if not os.path.exists(PYTHON):
            self.app.error(T('找不到 Python：{0}', PYTHON))
            return
        if self.app.state.get("running") and not self.app.ask(
                "游戏正在运行。开始后会先关闭游戏（未保存的进度会丢失），再按这里的设置重新启动。\n确定继续吗？"):
            return
        ds.save_last(cfg)
        run = os.path.join(ds.RUNS, "manual_" + datetime.now().strftime("%Y%m%d_%H%M%S"))
        os.makedirs(run, exist_ok=True)
        req = os.path.join(run, "drill_request.json")
        with open(req, "w", encoding="utf-8") as f:
            json.dump(cfg, f, ensure_ascii=False, indent=1)
        env = dict(os.environ, PYTHONIOENCODING="utf-8")
        try:
            out = open(os.path.join(run, "drill_runner_stdout.txt"), "w", encoding="utf-8")
            self.proc = subprocess.Popen([PYTHON, "-B", RUNNER, req, "--run", run], cwd=paths.ROOT, stdout=out,
                                         stderr=subprocess.STDOUT, stdin=subprocess.DEVNULL, env=env,
                                         creationflags=NO_WINDOW)
        except OSError as e:
            self.app.error(T('启动失败：{0}', e))
            return
        self.runner_pid = self.proc.pid
        self.run_dir = run
        self.last = {"state": "starting", "msg": "准备中……"}
        self.st_cfg.config(text=self._cfg_text(cfg))
        self.app.say("开始了：先关旧游戏，再开游戏进关。", "info")
        self._show()
        self.sync()
        self._poll_later()

    def start_public(self):
        from pages import training
        cfg = copy.deepcopy(self._collect())
        cfg["spawn"]["mode"] = "vanilla"
        cfg["run"] = {"script": ds.GAME_ONLY}
        cfg["stop"] = {"kills": 0, "first_death": False, "minutes": 0}
        bad = ds.problems(cfg)
        if bad:
            self.app.warn("\n".join(bad))
            return

        def action():
            if build.game_running():
                # 2026-11-25：只看代码新旧（status 里的 code_is_stale）。以前多加了 out_is_stale，
                #   它连设置文件也算：游戏开着改过场加速 / 名字这类热生效设置后，选图就误报「不是最新版」
                if build.status() != "on":
                    raise RuntimeError("游戏里的 MOD 不是最新版，不能在飞船上开。请先在游戏中正常退出，再点击「开始」（会先更新 MOD 再开游戏）。")
                ds.save_last(cfg)
                return training.start_in_game(cfg, self._drop_play_trial)
            if build.status() not in ("on", "old"):
                raise RuntimeError("请先打开「关于」页的「核心」开关。")
            if build.status() != "on" or build.out_is_stale():
                build.install()
            ds.save_last(cfg)
            training.launch_online(cfg, self._drop_play_trial)  # 2026-11-22：正常开游戏（在线），进飞船后自动开图
            return "游戏已启动：进到飞船后自动开这张图（10 分钟内）。"

        self.app.run(action, working="正在进入关卡…")

    def _drop_play_trial(self):
        cfg = pm.load()
        if not cfg.get("trial"):
            return False
        pm.update_keys({"trial": ""})
        self.trial_cfg["trial"] = ""
        for page in self.app.pages:
            if page.key == "play" and isinstance(getattr(page, "cfg", None), dict):
                page.cfg["trial"] = ""
        return True

    def stop(self):
        if not self.run_dir:
            return
        try:
            open(os.path.join(self.run_dir, "STOP"), "w").close()
            self.app.say("已请求停止：等她收尾、关游戏……", "info")
        except OSError as e:
            self.app.say(T('停不了：{0}', e), "err")

    def open_dir(self):
        if self.run_dir and os.path.isdir(self.run_dir):
            os.startfile(self.run_dir)

    def _attach_current(self):
        try:
            with open(ds.CURRENT, encoding="utf-8") as f:
                cur = json.load(f)
        except (OSError, ValueError):
            cur = None
        if cur and pid_alive(cur.get("runner_pid")) and os.path.isdir(cur.get("run", "")):
            self.runner_pid = cur["runner_pid"]
            self.run_dir = cur["run"]
            try:
                with open(os.path.join(self.run_dir, "drill_settings.json"), encoding="utf-8") as f:
                    run_cfg = json.load(f)
                self.st_cfg.config(text=self._cfg_text(ds.normalize(run_cfg)))
            except (OSError, ValueError, KeyError, TypeError):
                pass
            self._poll_later()
        self._show()

    def _poll_later(self):
        ui.cancel(self._poll_timer)
        self._poll_timer = self.app.after(POLL_MS, self._poll)

    def _poll(self):
        self._poll_timer = None
        if not self.run_dir:
            return
        try:
            with open(os.path.join(self.run_dir, "drill_status.json"), encoding="utf-8") as f:
                self.last = json.load(f)
        except (OSError, ValueError):
            pass
        alive = self.running()
        if not alive and self.last.get("state") != "done":
            self.last = dict(self.last, state="done",
                             reason=(self.last.get("reason") or "运行程序意外退出（看记录文件夹里的 drill_runner_stdout.txt）")
                             + "；已替它让陪玩程序停下、关游戏")
            self._cleanup_orphans()
        self._show()
        if alive:
            self._poll_later()
        else:
            self.runner_pid = None
            self.proc = None
            self.app.say(tr("这次跑完了：") + tr(self.last.get("reason") or ""), "ok")
            self.sync()

    def _cleanup_orphans(self):
        try:
            open(os.path.join(self.run_dir, "STOP"), "w").close()
        except OSError:
            pass

        def kill_game():
            subprocess.run(["taskkill", "/IM", "helldivers.exe", "/F"], capture_output=True, creationflags=NO_WINDOW)

        self.app.after(5000, lambda: self.app.bg(kill_game))

    def _cfg_text(self, cfg):
        entry = ds.find_script(cfg["run"]["script"], self.scripts)
        return "\n".join([T('地图 {0}：{1}', cfg['seed'], ds.describe(cfg['seed'])), ds.spawn_text(cfg),
                          ds.run_text(cfg, entry) if entry else ds.run_text(cfg), ds.stop_text(cfg)])

    def _mon_names(self):
        if getattr(self, "_mons", None) is None:
            mons = {m["name"]: ds.label(m) for ms in ds.load_monsters().values() for m in ms}
            mons["cyborg_dog"] = mons.get("cyborg_dog_01", "cyborg_dog")
            self._mons = mons
        return self._mons

    def _show(self):
        st = self.last or {}
        state = st.get("state", "idle") if self.run_dir else "idle"
        word, color = STATE_TEXT.get(state, (state, ui.YELLOW))
        self.st_word.config(text=word)
        self.st_square.set_color(color)
        msg = st.get("msg") or ""
        if state == "done" and st.get("reason"):
            msg = tr("停的原因：") + tr(st["reason"])
        self.st_msg.config(text=msg or "选好设置，点击「开始」。")
        if self.run_dir:
            el = st.get("elapsed", 0) or 0
            cl = st.get("cleared") or 0
            self.st_nums.config(text=T('打死 {0}   出了 {1}   死了 {2} 次   {3}:{4:02d}', st.get('kills', 0), st.get('spawned', 0), st.get('deaths', 0), int(el // 60), int(el % 60))
                                     + (T('\n另有 {0} 只是她死 / 重生时游戏清掉的，不算打死', cl) if cl else ""))
            mons = self._mon_names()
            seen, dead = st.get("seen_by") or {}, st.get("dead_by") or {}
            parts = [f"{mons.get(k, k)} {dead.get(k, 0)}/{n}" for k, n in sorted(seen.items(), key=lambda kv: -kv[1])]
            self.st_types.config(text=(tr("各种怪 打死/出了：") + ", ".join(parts)) if parts else "")
            self.st_dir.config(text=self.run_dir)
        else:
            self.st_nums.config(text="")
            self.st_types.config(text="")
            self.st_cfg.config(text=self._cfg_text(self.cfg))
        self.btn_open.set_enabled(bool(self.run_dir))

    def sync(self):
        self.sync_core()
        self._sync_star()
        self._sync_trial()
        if build.is_public():
            self.btn_start.set_enabled(not self.app.busy and self.app.state["running"] is not None and self.app.mod_on())
            return
        running = self.running()
        script = self.app.state.get("script")
        self.btn_start.set_enabled(not running and not self.app.busy)
        self.btn_stop.set_enabled(running)
        warn = False
        if running:
            hint = "正在运行。点击「停止」= 让它收尾并关闭游戏（几秒到半分钟）。"
        elif self.app.busy:
            hint = "别的页正在改游戏文件，等它做完。"
        elif script not in (None, "on"):
            hint, warn = "游戏内的 MOD 不是最新版：请先打开右上角「核心」开关，出怪设置才会生效。", True
        else:
            hint = "点击「开始」会先关掉正在运行的游戏，再按这里的设置开游戏、直接进训练关（不碰战役进度）。"
        self.start_hint.config(text=hint, fg=ui.WARN if warn else ui.MUTED)

    def on_show(self):
        self.trial_cfg = pm.load()
        self.trial_cfg.pop("_was_off", None)
        if not build.is_public() and not self.running():
            self._rebuild_scripts()
        self.sync()
