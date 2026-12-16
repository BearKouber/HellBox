"""
数据页：普通模式改敌人 / 武器 / 战备的全局倍数；开发者模式按块编辑。设置写入 data-live.txt，游戏每秒读取；存档和命令拼法见 pages/data_blocks.py。
"""
import copy

from PySide6.QtCore import QRect, Qt
from PySide6.QtWidgets import QGridLayout, QVBoxLayout, QWidget

import ui
from pages import data_blocks as db
from pages import play_modes as pm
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
DEV_ONLY_CATS = {"bindings", "rules"}
PRESERVED_LABELS = {
    "player": "潜兵细改",
    "enemy": "怪物细改",
    "spawn": "出怪细改",
    "weapon": "武器细改",
    "strat_blue": "蓝战备细改",
    "strat_red": "红战备细改",
    "strat_green": "绿战备细改",
    "strat_vehicle": "载具细改",
    "strat_yellow": "黄战备细改",
    "bindings": "自由合体",
    "rules": "ECA 规则",
    "custom_perks": "自定义天赋",
    "weapon_mods": "武器改造",
    "n12_packs": "N12～N15 配怪",
    "world": "世界细改",
    "mechanics": "机制细改",
}


def _small(text, command, kind="plain"):
    return ui.Button(None, text, command, kind=kind, font=ui.f_zh(9, True), padx=9, pady=2, shadow=2)


class KindList(ui.Clickable):

    H = 44

    def __init__(self, page):
        super().__init__()
        from pages import mod_registry as mr
        self.page = page
        self._all_cats = mr.CATEGORIES
        self.cats = list(mr.CATEGORIES)
        self.hover_i = None
        self.setMouseTracking(True)
        self.setFixedHeight(self.H * len(self.cats) + 4)
        self.setMinimumWidth(158)

    def set_dev(self, dev):
        self.cats = list(self._all_cats) if dev else [c for c in self._all_cats if c[0] not in DEV_ONLY_CATS]
        self.hover_i = None
        self.setFixedHeight(self.H * len(self.cats) + 4)
        self.update()

    def _status_text(self, k):
        from pages import mod_registry as mr
        parts = []
        mods_st = mr.mods_summary_by_cat(self.page._active_mods(), cat=k)
        if mods_st:
            parts.append(T("{0}项特性", len(mods_st)))
        if not self.page.dev:
            return " · ".join(parts) if parts else tr("原版"), bool(parts)
        if k == "bindings":
            n_b = len(mr.clean_bindings(self.page.data.get("bindings")))
            if n_b:
                parts.append(T("{0}项合体", n_b))
        elif k == "strat":
            n_st = sum(1 for c in db.STRAT_CATS if self.page.data["live"].get("strat_" + c) is not None)
            if n_st:
                parts.append(T("{0}类细改", n_st))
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
    tab = "工坊"
    needs_core = True

    def build(self):
        self.data = db.load()
        self._migrate_ghost_blocks()
        # 发行版纯工作台草稿：只在内存中编辑与导出分享码，绝不写入 data-live.txt 或直接对游戏生效
        self.draft = {"mods": {}, "drop_strats": [], "preserved": {}, "meta": {}}
        self.editors = {}
        self.editing = None
        self.waiting_since = None
        self.kind = "action"
        self.strat_sub = "blue"
        self.strat_seg = None
        self.dev = None

        self.btn_random_play = _small("随机玩法", self.open_random_gameplay, kind="primary")
        self.btn_export_code = _small("导出分享码", self.export_modifier_code, kind="accent")
        self.btn_import_code = _small("导入分享码", self.import_modifier_code)
        self.head_lay.addWidget(self.btn_random_play, 0, VC)
        self.head_lay.addSpacing(6)
        self.head_lay.addWidget(self.btn_import_code, 0, VC)
        self.head_lay.addSpacing(6)
        self.head_lay.addWidget(self.btn_export_code, 0, VC)

        self.workbench_banner = ui.banner(
            "参数工作台（不直接生效）：此处仅用于查看、配置与微调参数；改完请点右上角「导出分享码 → 加入玩法页」，再前往「玩法 → 修正参数」勾选启用。",
            ui.SKY,
        )
        self.workbench_row = self.view.row(self.workbench_banner)
        self.workbench_row.setVisible(False)

        self.preserved_box = ui.Box(None, fill=ui.YELLOW, border=2, shadow=3, pad=(12, 6, 12, 6), vertical=False)
        self.preserved_box.lay.setSpacing(8)
        self.preserved_lab = ui.text(None, "", bold=True, size=9)
        self.btn_clear_preserved = _small("移除附加段", self._clear_preserved)
        self.preserved_box.lay.addWidget(self.preserved_lab, 1, VC)
        self.preserved_box.lay.addWidget(self.btn_clear_preserved, 0, VC)
        self.preserved_row = self.view.row(self.preserved_box)
        self.preserved_row.setVisible(False)

        self.inherit_banner = ui.banner(tr(pm.INHERIT_TEXT), ui.SKY)
        self.inherit_row = self.view.row(self.inherit_banner)
        self.inherit_row.setVisible(False)

        self.mixed_banner = ui.banner("房间有普通玩家，不支持开启玩法", ui.SALMON)
        self.mixed_row = self.view.row(self.mixed_banner)
        self.mixed_row.setVisible(False)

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

        # ---------------- 开发者模式：12 大分类 + ECA 工坊，右侧带全局搜索 / 特性卡片 / 细改块；发行版：10 大参数工作台（不直接生效、隐藏细改块）
        from pages.feature_cards_widget import FeatureCardList
        from pages.bindings_editor import BindingsEditor
        left = ui.Card(self.view, "WORKSHOP", "12 大玩法工坊", fill=ui.INK)
        self.left_card = left
        self.kinds = KindList(self)
        left.add(self.kinds, top=4)
        self.list_card = ui.Card(self.view, "", "", fill=ui.CARD)

        # 全局搜索 + 只看已修改 + 码长预算条
        self.v_search = ui.Var("")
        self.search_entry = ui.Entry(None, self.v_search, width=22, font=ui.f_zh(9), pad=(6, 3))
        self.search_entry.edit.setPlaceholderText(tr("搜索全部玩法（支持中文/拼音，如 vip / yuyue / shibao / zhujun）"))
        self.search_entry.edit.textChanged.connect(lambda _t: self.refill())
        self.v_only_mod = ui.Var(False)
        self.cb_only_mod = ui.CheckBox(None, "只看已改", self.v_only_mod, command=self.refill, font=ui.f_zh(9, True))
        self.budget_lab = ui.Label("", font=ui.f_zh(8, True), fg=ui.MUTED)
        self.btn_clear_mods = _small("全部清零", self._reset_all_workshop)
        self.list_card.add(ui.line(self.search_entry, 8, self.cb_only_mod, "<>", self.budget_lab, 8, self.btn_clear_mods))

        self.feat_box, self.feat_lay = ui.vbox(spacing=8)
        self.list_card.add(self.feat_box, top=8)
        self.feat_cards = FeatureCardList(
            self.feat_lay, self._mods_state, self._on_mod_changed,
            bindings_getter=self._bindings_state,
            drop_strats_getter=self._drop_strats_state,
            on_pick_drop_strats=self._pick_drop_strats,
        )
        self.bind_ed = BindingsEditor(self.feat_lay, self._bindings_state, self._mods_state, self._on_binding_changed)

        self.list_body, self.list_lay = ui.vbox()
        self.list_card.add(self.list_body, top=8)
        self.dev_row = self.view.row(left, self.list_card, weights=(2, 5))

        self.set_dev(self.app.dev)
        self.app.after(500, self._tick)

    def drop_hidden_settings(self, hidden):
        """app._drop_hidden 调：发行版看不到开发者工坊，把工坊的块/特性/自由合体清回原版；
        「难度」页签已移除时，自动把旧难度页残留的滑条与阵营增强清回原版，避免不可见的幽灵难度持续生效。"""
        from pages import custom_modifiers as cm
        from pages import mod_registry as mr
        self._sync_hard_from_disk()
        dev = bool(self.app.dev) and not hidden
        has_hard_page = any(p.key == "hard" for p in getattr(self.app, "pages", ()))
        has_dev_data = (
            any(v is not None for v in self.data["live"].values())
            or bool(mr.mods_diff(self.data.get("mods")))
            or bool(mr.clean_bindings(self.data.get("bindings")))
            or bool(cm.clean_drop_strats(self.data.get("drop_strats")))
        )
        has_legacy_hard = (not has_hard_page) and (
            bool(db.shown_simple(self.data)) or bool(db.has_kon(self.data))
        )
        clear_dev = (not dev) and has_dev_data
        if not clear_dev and not has_legacy_hard:
            return
        cleared_parts = []
        if clear_dev:
            self.data["live"] = {k: None for k in self.data["live"]}
            self.data["mods"] = {}
            self.data["bindings"] = []
            self.data["drop_strats"] = []
            cleared_parts.append(tr("开发者模式的数据块、特性卡片与自由合体"))
        if has_legacy_hard:
            self.data["simple"] = {k: v for k, v in (self.data.get("simple") or {}).items() if k not in db.HARD_ROWS}
            self.data["kon"] = db.clean_kon(None)
            cleared_parts.append(tr("旧版「难度」页滑条与阵营增强"))
        try:
            db.write_live(self.data)
        except OSError as e:
            self.app.say(T("写不进数据文件：{0}", e), "err")
            return
        room_desc.refresh()
        self.refresh()
        self.app.say(T("这个模式看不到的数据修改已恢复原版：{0}。要用的话在对应模式里重新点。",
                       tr("、").join(cleared_parts)), "info")

    def _is_mixed(self):
        return pm.room_mixed(running=bool(self.app.state.get("running")))

    def _apply_mixed_lock(self, mixed=None):
        # 发行版工坊仅为本地配置草稿、不直接写入游戏，不受房间混房锁定
        if not self.dev:
            mixed = False
        elif mixed is None:
            mixed = self._is_mixed()
        for btn in (self.btn_random_play, self.btn_import_code, self.btn_export_code):
            ui.lock_clickables(btn, mixed)
        ui.lock_clickables(self.edit_bar, mixed, skip=(self.btn_cancel,))
        skip = tuple(w for w in (self.workbench_row, self.preserved_row, self.inherit_row, self.mixed_row, self.kinds, self.cb_only_mod, self.strat_seg) if w is not None)
        ui.lock_clickables(self.view.canvas, mixed, skip=skip)

    def _active_mods(self):
        return self.data.get("mods") if self.dev else self.draft.get("mods")

    def _current_payload(self):
        from pages import custom_modifiers as cm
        from pages import mod_registry as mr
        if self.dev:
            return cm.snapshot_from_data(self.data)
        payload = copy.deepcopy(self.draft.get("preserved") or {})
        m = mr.mods_diff(self.draft.get("mods"))
        if m:
            payload["mods"] = m
        else:
            payload.pop("mods", None)
        ds = cm.clean_drop_strats(self.draft.get("drop_strats"))
        if ds:
            payload["drop_strats"] = ds
        else:
            payload.pop("drop_strats", None)
        return cm.normalize_payload(payload)

    def _sync_preserved_banner(self):
        if self.dev:
            self.preserved_row.setVisible(False)
            return
        pres = self.draft.get("preserved") or {}
        if not pres:
            self.preserved_row.setVisible(False)
            return
        names = [tr(PRESERVED_LABELS.get(k, k)) for k in pres.keys()]
        self.preserved_lab.config(text=T(
            "已原样保留高阶附加段（{0}）：发行版工作台不展开底层块，导出分享码或保存到玩法页时会自动保留。",
            tr("、").join(names),
        ))
        self.preserved_row.setVisible(True)

    def _clear_preserved(self):
        if self.dev or not self.draft.get("preserved"):
            return
        if not self.app.ask("移除当前草稿中保留的高阶附加段吗？（仅保留上方已勾改的参数卡片）"):
            return
        self.draft["preserved"] = {}
        self._sync_preserved_banner()
        self._update_budget()
        self.app.say("已移除高阶附加段。", "info")

    def reset_simple(self):
        if self._is_mixed():
            self.sync()
            return
        hard_page = next((p for p in getattr(self.app, "pages", ()) if p.key == "hard"), None)
        if hard_page is not None and hasattr(hard_page, "reset_all"):
            hard_page.reset_all()
            return
        self._sync_hard_from_disk()
        self.data["simple"] = {k: v for k, v in self.data["simple"].items() if k not in db.HARD_ROWS}
        self.data["kon"] = db.clean_kon(None)
        self._write(tr("全部恢复原版"))

    def _sync_hard_from_disk(self):
        try:
            disk = db.load()
            self.data["simple"] = disk["simple"]
            self.data["kon"] = disk["kon"]
            self.data["veh"] = disk["veh"]
            self.data["seq"] = max(int(self.data.get("seq") or 0), int(disk.get("seq") or 0))
        except Exception:
            pass

    def _mods_state(self):
        from pages import mod_registry as mr
        target = self.data if self.dev else self.draft
        if not isinstance(target.get("mods"), dict):
            target["mods"] = {}
        # 确保返回包含默认值的完整字典并回写
        st = mr.clean_mods(target["mods"])
        target["mods"] = st
        return st

    def _on_mod_changed(self, what, rebuild=False):
        from pages import mod_registry as mr
        if not self.dev:
            self.draft["mods"] = mr.mods_diff(self.draft.get("mods"))
            if rebuild:
                self.refill()
            else:
                self._update_budget()
                self.kinds.update()
            return
        if self._is_mixed():
            self.sync()
            return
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
        raw_bs = self.data["bindings"]
        if any(isinstance(b, dict) and mr.is_bind_combo_forbidden(b.get("target"), b.get("effect")) for b in raw_bs):
            self.data["mods"], bs, _notes = mr.fold_all_players_bindings(self.data.get("mods"), raw_bs)
        else:
            bs = mr.clean_bindings(raw_bs)
        self.data["bindings"] = bs
        return bs

    def _on_binding_changed(self, what, rebuild=False):
        if self._is_mixed():
            self.sync()
            return
        from pages import mod_registry as mr
        self.data["mods"], self.data["bindings"], _notes = mr.fold_all_players_bindings(
            self.data.get("mods"), self.data.get("bindings")
        )
        self._write(what)
        if rebuild:
            self.refill()
        else:
            self._update_budget()
            self.kinds.update()

    def _drop_strats_state(self):
        from pages import custom_modifiers as cm
        target = self.data if self.dev else self.draft
        cur = cm.clean_drop_strats(target.get("drop_strats"))
        target["drop_strats"] = cur
        return cur

    def _pick_drop_strats(self, cid=None):
        if self.dev and self._is_mixed():
            self.sync()
            return False
        from pages import custom_modifiers as cm
        from pages import mod_registry as mr
        from pages.modifier_dialogs import DropStratPickerDialog
        dlg = DropStratPickerDialog(self.app, self._drop_strats_state(), restrict_unlocked=False)
        if not dlg.exec() or dlg.result_strats is None:
            return False
        target = self.data if self.dev else self.draft
        target["drop_strats"] = list(dlg.result_strats)
        st = mr.clean_mods(target.get("mods"))
        st["drop_on"] = True
        st["drop_pool"] = "custom"
        target["mods"] = mr.mods_diff(st)
        if self.dev:
            self._write(T("已更新超级地球支援自选战备（{0}）", cm.drop_strats_summary(target["drop_strats"])))
        else:
            self.app.say(T("工作台已更新超级地球支援自选战备（{0}）", cm.drop_strats_summary(target["drop_strats"])), "ok")
        self.refill()
        return True

    def _reset_all_workshop(self):
        if not self.dev:
            from pages import custom_modifiers as cm
            from pages import mod_registry as mr
            has_any = (
                bool(mr.mods_diff(self.draft.get("mods")))
                or bool(cm.clean_drop_strats(self.draft.get("drop_strats")))
                or bool(self.draft.get("preserved"))
            )
            if not has_any:
                self.app.say("工作台当前已经全是原版了。", "info")
                return
            if not self.app.ask("清空工作台里当前编辑的所有参数与附加段吗？（不会影响玩法页已保存的卡片）"):
                return
            self.draft = {"mods": {}, "drop_strats": [], "preserved": {}, "meta": {}}
            self._sync_preserved_banner()
            self.refresh()
            self.app.say("工作台草稿已全部清零。", "ok")
            return
        if self._is_mixed():
            self.sync()
            return
        from pages import custom_modifiers as cm
        from pages import mod_registry as mr
        has_any = (
            bool(mr.mods_diff(self.data.get("mods")))
            or bool(mr.clean_bindings(self.data.get("bindings")))
            or bool(cm.clean_drop_strats(self.data.get("drop_strats")))
            or any(v is not None for v in self.data["live"].values())
        )
        if not has_any:
            self.app.say("当前已经全是原版了。", "info")
            return
        if not self.app.ask("把工坊里所有已开启的特性卡片、自由合体词条与在用数据块全部恢复原版吗？（存好的块不会删）"):
            return
        self.data["mods"] = {}
        self.data["bindings"] = []
        self.data["drop_strats"] = []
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
        payload = self._current_payload()
        if cm.payload_empty(payload):
            self.budget_lab.config(text="当前：全原版", fg=ui.MUTED)
        else:
            s = cm.encode_code(payload, None, fmt="short", include_meta=False)
            d_st, c_st = mr.calc_rating(payload)
            self.budget_lab.config(text=T("分享码 {0} 位 · 难度 {1}/5 · 混乱 {2}/5", len(s), d_st, c_st), fg=ui.GOOD)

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
        self.strat_seg = None
        ui.clear_layout(self.list_lay)
        cat = self.kind
        q = (self.v_search.get() or "").strip()
        only_mod = bool(self.v_only_mod.get())
        self._update_budget()

        title = T("搜索结果：{0}", q) if q else (f"{tr(mr.CAT_NAME.get(cat, cat))} — {tr(mr.CAT_DESC.get(cat, ''))}")
        self.list_card.title_lab.config(text=title)

        # 1. 上半区：自由合体矩阵 或 三层折叠特性卡片（支持跨分类搜索与只看已改）
        if cat == "bindings" and not q and not only_mod:
            self.feat_box.setVisible(True)
            self.bind_ed.render()
            if self._is_mixed():
                self._apply_mixed_lock(True)
            return
        if cat != "rules" or q or only_mod:
            self.feat_box.setVisible(True)
            self.feat_cards.render(cat=None if (q or only_mod) else cat, query=q, only_modified=only_mod)
        else:
            self.feat_box.setVisible(False)
            ui.clear_layout(self.feat_lay)

        if q or only_mod:
            if self.dev and self._is_mixed():
                self._apply_mixed_lock(True)
            return

        # 发行版工坊仅提供参数化卡片配置，隐藏开发者版各分类底部的「新建一块」细改块区
        if not self.dev:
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
            self.strat_seg = seg
            self.list_lay.addWidget(ui.line(ui.Label("战备细改表", font=ui.f_zh(10, True)), 10, seg))
            block_kind = "strat_" + self.strat_sub

        if not block_kind or block_kind not in self.data["blocks"]:
            if self._is_mixed():
                self._apply_mixed_lock(True)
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
        head_lab = tr("ECA 脚本块：") if k == "rules" else T("{0} 精细块：", tr(db.TYPE_NAME[k]))
        tl.addWidget(ui.Label(head_lab, font=ui.f_zh(10, True)), 0, VC)
        tl.addWidget(ui.Label(cells[live]["name"] if live is not None else tr("原版"), font=ui.f_zh(10, True),
                              fg=ui.GOOD if live is not None else ui.MUTED), 0, VC)
        tl.addStretch(1)
        if live is not None:
            tl.addWidget(_small("恢复原版", lambda bk=k: self.put(bk, None)), 0, VC)
        self.list_lay.addWidget(top)
        filled = [(i, c) for i, c in enumerate(cells) if c]
        if not filled:
            hint = ("还没有 ECA 脚本块：点下面「新建脚本块」打开完整脚本工坊（内置 20 套官方预设一键载入）。"
                    if k == "rules" else
                    "这一类还没有精细数值块。点「新建一块」可细改单个单位/武器/战备参数。")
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
        nb = _small("新建脚本块" if k == "rules" else "新建一块", lambda bk=k: self.open_editor(bk, None), kind="primary" if k == "rules" else "plain")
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
        if self._is_mixed():
            self._apply_mixed_lock(True)

    def _sync_mode(self):
        dev = bool(self.dev)
        if self.editing and not dev:
            self.close_editor(ask=False)
        if not dev and self.kind in DEV_ONLY_CATS:
            self.kind = "action"
        self.kinds.set_dev(dev)
        self.left_card.title_lab.config(text=tr("12 大玩法工坊") if dev else tr("10 大参数工坊"))
        self.workbench_row.setVisible(not dev)
        self._sync_preserved_banner()
        self.btn_random_play.setVisible(True)
        self.btn_export_code.setVisible(True)
        self.btn_import_code.setVisible(True)
        self.dev_row.setVisible(not self.editing)
        if not self.editing:
            self.refill()
        self._show_status()

    def set_dev(self, on):
        on = bool(on)
        if on == self.dev:
            return
        self.dev = on
        self._sync_mode()

    def put(self, kind, idx):
        if self._is_mixed():
            self.sync()
            return
        if kind not in db.READY or kind not in db.OPEN_KINDS or self.data["live"].get(kind) == idx:
            return
        self.data["live"][kind] = idx
        self._write(T("{0}：{1}", tr(db.TYPE_NAME[kind]),
                      self.data["blocks"][kind][idx]["name"] if idx is not None else tr("回到原版")))

    def _write(self, what):
        self._sync_hard_from_disk()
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
        if not self.editing:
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
                self.editors[kind] = MechanicsEditor(
                    self.app, self.view,
                    drop_strats_getter=self._drop_strats_state,
                    on_pick_drop_strats=self._pick_drop_strats,
                )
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
        if self.dev and self._is_mixed():
            self.sync()
            return
        from pages.modifier_dialogs import RandomGameplayDialog
        dlg = RandomGameplayDialog(self.app, mode="data")
        if not dlg.exec() or not getattr(dlg, "result_data", None):
            return
        meta, payload = dlg.result_data
        self._load_payload_into_workshop(meta, payload)

    def load_card_into_workshop(self, meta, payload):
        """从「玩法 → 修正参数」等处把一张卡片载入工坊查看细节与微调。"""
        if self.editing and not self.close_editor(ask=True):
            return
        if self.dev and self._is_mixed():
            self.sync()
            return
        self._load_payload_into_workshop(meta or {}, payload or {})

    def _load_payload_into_workshop(self, meta, payload):
        from pages import custom_modifiers as cm
        from pages import mod_registry as mr
        payload = cm.migrate_legacy_to_mods(payload)
        base_name = (meta.get("name") or "").strip() or cm.auto_name(payload)
        if not self.dev:
            norm = cm.normalize_payload(payload)
            mods_d = mr.mods_diff(norm.get("mods")) if "mods" in norm else {}
            drop_s = cm.clean_drop_strats(norm.get("drop_strats")) if "drop_strats" in norm else []
            preserved = {
                k: copy.deepcopy(v)
                for k, v in norm.items()
                if k not in ("mods", "drop_strats")
            }
            self.draft = {
                "mods": mods_d,
                "drop_strats": drop_s,
                "preserved": preserved,
                "meta": {
                    "name": base_name,
                    "desc": (meta.get("desc") or "").strip(),
                    "color_idx": int(meta.get("color_idx") or 0),
                },
            }
            self._sync_preserved_banner()
            loaded = []
            if mods_d:
                loaded.append(T("参数({0}项)", len(mods_d)))
            if drop_s:
                loaded.append(T("支援自选战备({0}个)", len(drop_s)))
            if preserved:
                loaded.append(T("保留高阶段({0}类)", len(preserved)))
            if mods_d:
                self.v_only_mod.set(True)
            else:
                self.v_only_mod.set(False)
            self.refresh()
            if loaded:
                self.app.say(T("已载入工作台「{0}」：{1}（未直接生效，改完请导出或保存到玩法页）", base_name, tr("、").join(loaded)), "ok")
            else:
                self.app.say("这份分享码里没有可载入的改动。", "warn")
            return
        loaded = []
        # 载入整套新玩法前清空所有旧激活块，防止旧模式块残留叠加
        for k in self.data["live"]:
            self.data["live"][k] = None
        # 清空旧特性卡片并载入新特性
        if "mods" in payload:
            self.data["mods"] = mr.mods_diff(payload["mods"])
            loaded.append(T("特性卡片({0}项)", len(self.data["mods"])))
        else:
            self.data["mods"] = {}
        if "bindings" in payload:
            self.data["bindings"] = mr.clean_bindings(payload["bindings"])
            loaded.append(T("自由合体({0}项)", len(self.data["bindings"])))
        else:
            self.data["bindings"] = []
        if "drop_strats" in payload:
            self.data["drop_strats"] = cm.clean_drop_strats(payload["drop_strats"])
            if self.data["drop_strats"]:
                loaded.append(T("支援自选战备({0}个)", len(self.data["drop_strats"])))
        else:
            self.data["drop_strats"] = []
        first_block_cat = None
        for kind, raw in payload.items():
            if kind in ("mods", "bindings", "world", "mechanics", "drop_strats") or kind not in db.OPEN_KINDS:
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
        if self.dev and self._is_mixed():
            self.sync()
            return
        from pages import custom_modifiers as cm
        from pages import mod_registry as mr
        from pages.modifier_dialogs import ExportModifierDialog
        payload = self._current_payload()
        if cm.payload_empty(payload):
            hint = ("当前没有改动：请先在左侧任一分类开启特性卡片或启用细改块，再点导出。"
                    if self.dev else
                    "工作台当前没有改动：请先在左侧分类调整参数或导入一份分享码，再点导出。")
            self.app.say(hint, "warn")
            return

        def on_add_play(item):
            lib = cm.load_library()
            existed = any(x["id"] == item["id"] for x in lib)
            if not existed and len(lib) >= cm.MAX_ITEMS:
                return (T("最多保存 {0} 条自定义修正参数，请先去玩法页删掉不用的卡片。", cm.MAX_ITEMS), False)
            if not self.dev:
                # 发行版工作台不作为生效区，保存后保持关闭，让玩家到「玩法 → 修正参数」中勾选启用
                item["enabled"] = False
                lib = [x for x in lib if x["id"] != item["id"]]
                lib.append(item)
                cm.save_library(lib)
                play_page = next((p for p in self.app.pages if p.key == "play"), None)
                if play_page is not None and hasattr(play_page, "reload_custom_modifiers"):
                    play_page.reload_custom_modifiers()
                return (T("已加入「玩法 → 修正参数」：{0}（请到「玩法」页勾选启用）", item["name"]), True)
            has_workshop = (
                bool(mr.mods_diff(self.data.get("mods")))
                or bool(mr.clean_bindings(self.data.get("bindings")))
                or bool(cm.clean_drop_strats(self.data.get("drop_strats")))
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
                self.data["drop_strats"] = []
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
                return (T("已加入并开启「{0}」，工坊已恢复原版避免重复叠加。", item["name"]), True)
            return (T("已加入「玩法 → 修正参数」（默认关闭，避免与当前工坊重复叠加）：{0}", item["name"]), True)

        init_meta = None if self.dev else (self.draft.get("meta") or None)
        dlg = ExportModifierDialog(self.app, payload, on_add_to_play=on_add_play, init_meta=init_meta)
        dlg.exec()

    def import_modifier_code(self):
        if self.dev and self._is_mixed():
            self.sync()
            return
        from pages.modifier_dialogs import ImportModifierDialog
        dlg = ImportModifierDialog(self.app, mode="data")
        if not dlg.exec() or not getattr(dlg, "result_data", None):
            return
        meta, payload = dlg.result_data
        self._load_payload_into_workshop(meta, payload)

    def open_editor(self, kind, idx):
        if self._is_mixed():
            self.sync()
            return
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
        self.dev_row.setVisible(True)
        self.refresh()
        self.view.yview_moveto(0)
        return True

    def commit(self):
        if self._is_mixed():
            self.sync()
            return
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
        if self._is_mixed():
            self.sync()
            return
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
            if self.app.state.get("running"):
                self.sync()
            else:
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
        self.sync()

    def _show_status(self):
        if not self.dev:
            self.set_when(tr("工作台模式：仅配置与导出分享码，不直接生效"), ui.SKY)
            return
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
        self.sync_core()
        if not self.dev:
            self.inherit_row.setVisible(False)
            self.mixed_row.setVisible(False)
            self.workbench_row.setVisible(True)
            self._sync_preserved_banner()
            self.kinds.update()
            self._show_status()
            self._apply_mixed_lock(False)
            return
        running = bool(self.app.state.get("running"))
        guest = pm.guest_info(running=running)["guest"]
        inherit = (not guest) and pm.room_inherit(running=running)
        self.inherit_row.setVisible(inherit)
        if inherit:
            self.inherit_banner.lab.config(text=tr(pm.INHERIT_TEXT))
        mixed = self._is_mixed()
        self.mixed_row.setVisible(mixed)
        if mixed:
            self.mixed_banner.lab.config(text=pm.mixed_text(running=running))
        self.kinds.update()
        self._show_status()
        self._apply_mixed_lock(mixed)
