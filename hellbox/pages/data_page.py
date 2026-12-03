"""
数据页：普通模式改敌人 / 武器 / 战备的全局倍数；开发者模式按块编辑。设置写入 data-live.txt，游戏每秒读取；存档和命令拼法见 pages/data_blocks.py。
"""
import copy

from PySide6.QtCore import QRect, Qt
from PySide6.QtWidgets import QGridLayout, QVBoxLayout, QWidget

import ui
from pages import data_blocks as db
from pages.base import Page
try:
    from i18n import T, tr
except ImportError:
    def tr(s):
        return s

    def T(template, *args, **kw):
        return template.format(*args, **kw)

POLL_MS = 1500
VC = Qt.AlignmentFlag.AlignVCenter
WHERE_ZH = {"game": "对局中", "menu": "在飞船 / 菜单", "boot": "游戏刚开", "loading": "加载中"}
RACE_ZH = {"bugs": "虫族", "cyborgs": "生化人", "illuminates": "光能者"}
VEH_ORIG_UNIT, VEH_ORIG_COUNT = "characters/cyborg_initiate/cyborg_initiate_elite", 3


def _small(text, command, kind="plain"):
    return ui.Button(None, text, command, kind=kind, font=ui.f_zh(9, True), padx=9, pady=2, shadow=2)


class KindList(ui.Clickable):

    H = 44

    def __init__(self, page):
        super().__init__()
        from pages import mod_registry as mr
        self.page = page
        self.cats = mr.CATEGORIES
        self.hover_i = None
        self.setMouseTracking(True)
        self.setFixedHeight(self.H * len(self.cats) + 4)
        self.setMinimumWidth(158)

    def _status_text(self, k):
        from pages import mod_registry as mr
        parts = []
        mods_st = mr.mods_summary_by_cat(self.page.data.get("mods"), cat=k)
        if mods_st:
            parts.append(f"{len(mods_st)}项特性")
        if k == "bindings":
            n_b = len(mr.clean_bindings(self.page.data.get("bindings")))
            if n_b:
                parts.append(f"{n_b}项合体")
        elif k == "strat":
            n_st = sum(1 for c in db.STRAT_CATS if self.page.data["live"].get("strat_" + c) is not None)
            if n_st:
                parts.append(f"{n_st}类细改")
        elif k in ("player", "enemy", "spawn", "weapon", "rules") and self.page.data["live"].get(k) is not None:
            cell = self.page.data["blocks"][k][self.page.data["live"][k]]
            if cell:
                parts.append(cell["name"])
        return " · ".join(parts) if parts else tr("原版"), bool(parts)

    def paintEvent(self, _e):
        with ui.painter(self) as p:
            w = self.width()
            for i, (k, name, col, _hc, _desc) in enumerate(self.cats):
                r = QRect(0, 2 + i * self.H, w, self.H - 4)
                if k == self.page.kind:
                    p.fillRect(r, ui.qc(ui.INK))
                    p.fillRect(r.adjusted(2, 2, -2, -2), ui.qc(ui.WHITE))
                elif i == self.hover_i:
                    p.fillRect(r, ui.qc(ui.PLAIN_HOVER))
                p.fillRect(r.left() + 10, r.top() + 9, 12, 12, ui.qc(ui.INK))
                p.fillRect(r.left() + 12, r.top() + 11, 8, 8, ui.qc(col))
                p.setPen(ui.qc(ui.INK))
                p.setFont(ui.f_zh(10, True))
                p.drawText(QRect(r.left() + 30, r.top() + 2, w - 34, 20), Qt.AlignmentFlag.AlignLeft | VC, tr(name))
                label, active = self._status_text(k)
                p.setFont(ui.f_zh(8))
                p.setPen(ui.qc(ui.GOOD if active else ui.MUTED))
                label = p.fontMetrics().elidedText(label, Qt.TextElideMode.ElideRight, w - 36)
                p.drawText(QRect(r.left() + 30, r.top() + 20, w - 34, 16), Qt.AlignmentFlag.AlignLeft | VC, label)

    def _at(self, e):
        i = int((e.position().y() - 2) // self.H)
        return i if 0 <= i < len(self.cats) else None

    def mouseMoveEvent(self, e):
        i = self._at(e)
        if i != self.hover_i:
            self.hover_i = i
            self.update()

    def leaveEvent(self, e):
        self.hover_i = None
        super().leaveEvent(e)

    def mousePressEvent(self, e):
        i = self._at(e)
        if e.button() == Qt.MouseButton.LeftButton and i is not None:
            self.page.pick(self.cats[i][0])


class DataPage(Page):
    key = "data"
    tab = "数据"

    def build(self):
        self.data = db.load()
        self._migrate_ghost_blocks()
        self.editors = {}
        self.editing = None
        self.waiting_since = None
        self.kind = "action"
        self.strat_sub = "blue"
        self.dev = None
        self.kon = None

        self.btn_reset_all = _small("全部恢复原版", self.reset_simple)
        self.head_lay.addWidget(self.btn_reset_all, 0, VC)
        self.btn_random_play = _small("🎲 随机玩法", self.open_random_gameplay, kind="primary")
        self.btn_export_code = _small("导出修正参数码", self.export_modifier_code, kind="accent")
        self.btn_import_code = _small("导入代码编辑", self.import_modifier_code)
        self.head_lay.addWidget(self.btn_random_play, 0, VC)
        self.head_lay.addSpacing(6)
        self.head_lay.addWidget(self.btn_import_code, 0, VC)
        self.head_lay.addSpacing(6)
        self.head_lay.addWidget(self.btn_export_code, 0, VC)

        # ---------------- 编辑时顶上固定的一条：名字 确定 返回 …… 删除
        edit = QWidget()
        el = QVBoxLayout(edit)
        el.setContentsMargins(0, 0, 0, 0)
        el.setSpacing(4)
        self.ed_title = ui.Label("", font=ui.f_zh(11, True))
        self.v_name = ui.Var("")
        self.name_entry = ui.Entry(None, self.v_name, width=18, font=ui.f_zh(10), pad=(6, 3))
        self.btn_ok = ui.Button(None, "确定", self.commit, kind="accent", padx=12, pady=2)
        self.btn_cancel = ui.Button(None, "返回", self.close_editor, padx=10, pady=2)
        self.btn_del = ui.Button(None, "删掉这块", self.delete_block, kind="danger", padx=8, pady=2)
        el.addWidget(ui.line(self.ed_title, 14, ui.Label("名字", font=ui.f_zh(10, True), fg=ui.MUTED), 6,
                             self.name_entry, 14, self.btn_ok, 8, self.btn_cancel, "<>", self.btn_del))
        self.ed_warn = ui.ElideLabel("", font=ui.f_zh(9, True), fg=ui.MUTED)
        el.addWidget(self.ed_warn)
        self.edit_bar = edit
        edit.hide()
        self.view.pin_lay.addWidget(edit)

        # ---------------- 普通模式：一页滑条
        self.sliders = {}
        self.simple_rows = []
        self.kon_data = db.clean_kon(self.data.get("kon"))
        self.kon_dense_row = None
        self.veh_row = None
        self.kon_rows = []
        veh_after = "spawn" if any(g[0] == "spawn" for g in db.SIMPLE_SHOWN) else "enemy"
        for group, title, color, note, rows in db.SIMPLE_SHOWN:
            card = ui.Card(self.view, "", title, fill=color)
            for row in rows:
                self._slider_row(title, card, row)
            if group == veh_after:
                self.v_kon_dense = ui.Var(self.kon_data["dense"])
                self.kon_dense_row = card.row(
                    "敌人可更密集",
                    ui.Toggle(None, self.v_kon_dense, command=self._kon_dense_flip),
                    help="缩小全阵营敌人的排斥散开半径（cohesion=0、separation_radius=1、separation_factor=999、刷新间隔=0），让敌人能更密集扎堆。",
                    name_w=120,
                )
            self.simple_rows.append(self.view.row(card))
            if group == veh_after:
                self.veh_row = self.view.row(self._veh_card())
                self.kon_rows.append(self.view.row(self._kon_tank_card()))
                self.kon_rows.append(self.view.row(self._kon_patrol_card()))

        # ---------------- 开发者模式：10 大分类 + ECA 工坊，右侧带全局搜索 / 特性卡片 / 细改块
        from pages.feature_cards_widget import FeatureCardList
        from pages.bindings_editor import BindingsEditor
        left = ui.Card(self.view, "WORKSHOP", "12 大玩法工坊", fill=ui.INK)
        self.kinds = KindList(self)
        left.add(self.kinds, top=4)
        self.list_card = ui.Card(self.view, "", "", fill=ui.CARD)

        # 全局搜索 + 只看已修改 + 码长预算条
        self.v_search = ui.Var("")
        self.search_entry = ui.Entry(None, self.v_search, width=22, font=ui.f_zh(9), pad=(6, 3))
        self.search_entry.edit.setPlaceholderText("搜索全部玩法（支持中文/拼音，如 vip / yuyue / shibao / zhujun）")
        self.search_entry.edit.textChanged.connect(lambda _t: self.refill())
        self.v_only_mod = ui.Var(False)
        self.cb_only_mod = ui.CheckBox(None, "只看已改", self.v_only_mod, command=self.refill, font=ui.f_zh(9, True))
        self.budget_lab = ui.Label("", font=ui.f_zh(8, True), fg=ui.MUTED)
        self.btn_clear_mods = _small("全部清零", self._reset_all_workshop)
        self.list_card.add(ui.line(self.search_entry, 8, self.cb_only_mod, "<>", self.budget_lab, 8, self.btn_clear_mods))

        self.feat_box, self.feat_lay = ui.vbox(spacing=8)
        self.list_card.add(self.feat_box, top=8)
        self.feat_cards = FeatureCardList(self.feat_lay, self._mods_state, self._on_mod_changed, bindings_getter=self._bindings_state)
        self.bind_ed = BindingsEditor(self.feat_lay, self._bindings_state, self._mods_state, self._on_binding_changed)

        self.list_body, self.list_lay = ui.vbox()
        self.list_card.add(self.list_body, top=8)
        self.dev_row = self.view.row(left, self.list_card, weights=(2, 5))

        self.kon = bool(getattr(self.app, "kon", False))
        self.set_dev(self.app.dev)
        self.set_kon(self.kon)
        self.app.after(500, self._tick)

    def _slider_row(self, card_title, card, row):
        key, name, values, default, _what, help_text = row
        var = ui.Var(self.data["simple"].get(key, default))
        options = [(v, db.simple_label(row, v, " 原版")) for v in values]
        s = ui.StepSlider(None, options, var, width=270, text_width=92, tail=key == "spawn.limit")
        s.changed = var.get() != default
        rs = _small("原版", None)
        sp = rs.sizePolicy()
        sp.setRetainSizeWhenHidden(True)
        rs.setSizePolicy(sp)
        rs.setVisible(s.changed)

        def done(val):
            if val == default:
                self.data["simple"].pop(key, None)
            else:
                self.data["simple"][key] = val
            s.changed = val != default
            s.update()
            rs.setVisible(s.changed)
            what = tr(name) if card_title in name or name.startswith("报复关") else T("{0}：{1}", tr(card_title), tr(name))
            self._write(T("{0} {1}", what, dict(options)[val]))

        def reset():
            var.set(default)
            done(default)

        s.command = done
        rs.command = reset
        card.row(name, s, 6, rs, help=help_text, name_w=120)
        self.sliders[key] = (var, default, s, rs)

    # ---------------- 坦克屁股出兵
    def _veh_card(self):
        import drill_spec as ds
        self.veh = db.clean_veh(self.data.get("veh"))
        try:
            ok, _removed = ds.pickable(db.VEH_RACE)
        except Exception:  # noqa: BLE001
            ok = []
        self.veh_units = [("characters/" + m["path"], ds.label(m), m) for m in ok]
        self.veh_orig_unit = VEH_ORIG_UNIT
        orig_name = next((lab for path, lab, _m in self.veh_units if path == VEH_ORIG_UNIT), tr("精英新兵"))
        card = ui.Card(self.view, "", "坦克屁股出兵", fill=db.TYPE_COLOR["spawn"])
        self.v_veh_mode = ui.Var(self.veh["mode"])
        seg = ui.Segmented(None, [("vanilla", "原版"), ("only", "只出选中"), ("none", "不出")], self.v_veh_mode,
                           command=self._veh_mode, font=ui.f_zh(9, True), padx=12, pady=4, shadow=3)
        card.row("方式", seg, name_w=120)
        self.v_veh_count = ui.Var(str(self.veh["count"] or VEH_ORIG_COUNT))
        self.veh_step = ui.Stepper(None, self.v_veh_count, 1, 50, width=3, command=self._veh_count)
        self.veh_count_note = ui.Label("", font=ui.f_zh(9), fg=ui.MUTED)
        self.btn_veh_count = _small("原版", self._veh_count_reset)
        self.row_veh_count = card.row("每次放几只", self.veh_count_note, 10, self.btn_veh_count, 8, self.veh_step, name_w=120)
        self.veh_box, self.veh_lay = ui.vbox(spacing=4)
        card.add(self.veh_box, top=4)
        self._veh_refresh()
        return card

    def _veh_refresh(self):
        v = self.veh
        self.row_veh_count.setVisible(v["mode"] != "none")
        self.v_veh_count.set(str(v["count"] or VEH_ORIG_COUNT))
        self.veh_count_note.config(text=T("原版 {0} 只", VEH_ORIG_COUNT) if not v["count"]
                                   else T("改过（原版 {0}）", VEH_ORIG_COUNT))
        self.btn_veh_count.set_enabled(bool(v["count"]))
        ui.clear_layout(self.veh_lay)
        if v["mode"] != "only":
            return
        if not self.veh_units:
            self.veh_lay.addWidget(ui.text(None, "没读到怪物清单（ai\\drill_monsters.json）。", muted=True, size=9))
            return
        grid_w = QWidget(None)
        grid = QGridLayout(grid_w)
        grid.setContentsMargins(8, 2, 8, 0)
        grid.setHorizontalSpacing(16)
        grid.setVerticalSpacing(4)
        grid.setColumnMinimumWidth(1, 24)
        grid.setColumnMinimumWidth(3, 24)
        grid.setColumnStretch(6, 1)
        for i, (path, label, m) in enumerate(self.veh_units):
            var = ui.Var(path in v["sel"])
            cb = ui.CheckBox(None, label, var, command=lambda var=var, path=path: self._veh_unit(path, var),
                             note="未实测" if m.get("test") == "untested" else None)
            grid.addWidget(cb, i // 3, (i % 3) * 2, Qt.AlignmentFlag.AlignLeft | VC)
        self.veh_lay.addWidget(grid_w)
        self.veh_lay.addWidget(ui.text(None, "勾了谁，坦克放出来的兵就换成谁（勾多个就轮着放）。一只都没勾 = 原版。",
                                       muted=True, size=9))

    def _veh_save(self, what):
        self.data["veh"] = db.clean_veh(self.veh)
        self._write(T("{0}：{1}", tr("坦克屁股出兵"), what))

    def _veh_mode(self, mode):
        self.veh["mode"] = mode
        if mode == "only" and not self.veh["sel"]:
            self.veh["sel"] = {VEH_ORIG_UNIT: 1}
        self._veh_refresh()
        self._veh_save({"vanilla": tr("原版"), "only": tr("只出选中"), "none": tr("不出")}[mode])

    def _veh_unit(self, path, var):
        if var.get():
            self.veh["sel"][path] = 1
        else:
            self.veh["sel"].pop(path, None)
        self._veh_save(T("勾了 {0} 种", len(self.veh["sel"])))

    def _veh_count(self, *_a):
        n = int(self.veh_step.value())
        self.veh["count"] = 0 if n == VEH_ORIG_COUNT else n
        self._veh_refresh()
        self._veh_save(T("每次放 {0} 只", n))

    def _veh_count_reset(self):
        self.v_veh_count.set(str(VEH_ORIG_COUNT))
        self._veh_count()

    # ---------------- K-ON! 增强定制版：坦克出兵增强 / 班长和军团增强
    def _kon_tank_card(self):
        k = self.kon_data
        card = ui.Card(self.view, "", "坦克出兵增强", fill=db.TYPE_COLOR["spawn"])
        self.v_kon_tank = ui.Var(k["tank"])
        card.row(
            "坦克增强",
            ui.Toggle(None, self.v_kon_tank, command=self._kon_tank_flip),
            help="步兵战车移速 2.5→4、冲锋 4.5→5.5、转向 0.5→0.8、炮塔转速 0.2→0.5、警戒 15→40、射程 0~80（首选 40），并瞬间放出 35 只畸变人（吐兵间隔 0.01 秒）。",
            name_w=120,
        )
        self.v_kon_tank_cd = ui.Var(k["tank_cd"])
        cd_opts = [(v, db.kon_tank_cd_label(v)) for v in db.KON_TANK_CD_VALUES]
        self.sl_kon_tank_cd = ui.StepSlider(None, cd_opts, self.v_kon_tank_cd, width=270, text_width=92)
        self.sl_kon_tank_cd.changed = k["tank_cd"] != db.KON_TANK_CD_DEFAULT
        self.btn_kon_tank_cd = _small("默认", self._kon_tank_cd_reset)
        sp = self.btn_kon_tank_cd.sizePolicy()
        sp.setRetainSizeWhenHidden(True)
        self.btn_kon_tank_cd.setSizePolicy(sp)
        self.btn_kon_tank_cd.setVisible(self.sl_kon_tank_cd.changed)
        self.sl_kon_tank_cd.command = self._kon_tank_cd_change
        card.row(
            "出兵频率",
            self.sl_kon_tank_cd, 6, self.btn_kon_tank_cd,
            help="调整步兵战车释放 35 只畸变人的冷却间隔，默认 16 秒 CD；可拖动调为无间隔、4~60 秒、仅一次或不释放。拖动时若未开「坦克增强」会自动开启。",
            name_w=120,
        )
        self.v_kon_tank_base = ui.Var(k["tank_base"])
        card.row(
            "增加坦克基数",
            ui.Toggle(None, self.v_kon_tank_base, command=self._kon_tank_base_flip),
            help="生化人巡逻坦克同时存在上限从 1 提到 12，且 1 难度起即可刷出（建议配合上方「场上上限」拉大使用）。",
            name_w=120,
        )
        return card

    def _kon_patrol_card(self):
        k = self.kon_data
        card = ui.Card(self.view, "", "班长和军团增强", fill=db.TYPE_COLOR["enemy"])
        self.v_kon_patrol = ui.Var(k["patrol"])
        self.dd_kon_patrol = ui.Dropdown(None, db.KON_PATROL_MODES, self.v_kon_patrol, command=self._kon_patrol_change)
        self.btn_kon_patrol = _small("原版", self._kon_patrol_reset)
        sp = self.btn_kon_patrol.sizePolicy()
        sp.setRetainSizeWhenHidden(True)
        self.btn_kon_patrol.setSizePolicy(sp)
        self.btn_kon_patrol.setVisible(k["patrol"] != "vanilla")
        card.row(
            "增强模式",
            self.dd_kon_patrol, 8, self.btn_kon_patrol,
            help="选择班长（榴弹兵）与军团士兵的增强方案，默认原版。非原版自动附带：发现距离 12→24、0 秒立即拉警报、敌人更密集（仅近战仅改军团士兵）。",
            name_w=120,
        )
        card.add(ui.text(None, "非原版自动附带：巡逻发现距离 12→24、0 秒立即拉警报、允许更密集扎堆（仅近战只改军团士兵）。",
                         muted=True, size=9), top=4)
        return card

    def _kon_save(self, what):
        self.data["kon"] = db.clean_kon(self.kon_data)
        self._write(what)

    def _kon_dense_flip(self):
        on = bool(self.v_kon_dense.get())
        self.kon_data["dense"] = on
        self._kon_save(tr("敌人可更密集：已开启") if on else tr("敌人可更密集：已恢复原版"))

    def _kon_tank_flip(self):
        on = bool(self.v_kon_tank.get())
        self.kon_data["tank"] = on
        if on:
            self._kon_save(T("坦克出兵增强：已开启（{0}）", db.kon_tank_cd_label(self.kon_data["tank_cd"], "")))
        else:
            self._kon_save(tr("坦克出兵增强：已恢复原版"))

    def _kon_tank_cd_change(self, val):
        self.kon_data["tank_cd"] = int(val)
        self.sl_kon_tank_cd.changed = int(val) != db.KON_TANK_CD_DEFAULT
        self.sl_kon_tank_cd.update()
        self.btn_kon_tank_cd.setVisible(self.sl_kon_tank_cd.changed)
        if not self.kon_data["tank"]:
            self.kon_data["tank"] = True
            self.v_kon_tank.set(True)
        self._kon_save(T("坦克出兵频率：{0}", db.kon_tank_cd_label(val, "")))

    def _kon_tank_cd_reset(self):
        self.v_kon_tank_cd.set(db.KON_TANK_CD_DEFAULT)
        self.kon_data["tank_cd"] = db.KON_TANK_CD_DEFAULT
        self.sl_kon_tank_cd.changed = False
        self.sl_kon_tank_cd.update()
        self.btn_kon_tank_cd.setVisible(False)
        self._kon_save(T("坦克出兵频率：{0}", db.kon_tank_cd_label(db.KON_TANK_CD_DEFAULT, "")))

    def _kon_tank_base_flip(self):
        on = bool(self.v_kon_tank_base.get())
        self.kon_data["tank_base"] = on
        self._kon_save(tr("增加坦克基数：已开启（巡逻坦克上限 12）") if on else tr("增加坦克基数：已恢复原版"))

    def _kon_patrol_change(self, val):
        self.kon_data["patrol"] = val
        self.btn_kon_patrol.setVisible(val != "vanilla")
        self._kon_save(T("班长和军团增强：{0}", tr(db.KON_PATROL_LABEL.get(val, val))))

    def _kon_patrol_reset(self):
        self.v_kon_patrol.set("vanilla")
        self._kon_patrol_change("vanilla")

    def drop_hidden_settings(self, hidden):
        """app._drop_hidden 调：这一模式看不到的数据设置清回原版（2026-11-28 用户定）。
        开发者模式只认块；K-ON 只认滑条和增强卡片；普通模式这页看不到，全部原版。「坦克屁股出兵」卡片没了，一律清掉。"""
        from pages import mod_registry as mr
        dev = bool(self.app.dev) and not hidden
        kon = bool(getattr(self.app, "kon", False)) and not hidden
        what = []
        has_dev_data = (
            any(v is not None for v in self.data["live"].values())
            or bool(mr.mods_diff(self.data.get("mods")))
            or bool(mr.clean_bindings(self.data.get("bindings")))
        )
        if not dev and has_dev_data:
            self.data["live"] = {k: None for k in self.data["live"]}
            self.data["mods"] = {}
            self.data["bindings"] = []
            what.append(tr("开发者模式的数据块、特性卡片与自由合体"))
        if not kon and (db.shown_simple(self.data) or db.has_kon(self.data)):
            self._clear_simple_ui()
            what.append(tr("数据滑条 / K-ON 增强"))
        if db.simple_veh(self.data):
            self.veh = db.clean_veh(None)
            self.data["veh"] = dict(self.veh)
            self.v_veh_mode.set("vanilla")
            self._veh_refresh()
            what.append(tr("坦克屁股出兵"))
        if not what:
            return
        try:
            db.write_live(self.data)
        except OSError as e:
            self.app.say(T("写不进数据文件：{0}", e), "err")
            return
        self.refresh()
        self.app.say(T("这个模式看不到的数据修改已恢复原版：{0}。要用的话在对应模式里重新点。", tr("、").join(what)), "info")

    def _clear_simple_ui(self):
        self.data["simple"] = {k: v for k, v in self.data["simple"].items() if k not in db.SHOWN_ROWS}
        self.kon_data = db.clean_kon(None)
        self.data["kon"] = dict(self.kon_data)
        self.v_kon_dense.set(False)
        self.v_kon_tank.set(False)
        self.v_kon_tank_cd.set(db.KON_TANK_CD_DEFAULT)
        self.sl_kon_tank_cd.changed = False
        self.sl_kon_tank_cd.update()
        self.btn_kon_tank_cd.setVisible(False)
        self.v_kon_tank_base.set(False)
        self.v_kon_patrol.set("vanilla")
        self.btn_kon_patrol.setVisible(False)
        for var, default, s, rs in self.sliders.values():
            var.set(default)
            s.changed = False
            s.update()
            rs.setVisible(False)

    def reset_simple(self):
        if not db.shown_simple(self.data) and not db.simple_veh(self.data) and not db.has_kon(self.data):
            self.app.say("已经全是原版了。", "info")
            return
        self.data["simple"] = {k: v for k, v in self.data["simple"].items() if k not in db.SHOWN_ROWS}
        self.veh = db.clean_veh(None)
        self.data["veh"] = dict(self.veh)
        self.v_veh_mode.set("vanilla")
        self._veh_refresh()
        self.kon_data = db.clean_kon(None)
        self.data["kon"] = dict(self.kon_data)
        self.v_kon_dense.set(False)
        self.v_kon_tank.set(False)
        self.v_kon_tank_cd.set(db.KON_TANK_CD_DEFAULT)
        self.sl_kon_tank_cd.changed = False
        self.sl_kon_tank_cd.update()
        self.btn_kon_tank_cd.setVisible(False)
        self.v_kon_tank_base.set(False)
        self.v_kon_patrol.set("vanilla")
        self.btn_kon_patrol.setVisible(False)
        for var, default, s, rs in self.sliders.values():
            var.set(default)
            s.changed = False
            s.update()
            rs.setVisible(False)
        self._write(tr("全部恢复原版"))

    def _mods_state(self):
        from pages import mod_registry as mr
        if not isinstance(self.data.get("mods"), dict):
            self.data["mods"] = {}
        # 确保返回包含默认值的完整字典并回写
        st = mr.clean_mods(self.data["mods"])
        self.data["mods"] = st
        return st

    def _on_mod_changed(self, what, rebuild=False):
        from pages import mod_registry as mr
        self.data["mods"] = mr.mods_diff(self.data.get("mods"))
        self._write(what)
        if rebuild:
            self.refill()
        else:
            self._update_budget()
            self.kinds.update()

    def _bindings_state(self):
        from pages import mod_registry as mr
        if not isinstance(self.data.get("bindings"), list):
            self.data["bindings"] = []
        bs = mr.clean_bindings(self.data["bindings"])
        self.data["bindings"] = bs
        return bs

    def _on_binding_changed(self, what, rebuild=False):
        from pages import mod_registry as mr
        self.data["mods"] = mr.mods_diff(self.data.get("mods"))
        self.data["bindings"] = mr.clean_bindings(self.data.get("bindings"))
        self._write(what)
        if rebuild:
            self.refill()
        else:
            self._update_budget()
            self.kinds.update()

    def _reset_all_workshop(self):
        from pages import mod_registry as mr
        has_any = (
            bool(mr.mods_diff(self.data.get("mods")))
            or bool(mr.clean_bindings(self.data.get("bindings")))
            or any(v is not None for v in self.data["live"].values())
        )
        if not has_any:
            self.app.say("当前已经全是原版了。", "info")
            return
        if not self.app.ask("把工坊里所有已开启的特性卡片、自由合体词条与在用数据块全部恢复原版吗？（存好的块不会删）"):
            return
        self.data["mods"] = {}
        self.data["bindings"] = []
        for k in self.data["live"]:
            self.data["live"][k] = None
        self._write("工坊全部玩法已恢复原版")

    def _migrate_ghost_blocks(self):
        """把历史残留的 world / mechanics 激活幽灵块迁移进 mods 并清除幽灵 live 引用。"""
        ghost_payload = {}
        changed = False
        for gk in ("world", "mechanics"):
            idx = (self.data.get("live") or {}).get(gk)
            if idx is not None:
                cells = (self.data.get("blocks") or {}).get(gk) or []
                if 0 <= idx < len(cells) and isinstance(cells[idx], dict):
                    ghost_payload[gk] = copy.deepcopy(cells[idx].get("data") or {})
                self.data["live"][gk] = None
                changed = True
        if not changed:
            return
        if ghost_payload:
            from pages import custom_modifiers as cm
            from pages import mod_registry as mr
            migrated = cm.migrate_legacy_to_mods(ghost_payload)
            cur = mr.clean_mods(self.data.get("mods"))
            for k, v in (migrated.get("mods") or {}).items():
                cur[k] = v
            self.data["mods"] = mr.mods_diff(cur)
        try:
            db.save(self.data)
        except OSError:
            pass

    def _update_budget(self):
        from pages import custom_modifiers as cm
        from pages import mod_registry as mr
        payload = cm.snapshot_from_data(self.data)
        if cm.payload_empty(payload):
            self.budget_lab.config(text="当前：全原版", fg=ui.MUTED)
        else:
            s = cm.encode_code(payload, None, fmt="short", include_meta=False)
            d_st, c_st = mr.calc_rating(payload)
            self.budget_lab.config(text=f"超短码 {len(s)} 位 · 难度{'★' * d_st} 整活{'★' * c_st}", fg=ui.GOOD)

    def pick(self, kind):
        self.kind = kind
        if (self.v_search.get() or "").strip():
            self.v_search.set("")
            self.search_entry.edit.setText("")
        if kind in ("bindings", "rules") and self.v_only_mod.get():
            self.v_only_mod.set(False)
        self.kinds.update()
        self.refill()

    def _pick_strat_sub(self, sub):
        self.strat_sub = sub
        self.refill()

    def refill(self):
        from pages import mod_registry as mr
        ui.clear_layout(self.list_lay)
        cat = self.kind
        q = (self.v_search.get() or "").strip()
        only_mod = bool(self.v_only_mod.get())
        self._update_budget()

        title = f"搜索结果：{q}" if q else (f"{mr.CAT_NAME.get(cat, cat)} — {mr.CAT_DESC.get(cat, '')}")
        self.list_card.title_lab.config(text=title)

        # 1. 上半区：自由合体矩阵 或 三层折叠特性卡片（支持跨分类搜索与只看已改）
        if cat == "bindings" and not q and not only_mod:
            self.feat_box.setVisible(True)
            self.bind_ed.render()
            return
        if cat != "rules" or q or only_mod:
            self.feat_box.setVisible(True)
            self.feat_cards.render(cat=None if (q or only_mod) else cat, query=q, only_modified=only_mod)
        else:
            self.feat_box.setVisible(False)
            ui.clear_layout(self.feat_lay)

        if q or only_mod:
            return

        # 2. 下半区：该分类对应的细改数据块（5 色战备收进内部页签！）
        block_kind = None
        if cat in ("player", "enemy", "spawn", "weapon", "rules"):
            block_kind = cat
        elif cat == "strat":
            sep = QWidget()
            sep.setFixedHeight(1)
            ui.filled(sep, ui.DISABLED)
            self.list_lay.addWidget(sep)
            v_sub = ui.Var(self.strat_sub)
            sub_opts = [("blue", "蓝·补给"), ("red", "红·进攻"), ("green", "绿·防御"), ("vehicle", "车辆"), ("yellow", "黄·特殊")]
            seg = ui.Segmented(None, sub_opts, v_sub, command=self._pick_strat_sub, font=ui.f_zh(9, True), padx=10, pady=3, shadow=2)
            self.list_lay.addWidget(ui.line(ui.Label("战备细改表", font=ui.f_zh(10, True)), 10, seg))
            block_kind = "strat_" + self.strat_sub

        if not block_kind or block_kind not in self.data["blocks"]:
            return

        if cat != "rules" and cat != "strat":
            sep0 = QWidget()
            sep0.setFixedHeight(1)
            ui.filled(sep0, ui.DISABLED)
            self.list_lay.addWidget(sep0)

        k = block_kind
        live = self.data["live"].get(k)
        cells = self.data["blocks"][k]
        top, tl = ui.hbox()
        tl.setContentsMargins(8, 6, 8, 6)
        head_lab = "ECA 脚本块：" if k == "rules" else f"{tr(db.TYPE_NAME[k])} 精细块："
        tl.addWidget(ui.Label(head_lab, font=ui.f_zh(10, True)), 0, VC)
        tl.addWidget(ui.Label(cells[live]["name"] if live is not None else tr("原版"), font=ui.f_zh(10, True),
                              fg=ui.GOOD if live is not None else ui.MUTED), 0, VC)
        tl.addStretch(1)
        if live is not None:
            tl.addWidget(_small("恢复原版", lambda bk=k: self.put(bk, None)), 0, VC)
        self.list_lay.addWidget(top)
        filled = [(i, c) for i, c in enumerate(cells) if c]
        if not filled:
            hint = ("还没有 ECA 脚本块：点下面「＋ 新建脚本块」打开完整脚本工坊（内置 20 套官方创意模式一键载入）！"
                    if k == "rules" else
                    "这一类还没有精细数值块。点「＋ 新建一块」可细改单个单位/武器/战备参数。")
            e = ui.text(None, hint, muted=True, size=9)
            e.setContentsMargins(8, 2, 8, 4)
            self.list_lay.addWidget(e)
        for i, cell in filled:
            sep = QWidget()
            sep.setFixedHeight(1)
            ui.filled(sep, ui.DISABLED)
            self.list_lay.addWidget(sep)
            summ = tr(db.summary(k, cell))
            r = ui.HoverRow(cell["name"], summ + tr("。点击「使用」= 游戏里换成这块；「编辑」修改里面的数值。"))
            on = live == i
            r.lay.addWidget(ui.Square(None, ui.MINT if on else ui.CARD, 10), 0, VC)
            col, cl = ui.vbox()
            cl.addWidget(ui.Label(cell["name"], font=ui.f_zh(11, True)))
            cl.addWidget(ui.ElideLabel(summ, font=ui.f_zh(9), fg=ui.MUTED))
            r.lay.addWidget(col, 1, VC)
            if on:
                r.lay.addWidget(ui.Label("正在用", font=ui.f_zh(9, True), fg=ui.GOOD), 0, VC)
            else:
                r.lay.addWidget(_small("使用", lambda i=i, bk=k: self.put(bk, i), kind="primary"), 0, VC)
            r.lay.addWidget(_small("编辑", lambda i=i, bk=k: self.open_editor(bk, i)), 0, VC)
            self.list_lay.addWidget(r)
        bw, bl = ui.hbox()
        bl.setContentsMargins(8, 10, 8, 2)
        nb = _small("＋ 新建脚本块" if k == "rules" else "＋ 新建一块", lambda bk=k: self.open_editor(bk, None), kind="primary" if k == "rules" else "plain")
        nb.set_enabled(len(filled) < db.COUNT)
        bl.addWidget(nb, 0, VC)
        bl.addSpacing(10)
        bl.addWidget(ui.Label(T("{0} / {1} 块", len(filled), db.COUNT), font=ui.f_zh(9), fg=ui.MUTED), 0, VC)
        bl.addStretch(1)
        self.list_lay.addWidget(bw)
        simple = db.simple_summary(self.data)
        if simple:
            note = ui.text(None, T("普通模式的滑条也在生效（乘在块上面）：{0}", simple), muted=True, size=9)
            note.setContentsMargins(8, 10, 8, 0)
            self.list_lay.addWidget(note)
            rb, rl = ui.hbox()
            rl.setContentsMargins(8, 6, 8, 0)
            rl.addWidget(_small("滑条全部恢复原版", self.reset_simple), 0, VC)
            rl.addStretch(1)
            self.list_lay.addWidget(rb)

    def _sync_mode(self):
        dev = bool(self.dev)
        kon = bool(self.kon)
        if self.editing and not dev:
            self.close_editor(ask=False)
        self.head_title.config(text=tr("增强" if kon else self.tab))
        for r in self.simple_rows:
            r.setVisible(not dev)
        if self.kon_dense_row is not None:
            self.kon_dense_row.setVisible(not dev and kon)
        if self.veh_row is not None:
            # 2026-11-28 用户定：普通模式的数据修改不要了（这页普通模式看不到），「坦克屁股出兵」卡片不再显示；
            # 开发者模式用怪物属性里生化人坦克的放兵参数，K-ON 用自己的坦克出兵增强
            self.veh_row.setVisible(False)
        for r in self.kon_rows:
            r.setVisible(not dev and kon)
        self.btn_reset_all.setVisible(not dev)
        self.btn_random_play.setVisible(dev)
        self.btn_export_code.setVisible(dev)
        self.btn_import_code.setVisible(dev)
        self.dev_row.setVisible(dev)
        if dev:
            self.refill()

    def set_dev(self, on):
        on = bool(on)
        if on == self.dev:
            return
        self.dev = on
        self._sync_mode()

    def set_kon(self, on):
        on = bool(on)
        if on == self.kon:
            return
        self.kon = on
        self._sync_mode()

    def put(self, kind, idx):
        if kind not in db.READY or kind not in db.OPEN_KINDS or self.data["live"].get(kind) == idx:
            return
        self.data["live"][kind] = idx
        self._write(T("{0}：{1}", tr(db.TYPE_NAME[kind]),
                      self.data["blocks"][kind][idx]["name"] if idx is not None else tr("回到原版")))

    def _write(self, what):
        try:
            db.write_live(self.data)
        except OSError as e:
            self.app.say(T("写不进数据文件：{0}", e), "err")
            return
        self.waiting_since = self.data["seq"]
        self.refresh()
        running = self.app.state.get("running")
        self.app.say(what + (tr("，游戏内立即生效。") if running else tr("，下次开游戏 / 进地图生效。")), "ok")

    def refresh(self):
        self.kinds.update()
        if self.dev and not self.editing:
            self.refill()
        self._show_status()

    def _editor(self, kind):
        if kind not in self.editors:
            if kind == "player":
                from pages.player_editor import PlayerEditor
                self.editors[kind] = PlayerEditor(self.app, self.view)
            elif kind == "enemy":
                from pages.enemy_editor import EnemyEditor
                self.editors[kind] = EnemyEditor(self.app, self.view)
            elif kind == "weapon":
                from pages.weapon_editor import WeaponEditor
                self.editors[kind] = WeaponEditor(self.app, self.view)
            elif kind.startswith("strat_"):
                from pages.strat_editor import StratEditor
                self.editors[kind] = StratEditor(self.app, self.view, kind[len("strat_"):])
            elif kind == "world":
                from pages.world_editor import WorldEditor
                self.editors[kind] = WorldEditor(self.app, self.view)
            elif kind == "mechanics":
                from pages.mechanics_editor import MechanicsEditor
                self.editors[kind] = MechanicsEditor(self.app, self.view)
            elif kind == "rules":
                from pages.rules_editor import RulesEditor
                self.editors[kind] = RulesEditor(self.app, self.view, on_apply_official=self._apply_official_mode)
            else:
                from pages.spawn import SpawnEditor
                self.editors[kind] = SpawnEditor(self.app, self.view)
            self.editors[kind].set_visible(False)
        return self.editors[kind]

    def _apply_official_mode(self, mode):
        if not self.close_editor(ask=True):
            return
        self._load_payload_into_workshop({"name": mode["name"]}, mode["payload"])

    def open_random_gameplay(self):
        from pages.modifier_dialogs import RandomGameplayDialog
        dlg = RandomGameplayDialog(self.app, mode="data")
        if not dlg.exec() or not getattr(dlg, "result_data", None):
            return
        meta, payload = dlg.result_data
        self._load_payload_into_workshop(meta, payload)

    def _load_payload_into_workshop(self, meta, payload):
        from pages import custom_modifiers as cm
        from pages import mod_registry as mr
        payload = cm.migrate_legacy_to_mods(payload)
        base_name = (meta.get("name") or "").strip() or cm.auto_name(payload)
        loaded = []
        # 载入整套新玩法前清空所有旧激活块，防止旧模式块残留叠加
        for k in self.data["live"]:
            self.data["live"][k] = None
        # 清空旧特性卡片并载入新特性
        if "mods" in payload:
            self.data["mods"] = mr.mods_diff(payload["mods"])
            loaded.append(f"特性卡片({len(self.data['mods'])}项)")
        else:
            self.data["mods"] = {}
        if "bindings" in payload:
            self.data["bindings"] = mr.clean_bindings(payload["bindings"])
            loaded.append(f"自由合体({len(self.data['bindings'])}项)")
        else:
            self.data["bindings"] = []
        first_block_cat = None
        for kind, raw in payload.items():
            if kind in ("mods", "bindings", "world", "mechanics") or kind not in db.OPEN_KINDS:
                continue
            cells = self.data["blocks"][kind]
            idx = next((i for i, c in enumerate(cells) if c is None), None)
            if idx is None:
                last_name = (cells[db.COUNT - 1] or {}).get("name", f"#{db.COUNT}")
                if not self.app.ask(T("「{0}」的 {1} 个块位已满，是否覆盖最后一块「{2}」？", tr(db.TYPE_NAME[kind]), db.COUNT, last_name)):
                    continue
                idx = db.COUNT - 1
            block_data = {"rules": raw} if kind == "rules" else copy.deepcopy(raw)
            cells[idx] = {"name": f"{base_name[:14]}", "data": block_data}
            self.data["live"][kind] = idx
            loaded.append(tr(db.TYPE_NAME[kind]))
            if first_block_cat is None:
                first_block_cat = "strat" if kind.startswith("strat_") else kind
                if kind.startswith("strat_"):
                    self.strat_sub = kind[len("strat_"):]
        if loaded:
            if self.data["mods"]:
                self.v_only_mod.set(True)
            else:
                self.v_only_mod.set(False)
                if self.data["bindings"]:
                    self.kind = "bindings"
                elif first_block_cat:
                    self.kind = first_block_cat
            self._write(T("已载入「{0}」：{1}", base_name, tr("、").join(loaded)))
        else:
            self.app.say("这份玩法里没有可载入的数据段。", "warn")

    # ---------------- 导出 / 反导 自定义修正参数码（V1.20.0）
    def export_modifier_code(self):
        from pages import custom_modifiers as cm
        from pages import mod_registry as mr
        from pages.modifier_dialogs import ExportModifierDialog
        payload = cm.snapshot_from_data(self.data)
        if cm.payload_empty(payload):
            self.app.say("当前没有改动：请先在左侧任一分类开启特性卡片或启用细改块，再点导出。", "warn")
            return

        def on_add_play(item):
            lib = cm.load_library()
            existed = any(x["id"] == item["id"] for x in lib)
            if not existed and len(lib) >= cm.MAX_ITEMS:
                return (f"最多保存 {cm.MAX_ITEMS} 条自定义修正参数，请先去玩法页删掉不用的卡片。", False)
            has_workshop = (
                bool(mr.mods_diff(self.data.get("mods")))
                or bool(mr.clean_bindings(self.data.get("bindings")))
                or any(v is not None for v in self.data["live"].values())
            )
            clear_ws = False
            if has_workshop:
                clear_ws = self.app.ask(
                    "已加入「玩法 → 修正参数」。\n是否同时把当前「数据」工坊清回原版并直接启用该卡片？（若两边同时开着，倍率与规则会叠加两遍）"
                )
            item["enabled"] = bool(clear_ws)
            lib = [x for x in lib if x["id"] != item["id"]]
            lib.append(item)
            cm.save_library(lib)
            if clear_ws:
                self.data["mods"] = {}
                self.data["bindings"] = []
                for k in self.data["live"]:
                    self.data["live"][k] = None
                db.write_live(self.data)
                self.refresh()
            else:
                synced = db.sync_live_from_disk()
                self.data["seq"] = synced["seq"]
            play_page = next((p for p in self.app.pages if p.key == "play"), None)
            if play_page is not None and hasattr(play_page, "reload_custom_modifiers"):
                play_page.reload_custom_modifiers()
            if clear_ws:
                return (f"已加入并开启「{item['name']}」，工坊已恢复原版避免重复叠加。", True)
            return (f"已加入「玩法 → 修正参数」（默认关闭，避免与当前工坊重复叠加）：{item['name']}", True)

        dlg = ExportModifierDialog(self.app, payload, on_add_to_play=on_add_play)
        dlg.exec()

    def import_modifier_code(self):
        from pages.modifier_dialogs import ImportModifierDialog
        dlg = ImportModifierDialog(self.app, mode="data")
        if not dlg.exec() or not getattr(dlg, "result_data", None):
            return
        meta, payload = dlg.result_data
        self._load_payload_into_workshop(meta, payload)

    def open_editor(self, kind, idx):
        if kind not in db.READY:
            return
        cells = self.data["blocks"][kind]
        if idx is None:
            idx = next((i for i, c in enumerate(cells) if c is None), None)
            if idx is None:
                self.app.say(T("这一类最多 {0} 块，先删掉一块。", db.COUNT), "warn")
                return
        cell = cells[idx]
        new = cell is None
        if new:
            cell = {"name": T("{0} {1}", tr(db.TYPE_NAME[kind]), idx + 1), "data": {}}
        ed = self._editor(kind)
        race = None
        ack = db.read_ack() if self.app.state.get("running") else {}
        if ack.get("race") in RACE_ZH:
            race = ack["race"]
        ed.load(copy.deepcopy(cell.get("data") or {}), race)
        self.editing = (kind, idx, new)
        self.v_name.set(cell["name"])
        self.ed_title.config(text=tr(db.TYPE_NAME[kind]) + (tr("（新建）") if new else ""))
        live = self.data["live"].get(kind) == idx
        self.ed_warn.config(text=tr("这块正在使用：点击「确定」后游戏里立即换成改好的。") if live
                            else tr("改完点击「确定」存进这块；要用的话回列表点击「使用」。"), fg=ui.WARN if live else ui.MUTED)
        self.btn_del.set_enabled(not new)
        self.dev_row.hide()
        for k, e in self.editors.items():
            e.set_visible(k == kind)
        self.edit_bar.show()
        self.view.yview_moveto(0)

    def close_editor(self, ask=True):
        if self.editing and ask:
            kind = self.editing[0]
            if self.editors[kind].dirty and not self.app.ask("修改后尚未点击「确定」，放弃这些修改吗？"):
                return False
        self.editing = None
        self.edit_bar.hide()
        for e in self.editors.values():
            e.set_visible(False)
        self.dev_row.setVisible(bool(self.dev))
        self.refresh()
        self.view.yview_moveto(0)
        return True

    def commit(self):
        if not self.editing:
            return
        kind, idx, _new = self.editing
        name = (self.v_name.get() or "").strip()
        if not name or len(name) > 20:
            self.app.warn("块的名字要 1～20 个字。")
            return
        live = self.data["live"].get(kind) == idx
        if live and not self.app.ask("这块正在使用，确定后游戏里马上换成改好的。继续吗？"):
            return
        self.data["blocks"][kind][idx] = {"name": name, "data": self.editors[kind].dump()}
        self.editors[kind].dirty = False
        if live:
            self.editing = None
            self._write(T("「{0}」已保存并生效", name))
        else:
            try:
                db.save(self.data)
            except OSError as e:
                self.app.say(T("存不进去：{0}", e), "err")
                return
            self.app.say(T("「{0}」已保存。回列表点击「使用」就能用。", name), "ok")
        self.close_editor(ask=False)

    def delete_block(self):
        if not self.editing:
            return
        kind, idx, new = self.editing
        if new:
            return
        name = self.data["blocks"][kind][idx]["name"]
        if not self.app.ask(T("删掉块「{0}」？删了找不回来。", name)):
            return
        live = self.data["live"].get(kind) == idx
        self.data["blocks"][kind][idx] = None
        self.editors[kind].dirty = False
        if live:
            self.data["live"][kind] = None
            self.editing = None
            self._write(T("已删掉块「{0}」，{1}回到原版", name, tr(db.TYPE_NAME[kind])))
        else:
            db.save(self.data)
            self.app.say(T("已删掉块「{0}」。", name), "ok")
        self.close_editor(ask=False)

    def _tick(self):
        if self.app.current is self:
            self._show_status()
        self.app.after(POLL_MS, self._tick)

    def _sync_disk_seq(self):
        try:
            disk = db.load()
            dseq = int(disk.get("seq") or 0)
            if dseq > int(self.data.get("seq") or 0):
                self.data["seq"] = dseq
        except Exception:
            pass

    def on_show(self):
        self._sync_disk_seq()
        self._show_status()

    def _show_status(self):
        if not self.app.state.get("running"):
            self.set_when(tr("游戏运行时也能修改，松开即生效") + "　" + tr("游戏未运行：下次启动游戏 / 进入地图后生效"), ui.DISABLED)
            return
        self._sync_disk_seq()
        ack = db.read_ack()
        try:
            seq = int(ack.get("seq") or -1)
        except ValueError:
            seq = -1
        if seq != self.data["seq"]:
            self.set_when(tr("等游戏读取…"), ui.YELLOW)
            return
        where = tr(WHERE_ZH.get(ack.get("where"), ack.get("where") or ""))
        race = tr(RACE_ZH.get(ack.get("race"), ""))
        keys = ("player", "params", "spawn", "weapon", "strat.blue", "strat.red", "strat.green", "strat.vehicle", "strat.yellow",
                "mech", "world", "mods", "bindings", "rules")
        if not db.FULL:
            keys = ("params", "spawn", "mech", "world", "mods", "bindings", "rules")
        errs = [ack[k] for k in keys if (ack.get(k) or "").startswith("err")]
        text = tr("游戏已收到") + (f" · {where}" if where else "") + (f" · {race}" if race else "")
        if errs:
            self.set_when(text + "　" + tr("游戏没认的：") + "；".join(errs), ui.SALMON)
        elif ack.get("guest") == "1" and ack.get("cmod_match") == "1":
            self.set_when(text + "　" + tr("你在别人的房间里：自定义修正参数与房主分享码匹配，已同步生效"), ui.MINT)
        elif ack.get("guest") == "1":
            self.set_when(text + "　" + (tr("你在别人的房间里：这里改的数据都不生效，全部按原版（回到自己的房间或启用与房主相同的分享码再套上）")
                                         if db.FULL else tr("你在别人的房间里：出怪和怪物属性不生效，只有房主的管用")), ui.YELLOW)
        else:
            self.set_when(text + ("" if race else "　" + tr("出怪的改动进了地图才套上")), ui.MINT)

    def sync(self):
        self.kinds.update()
        self._show_status()
