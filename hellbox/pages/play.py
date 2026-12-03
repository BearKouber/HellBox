"""
「玩法」页：训练场的特殊玩法（HellBox 版与真训练场）；模式和规则在 pages/play_modes.py，游戏端是 mod/src/hellbox_play.lua。
"""
import random
import sys

import build
import ui
from pages import host_loadout as hl
from pages import map_picker
from pages import map_thumbs as mt
from pages import play_modes as pm
from pages import profile_feed
from pages import room_desc
from pages.base import Page
from pages.hop_rows import HopRows, numbers
from PySide6.QtCore import QRect, Qt
from PySide6.QtGui import QFontMetrics, QTextLayout, QTextOption
from PySide6.QtWidgets import QGridLayout, QSizePolicy, QVBoxLayout, QWidget

try:
    from i18n import T, tr
except ImportError:
    def tr(s):
        return s

    def T(template, *args, **kw):
        return template.format(*args, **kw)

POLL_MS = 1000
COLS = 4

TAG_TEXT = {"team": "全队（房主定）", "self": "客机也要装", "multi": "需 13 人房", None: "只有试炼场"}


def two_lines(text, font, width):
    lay = QTextLayout(text, font)
    opt = QTextOption()
    opt.setWrapMode(QTextOption.WrapMode.WrapAtWordBoundaryOrAnywhere)
    lay.setTextOption(opt)
    lay.beginLayout()
    starts = []
    while True:
        ln = lay.createLine()
        if not ln.isValid():
            break
        ln.setLineWidth(width)
        starts.append((ln.textStart(), ln.textLength()))
    lay.endLayout()
    if len(starts) <= 2:
        return [text[a:a + n].rstrip() for a, n in starts]
    first = text[starts[0][0]:starts[0][0] + starts[0][1]].rstrip()
    rest = text[starts[1][0]:]
    return [first, QFontMetrics(font).elidedText(rest, Qt.TextElideMode.ElideRight, width)]


class ModeCell(ui.Clickable):

    H = 98

    def __init__(self, key, title, desc, command, hint, big=False, show_desc=True):
        super().__init__(None)
        self.key, self.title, self.desc = key, title, desc
        self.command, self.hint = command, hint
        self.big, self.show_desc = big, show_desc
        self.selected = False
        self.tag = ""
        self.setMinimumWidth(130)
        self.setFixedHeight(self.H)
        self.setSizePolicy(QSizePolicy.Policy.Expanding, QSizePolicy.Policy.Fixed)
        ui.hover_help(self, lambda: self.title, lambda: self.hint(self))

    def set_state(self, selected, enabled, tag):
        if (selected, enabled, tag) != (self.selected, self.enabled, self.tag):
            self.selected, self.tag = selected, tag
            self.set_enabled(enabled)
            self.update()

    def paintEvent(self, _e):
        with ui.painter(self) as p:
            if not self.enabled:
                fill = ui.DISABLED
            elif self.selected:
                fill = ui.MINT_HOVER if self.hovered else ui.MINT
            else:
                fill = ui.PLAIN_HOVER if self.hovered else ui.CARD
            r = ui.paint_box(p, self.width(), self.height(), fill, 2, 3)
            ink = ui.INK if self.enabled else ui.MUTED
            x, w = r.x() + 8, r.width() - 16
            f = ui.f_zh(14 if self.big else 10, True)
            p.setFont(f)
            p.setPen(ui.qc(ink))
            tl = two_lines(tr(self.title), f, w)
            th = QFontMetrics(f).lineSpacing() + 2
            for i, t in enumerate(tl):
                p.drawText(QRect(x, r.y() + 5 + i * th, w, th), Qt.AlignmentFlag.AlignLeft | Qt.AlignmentFlag.AlignVCenter, t)
            if self.show_desc:
                dy = 5 + len(tl) * th + 2
                f = ui.f_zh(8)
                p.setFont(f)
                p.setPen(ui.qc(ui.MUTED if not self.selected else ui.INK))
                lh = QFontMetrics(f).lineSpacing()
                for i, s in enumerate(two_lines(tr(self.desc), f, w)):
                    p.drawText(QRect(x, r.y() + dy + i * lh, w, lh), Qt.AlignmentFlag.AlignLeft | Qt.AlignmentFlag.AlignVCenter, s)
            if self.tag:
                p.setFont(ui.f_zh(8, True))
                p.setPen(ui.qc(ink))
                p.drawText(QRect(x, r.bottom() - 16, r.width() - 14, 14),
                           Qt.AlignmentFlag.AlignRight | Qt.AlignmentFlag.AlignVCenter, tr(self.tag))

    def mouseReleaseEvent(self, e):
        if e.button() == Qt.MouseButton.LeftButton and self.enabled and self.rect().contains(e.position().toPoint()):
            self.command(self.key)


def _card_sep(card):
    if card.n_rows:
        sep = QWidget()
        sep.setFixedHeight(1)
        ui.filled(sep, ui.DISABLED)
        card.blay.addWidget(sep)
    card.n_rows += 1


def grid(cells):
    w = QWidget()
    lay = QGridLayout(w)
    lay.setContentsMargins(0, 0, 0, 0)
    lay.setHorizontalSpacing(10)
    lay.setVerticalSpacing(10)
    for i, c in enumerate(cells):
        lay.addWidget(c, i // COLS, i % COLS)
    for col in range(COLS):
        lay.setColumnStretch(col, 1)
    return w


class PlayPage(Page):
    key = "play"
    tab = "玩法"
    when = "下一关生效 · HellBox 开着才生效，关掉就按原版"
    when_color = ui.YELLOW

    def build(self):
        self.cfg = pm.load()
        self.status = {}
        self.finished = False

        top = ui.Card(self.view, "MODE", "模式", fill=ui.YELLOW)
        self.view_var = ui.Var("custom")
        self.seg_view = ui.Segmented(None, [("custom", "HellBox 版"), ("trial", "试炼场")],
                                     self.view_var, command=self._switch, font=ui.f_zh(10, True), padx=12, pady=4, shadow=3)
        self.custom_sub = ui.Label("", font=ui.f_zh(9), fg=ui.MUTED, wrap=True)
        _card_sep(top)
        r1 = ui.HoverRow("", None)
        r1.lay.addWidget(self.seg_view, 0, Qt.AlignmentFlag.AlignVCenter)
        r1.lay.addStretch(1)
        top.blay.addWidget(r1)
        top.blay.addWidget(self.custom_sub)
        self.custom_sub.setContentsMargins(10, 0, 10, 6)
        self.view_note = top.add(ui.text(top.body, "", muted=True, size=9), top=8)
        self.view.row(top)

        self._build_custom()
        # 2026-11-29 用户定：玩法一直开着；旧设置文件里存的「关」在启动时改写为 1（自检不碰真设置）
        migrated_cfg = self.cfg.pop("_was_off", None)
        migrated_lo = self.lo.pop("_was_off", None)
        if (migrated_cfg or migrated_lo) and "--check-ui" not in sys.argv:
            try:
                pm.save(self.cfg)
                hl.save(self.lo)
            except OSError:
                pass
        self._build_trial()
        self._switch(self.view_var.get())
        room_desc.refresh()
        self.app.after(500, self._tick)

    # ------------------------------------------------------------ HellBox 版
    def _build_custom(self):
        self._build_guest()
        self.c_rows = []
        self.c_cond = [ModeCell("reload_surprise", "换弹惊喜", "每次换弹时枪随机换成另一把", self._pick_c_cond, self._hint_custom)]
        self.c_mod = [ModeCell(k, name, desc, self._pick_c_mod, self._hint_custom) for k, name, desc, _s in pm.CUSTOM_EVENTS
                      if k != "split" or build.camera_enabled()]
        c2 = ui.Card(self.view, "EVENT", "修正参数", fill=ui.SKY)
        c2.add(grid(self.c_cond + self.c_mod))
        self._build_drop(c2)
        self._build_custom_modifiers(c2)
        self.c_env = [ModeCell(k, name, desc, self._pick_env, self._hint_env, big=True, show_desc=True)
                      for k, name, desc, _s in pm.ENVS]
        c3 = ui.Card(self.view, "ENV", "环境", fill=ui.MINT)
        c3.add(grid(self.c_env))
        self.hop = HopRows(self)
        bee = self.hop.steps("drone_light_percent", numbers(10, 100, 10, "%"), needs="drone_light", width=150)
        self.drone_row = self.hop.toggle(c3, "drone_light", "无人机探照灯",
                                         "呼叫无人机时，玩家头顶增加探照灯，照亮周围一圈。",
                                         extras=(bee,))
        beacon = self.hop.steps("beacon_light_percent", numbers(10, 100, 10, "%"), needs="beacon_light", width=150)
        self.beacon_row = self.hop.toggle(c3, "beacon_light", "战备信标更亮",
                                         "战备信标发的光更亮、照得更远；信标用完后几秒内慢慢暗回原样。",
                                         extras=(beacon,))
        veh = self.hop.steps("vehicle_light_percent", numbers(10, 100, 10, "%"), needs="vehicle_light", width=150)
        self.vehicle_row = self.hop.toggle(c3, "vehicle_light", "载具车灯",
                                          "鬼城中驾驶装甲车、坦克、摩托车等载具时自动亮起车头大灯（机甲自带车灯不变）；仅本地渲染，无 HellBox 的队友照常同玩。",
                                          extras=(veh,))
        self._sync_env_rows()
        self.c_rows += [c3, c2, self._build_loadout()]
        self.c_rows = [self.view.row(c) for c in self.c_rows]

    # ------------------------------------------------------------ 自定义修正参数（V1.20.0）
    def _build_custom_modifiers(self, parent):
        from pages import custom_modifiers as cm
        self.cm_items = cm.load_library()
        self.cm_cells = []

        sep = QWidget()
        sep.setFixedHeight(1)
        ui.filled(sep, ui.DISABLED)
        parent.add(sep, top=12)

        seg = dict(font=ui.f_zh(9, True), padx=9, pady=2, shadow=2)
        self.cm_title = ui.Label("自定义修正参数（导入分享码或一键摇出随机玩法）", font=ui.f_zh(9, True), fg=ui.INK)
        self.cm_btn_random = ui.Button(None, "随机玩法", self._cm_random, kind="primary", **seg)
        self.cm_btn_import = ui.Button(None, "导入分享码", self._cm_import, kind="accent", **seg)
        self.cm_btn_share = ui.Button(None, "导出分享码", self._cm_share_selected, **seg)
        self.cm_btn_del = ui.Button(None, "删除选中", self._cm_delete_selected, kind="danger", **seg)
        parent.add(ui.line(self.cm_title, "<>", self.cm_btn_random, 6, self.cm_btn_import, 6, self.cm_btn_share, 6, self.cm_btn_del), top=8)

        self.cm_box, self.cm_lay = ui.vbox(spacing=6)
        parent.add(self.cm_box, top=8)
        self._cm_rebuild()

    def reload_custom_modifiers(self):
        from pages import custom_modifiers as cm
        self.cm_items = cm.load_library()
        self._cm_rebuild()
        self.sync()

    def _cm_rebuild(self):
        from pages import custom_modifiers as cm
        ui.clear_layout(self.cm_lay)
        self.cm_cells = []
        if not self.cm_items:
            self.cm_lay.addWidget(ui.text(
                None, "还没有导入自定义修正参数。点击右上角「导入分享码」粘贴分享码即可直接游玩。",
                muted=True, size=9))
            self._cm_sync_btns()
            return
        for it in self.cm_items:
            cell = ModeCell(it["id"], it["name"], it["desc"], self._cm_toggle, self._cm_hint)
            self.cm_cells.append(cell)
        self.cm_lay.addWidget(grid(self.cm_cells))
        self._cm_sync_btns()

    def _cm_sync_btns(self):
        has_sel = any(it.get("enabled") for it in getattr(self, "cm_items", ()))
        if hasattr(self, "cm_btn_share"):
            self.cm_btn_share.set_enabled(has_sel)
        if hasattr(self, "cm_btn_del"):
            self.cm_btn_del.set_enabled(has_sel)

    def _cm_hint(self, cell):
        from pages import custom_modifiers as cm
        it = next((x for x in self.cm_items if x["id"] == cell.key), None)
        if not it:
            return ""
        lines = cm.describe_modifier(it["payload"])
        sep = tr("；")
        return sep.join(lines[:4]) + (T("（共 {0} 项）", len(lines)) if len(lines) > 4 else "")

    def _sync_cmod_live(self):
        from pages import data_blocks as db
        if "--check-ui" in sys.argv:
            return
        synced = db.sync_live_from_disk()
        data_page = next((p for p in getattr(self.app, "pages", ()) if getattr(p, "key", None) == "data"), None)
        if data_page is not None and isinstance(getattr(data_page, "data", None), dict):
            data_page.data["seq"] = synced["seq"]

    def _cm_toggle(self, item_id):
        from pages import custom_modifiers as cm
        it = next((x for x in self.cm_items if x["id"] == item_id), None)
        if not it:
            return
        it["enabled"] = not bool(it.get("enabled"))
        try:
            cm.save_library(self.cm_items)
            self._sync_cmod_live()
        except OSError as e:
            self.app.say(T("保存自定义修正参数失败：{0}", e), "err")
            return
        self._cm_sync_btns()
        self.sync()
        state = tr("已开启") if it["enabled"] else tr("已关闭")
        self.app.say(T("自定义修正参数「{0}」{1}。", it["name"], state), "ok")

    def _cm_random(self):
        from pages import custom_modifiers as cm
        from pages.modifier_dialogs import RandomGameplayDialog
        dlg = RandomGameplayDialog(self.app, mode="play")
        if not dlg.exec() or not getattr(dlg, "result_item", None):
            return
        item = dlg.result_item
        existed = any(x["id"] == item["id"] for x in self.cm_items)
        if not existed and len(self.cm_items) >= cm.MAX_ITEMS:
            self.app.say(T("最多保存 {0} 条自定义修正参数，请先删掉不用的卡片再导入。", cm.MAX_ITEMS), "warn")
            return
        self.cm_items = [x for x in self.cm_items if x["id"] != item["id"]]
        self.cm_items.append(item)
        try:
            cm.save_library(self.cm_items)
            self._sync_cmod_live()
        except OSError as e:
            self.app.say(T("保存随机玩法失败：{0}", e), "err")
            return
        self._cm_rebuild()
        self.sync()
        self.app.say(T("已摇出并开启随机玩法「{0}」！", item["name"]), "ok")

    def _cm_import(self):
        from pages import custom_modifiers as cm
        from pages.modifier_dialogs import ImportModifierDialog
        dlg = ImportModifierDialog(self.app, mode="play")
        if not dlg.exec() or not getattr(dlg, "result_item", None):
            return
        item = dlg.result_item
        existed = any(x["id"] == item["id"] for x in self.cm_items)
        if not existed and len(self.cm_items) >= cm.MAX_ITEMS:
            self.app.say(T("最多保存 {0} 条自定义修正参数，请先删掉不用的卡片再导入。", cm.MAX_ITEMS), "warn")
            return
        self.cm_items = [x for x in self.cm_items if x["id"] != item["id"]]
        self.cm_items.append(item)
        try:
            cm.save_library(self.cm_items)
            self._sync_cmod_live()
        except OSError as e:
            self.app.say(T("导入保存失败：{0}", e), "err")
            return
        self._cm_rebuild()
        self.sync()
        self.app.say(T("已导入并开启自定义修正参数「{0}」。", item["name"]), "ok")

    def _cm_share_selected(self):
        from pages import custom_modifiers as cm
        from pages.modifier_dialogs import ExportModifierDialog
        active = [x for x in self.cm_items if x.get("enabled")]
        if not active:
            self.app.say("请先点亮一张自定义修正参数卡片。", "info")
            return
        merged = cm.merge_payloads([x["payload"] for x in active])
        init_meta = {"name": active[0]["name"], "desc": active[0]["desc"], "color_idx": active[0].get("color_idx", 0)} if len(active) == 1 else {
            "name": "组合修正参数", "desc": "", "color_idx": 0
        }
        ExportModifierDialog(self.app, merged, on_add_to_play=None, init_meta=init_meta).exec()

    def _cm_delete_selected(self):
        from pages import custom_modifiers as cm
        active = [x for x in self.cm_items if x.get("enabled")]
        if not active:
            return
        names = "、".join(x["name"] for x in active)
        if not self.app.ask(T("删掉选中的自定义修正参数（{0}）？", names)):
            return
        ids = {x["id"] for x in active}
        self.cm_items = [x for x in self.cm_items if x["id"] not in ids]
        try:
            cm.save_library(self.cm_items)
            self._sync_cmod_live()
        except OSError as e:
            self.app.say(T("删除失败：{0}", e), "err")
            return
        self._cm_rebuild()
        self.sync()
        self.app.say(T("已删掉：{0}。", names), "ok")

    # ------------------------------------------------------------ 在别人房间里
    def _build_guest(self):
        card = ui.Card(self.view, "GUEST", "你在别人房间里", fill=ui.YELLOW)
        self.guest_lab = card.add(ui.text(card.body, "", size=10, bold=True))
        self.guest_note = card.add(ui.text(card.body, "", muted=True, size=9), top=4)
        self.guest_row = self.view.row(card)
        self.guest_row.setVisible(False)

    def _is_guest(self):
        return bool(self.app.state.get("running")) and self.status.get("role") == "guest"

    def _host_items(self):
        st = self.status
        state = st.get("host_state") or "err"
        items = []
        if state == "ok":
            h = pm.parse_host(st.get("host"))
            if h and h["custom"]:
                if h["cond"]:
                    items.append(tr(pm.NAMES[h["cond"]]))
                items += [tr(pm.NAMES[e]) for e in h["events"]]
                if h["env"]:
                    items.append(tr(next(n for k, n, _d, _s in pm.ENVS if k == h["env"])))
        rule = (hl.read_status().get("host_rule") or "").strip()
        if rule.startswith("1|"):
            fx, rd = hl.counts(rule.split("|")[1:])
            if fx or rd:
                items.append(T("武装配置（固定 {0} 格、随机 {1} 格）", fx, rd))
        return items, state

    def _guest_text(self):
        items, state = self._host_items()
        if state == "none":
            first = tr("房主没装 HellBox。")
        elif state == "err":
            first = tr("读不到房主的房间数据。")
        elif items:
            first = T("房主开了：{0}", tr("、").join(items))
            if state == "old":
                first += tr("（房主的 HellBox 是旧版，只有武装配置能跟）")
        else:
            first = tr("房主未开启 HellBox 版玩法。") if state == "ok" else tr("房主的 HellBox 是旧版，只有武装配置能跟，房主没定武装配置。")
        second = tr("你这页 HellBox 版的设置现在不生效。")
        return first, second

    # ------------------------------------------------------------ 随机掉落
    DROP_ALL = {"red": "全部红色", "blue": "全部蓝色", "green": "全部绿色", "yellow": "全部黄色"}
    DROP_GROUP = {"red": "红色 · 进攻", "blue": "蓝色 · 补给（含载具）", "green": "绿色 · 防御", "yellow": "黄色 · 特殊"}

    def _build_drop(self, parent):
        self.drop_pool = pm.drop_pool()
        self.drop_open = "drop" in self._events()
        self.drop_sum = ui.Label("", font=ui.f_zh(9, True), fg=ui.MUTED, wrap=True)
        self.drop_btn = ui.Button(None, "展开", self._drop_fold, font=ui.f_zh(9, True), padx=9, pady=2, shadow=2)
        head, hl = ui.hbox(spacing=10)
        hl.addWidget(self.drop_sum, 1, Qt.AlignmentFlag.AlignVCenter)
        hl.addWidget(self.drop_btn, 0, Qt.AlignmentFlag.AlignVCenter)
        parent.add(head, top=12)
        box = QWidget()
        bl = QVBoxLayout(box)
        bl.setContentsMargins(0, 0, 0, 0)
        bl.setSpacing(0)
        self.drop_box = box
        seg = dict(font=ui.f_zh(9, True), padx=8, pady=2, shadow=2)
        btns = []
        for color, _n, _t in pm.DROP_COLORS:
            btns += [ui.Button(None, self.DROP_ALL[color], lambda c=color: self._drop_all(c), **seg), 6]
        btns.append(ui.Button(None, "全不选", self._drop_none, **seg))
        self.drop_count = ui.Label("", font=ui.f_zh(9), fg=ui.MUTED)
        row = ui.HoverRow("一键全选")
        lab = ui.Label("一键全选", font=ui.f_zh(11, True))
        row.lay.addWidget(lab, 0, Qt.AlignmentFlag.AlignVCenter)
        row.lay.addStretch(1)
        for c in btns:
            if isinstance(c, int):
                row.lay.addSpacing(c)
            else:
                row.lay.addWidget(c, 0, Qt.AlignmentFlag.AlignVCenter)
        bl.addWidget(row)
        try:
            from i18n import is_en
            en = is_en()
        except ImportError:
            en = False
        self.drop_vars = {}
        self.drop_cbs = {}
        self.drop_unlocked = pm.read_unlocks()
        chosen = set(pm.split_list(self.cfg.get("drop")))
        for color, rows in self.drop_pool:
            lb = ui.Label(self.DROP_GROUP[color], font=ui.f_zh(9, True), fg=ui.MUTED)
            bl.addSpacing(10)
            bl.addWidget(lb)
            w = QWidget()
            lay = QGridLayout(w)
            lay.setContentsMargins(0, 4, 0, 0)
            lay.setHorizontalSpacing(14)
            lay.setVerticalSpacing(6)
            for i, (key, zh, en_name, _veh) in enumerate(rows):
                name = en_name if en else zh
                v = ui.Var(key in chosen and key not in pm.DROP_BAN)
                cb = ui.CheckBox(None, name, v, command=lambda k=key: self._drop_toggle(k), font=ui.f_zh(9, True))
                if key in pm.DROP_BAN:
                    cb.set_enabled(False)
                else:
                    cb.set_enabled(not self._drop_locked(key))
                self.drop_vars[key] = v
                self.drop_cbs[key] = cb
                lay.addWidget(cb, i // 3, i % 3, alignment=ui.Qt.AlignmentFlag.AlignLeft)
            for col in range(3):
                lay.setColumnStretch(col, 1)
            bl.addWidget(w)
        parent.add(box, top=8)
        self._drop_show()

    def _drop_fold(self):
        self.drop_open = not self.drop_open
        self._drop_show()

    def _drop_show(self):
        self.drop_box.setVisible(self.drop_open)
        self.drop_btn.set_text("收起" if self.drop_open else "展开")

    def _drop_locked(self, key):
        return self.drop_unlocked is not None and key not in self.drop_unlocked

    def _drop_refresh_unlocks(self):
        now = pm.read_unlocks()
        if now == self.drop_unlocked:
            return
        self.drop_unlocked = now
        for key, cb in self.drop_cbs.items():
            if key not in pm.DROP_BAN:
                cb.set_enabled(not self._drop_locked(key))
        if getattr(self, "lo_drops", None):
            self._lo_fill()

    def _drop_summary(self):
        picked = set(self._drop_keys())
        keys = {k for k in picked if not self._drop_locked(k)}
        dead = len(picked) - len(keys)
        tail = T("；{0} 个没解锁，不生效", dead) if dead else ""
        if not keys:
            return T("超级地球支援战备：已选 {0} 个", 0) + tail
        parts = []
        for color, rows in self.drop_pool:
            ok = [r[0] for r in rows if r[0] not in pm.DROP_BAN and not self._drop_locked(r[0])]
            n = sum(1 for k in ok if k in keys)
            if n:
                parts.append(T("{0}{1}个", tr(dict((c, nm) for c, nm, _t in pm.DROP_COLORS)[color]), n))
        return T("超级地球支援战备：已选 {0} 个（{1}）", len(keys), tr("、").join(parts)) + tail

    def _drop_keys(self):
        return [k for k in pm.split_list(self.cfg.get("drop")) if k not in pm.DROP_BAN]

    def _drop_set(self, keys, msg=None):
        self.cfg["drop"] = ",".join(dict.fromkeys(keys))
        self._save(msg)

    def _drop_toggle(self, key):
        keys = self._drop_keys()
        if self.drop_vars[key].get():
            keys.append(key)
        else:
            keys = [k for k in keys if k != key]
        self._drop_set(keys)

    def _drop_all(self, color):
        add = [r[0] for c, rows in self.drop_pool if c == color for r in rows
               if r[0] not in pm.DROP_BAN and not self._drop_locked(r[0])]
        self._drop_set(self._drop_keys() + add, T("{0}的战略配备都勾上了。", tr(dict((c, n) for c, n, _t in pm.DROP_COLORS)[color])))

    def _drop_none(self):
        self._drop_set([], tr("随机掉落的战略配备都取消了。"))

    def _pick_c_cond(self, _key):
        on = self.cfg.get("cond") != "reload_surprise"
        self.cfg["cond"] = "reload_surprise" if on else ""
        self._save("换弹惊喜已" + ("打开" if on else "关闭") + "。")

    # ------------------------------------------------------------ 配装块
    LO_NAMES = (
        ("perk", "天赋"), ("primary", "主武器"),
        ("sidearm", "副武器"), ("grenade", "手雷"),
        ("s5", "战略配备 1"), ("s6", "战略配备 2"), ("s7", "战略配备 3"), ("s8", "战略配备 4"),
    )
    LO_MODES = [("fixed", "固定"), ("free", "自由"), ("random", "随机")]

    def _build_loadout(self):
        self.lo = hl.load()
        self.lo_items = hl.load_items()
        self.lo_last = {}
        self.lo_feed_n = 0
        self.lo_reading = False
        card = ui.Card(self.view, "LOADOUT", "武装配置", fill=ui.TAN)
        self.lo_sub = ui.Label("", font=ui.f_zh(9), fg=ui.MUTED)
        card.row("状态", sub=self.lo_sub, help="一直开着；六格都是「自由」时等于不限制。")
        seg = dict(font=ui.f_zh(9, True), padx=9, pady=2, shadow=2)
        self.lo_mode_vars, self.lo_segs, self.lo_vars, self.lo_drops, self.lo_rows = {}, {}, {}, {}, {}
        tip = ("固定 = 队友这一格只能用你定的，下拉框里只显示你已解锁的；自由 = 队友照自己的选；"
               "随机 = 游戏自己的随机武装配置办法，选装备界面显示 ???。")
        extra = {"primary": "副武器游戏里不能选。",
                 "s5": "前四个（增援、补给…）游戏固定带，这里是后面四格。战略配备可以重复。"}
        for slot, name in self.LO_NAMES:
            mv = ui.Var(hl.mode_of(self.lo[slot]))
            sg = ui.Segmented(None, self.LO_MODES, mv, command=lambda val, s=slot: self._lo_mode(s, val),
                              font=ui.f_zh(9, True), padx=7, pady=2, shadow=2)
            v = ui.Var("")
            d = ui.Dropdown(None, [("", "—")], v, command=lambda val, s=slot: self._lo_pick(s, val), width=11,
                            font=ui.f_zh(9, True), shadow=2)
            self.lo_mode_vars[slot], self.lo_segs[slot], self.lo_vars[slot], self.lo_drops[slot] = mv, sg, v, d
            self.lo_rows[slot] = card.row(name, sg, 8, d)
        self.lo_copy = ui.Button(None, "抄我现在这套", self._lo_copy, kind="accent", **seg)
        self.lo_clear = ui.Button(None, "全部自由", self._lo_clear, **seg)
        self.lo_rand = ui.Button(None, "全部随机", self._lo_all_random, **seg)
        card.row("快速设置", self.lo_copy, 8, self.lo_clear, 8, self.lo_rand)
        if self._lo_sanitize_for_mode() and "--check-ui" not in sys.argv:
            try:
                hl.save(self.lo)
            except OSError:
                pass
        self._sync_lo_rows()
        self._lo_fill()
        return card

    def _is_better_lo(self):
        return "better_loadout" in self._events()

    def _lo_active_slots(self):
        return hl.SLOTS if self._is_better_lo() else hl.BASE_SLOTS

    def _sync_lo_rows(self):
        if not getattr(self, "lo_rows", None):
            return
        better = self._is_better_lo()
        for slot in ("sidearm", "grenade"):
            row = self.lo_rows.get(slot)
            if row is not None:
                row.setVisible(better)
                if row.sep is not None:
                    row.sep.setVisible(better)

    def _lo_sanitize_for_mode(self):
        changed = False
        better = self._is_better_lo()
        if not better:
            for slot in ("sidearm", "grenade"):
                if self.lo.get(slot) or self.lo.get("name." + slot):
                    self.lo[slot] = ""
                    self.lo["name." + slot] = ""
                    changed = True
                self.lo_last.pop(slot, None)
            if self.lo.get("perk") in hl.EXTRA_PERK_KEYS or self.lo.get("perk") == "perk_mysterious":
                self.lo["perk"] = ""
                self.lo["name.perk"] = ""
                changed = True
            if self.lo_last.get("perk") in hl.EXTRA_PERK_KEYS or self.lo_last.get("perk") == "perk_mysterious":
                self.lo_last.pop("perk", None)
        else:
            if self.lo.get("perk") in hl.SPLIT_PERKS:
                self.lo["perk"] = ""
                self.lo["name.perk"] = ""
                changed = True
            if self.lo_last.get("perk") in hl.SPLIT_PERKS:
                self.lo_last.pop("perk", None)
        return changed

    def _lo_options(self, slot):
        opts = list(self.lo_items.get(hl.kind_of(slot)) or [])
        better = self._is_better_lo()
        if slot == "perk" and better:
            opts = [(k, n) for k, n in opts if k not in hl.SPLIT_PERKS]
            opts.extend(self.lo_items.get("extra_perk") or [])
        un = pm.read_unlocks()
        if un is not None:
            opts = [(k, n) for k, n in opts if k in un or k in hl.FREE_ITEMS]
        cur = self.lo[slot] if hl.mode_of(self.lo[slot]) == "fixed" else self.lo_last.get(slot, "")
        if slot == "perk" and not better and (cur in hl.EXTRA_PERK_KEYS or cur == "perk_mysterious"):
            cur = ""
        if cur and all(k != cur for k, _ in opts):
            opts.append((cur, self.lo.get("name." + slot) or cur))
        if hl.mode_of(self.lo[slot]) != "fixed" and not cur:
            opts = [("", "—")] + opts
        return opts

    def _lo_shown(self, slot):
        v = self.lo[slot]
        return v if hl.mode_of(v) == "fixed" else self.lo_last.get(slot, "")

    def _lo_allowed(self, slot):
        un = pm.read_unlocks()
        if un is None:
            return None
        return {k for k, _n in self._lo_options(slot) if not k or k in un or k in hl.FREE_ITEMS}

    def _lo_locked(self):
        un = pm.read_unlocks()
        if un is None:
            return []
        active = set(self._lo_active_slots())
        return [tr(name) for slot, name in self.LO_NAMES
                if slot in active and hl.mode_of(self.lo[slot]) == "fixed"
                and self.lo[slot] not in un and self.lo[slot] not in hl.FREE_ITEMS]

    def _lo_fill(self):
        for slot, _ in self.LO_NAMES:
            self.lo_drops[slot].set_options(self._lo_options(slot), self._lo_allowed(slot))
        self._lo_sync_vars()

    def _lo_sync_vars(self):
        for slot, _ in self.LO_NAMES:
            mode = hl.mode_of(self.lo[slot])
            if self.lo_mode_vars[slot].get() != mode:
                self.lo_mode_vars[slot].set(mode)
            if self.lo_vars[slot].get() != self._lo_shown(slot):
                self.lo_vars[slot].set(self._lo_shown(slot))
            self.lo_drops[slot].set_enabled(mode == "fixed")

    def _lo_name(self, slot, key):
        pool = list(self.lo_items.get(hl.kind_of(slot)) or [])
        if slot == "perk":
            pool.extend(self.lo_items.get("extra_perk") or [])
        return next((n for k, n in pool if k == key), "")

    def _lo_set(self, slot, value):
        self.lo[slot] = value
        self.lo["name." + slot] = self._lo_name(slot, value) if hl.mode_of(value) == "fixed" else ""

    def _lo_save(self, msg=None):
        try:
            hl.save(self.lo)
        except OSError as e:
            self.app.say(T("保存失败：{0}", e), "err")
            return
        if msg:
            self.app.say(msg, "ok")
        self._badge()
        self.sync()

    def _lo_current(self, slot):
        if slot not in hl.BASE_SLOTS:
            return ""
        cur = self.lo_items.get("loadout")
        i = hl.BASE_SLOTS.index(slot)
        return cur[i] if cur and len(cur) > i else ""

    def _lo_mode(self, slot, mode):
        cur = self.lo[slot]
        if mode == hl.mode_of(cur):
            return
        if hl.mode_of(cur) == "fixed":
            self.lo_last[slot] = cur
        if mode == "free":
            value = ""
        elif mode == "random":
            value = hl.RANDOM
        else:
            items = list(self.lo_items.get(hl.kind_of(slot)) or [])
            if slot == "perk" and self._is_better_lo():
                items = [(k, n) for k, n in items if k not in hl.SPLIT_PERKS]
                items.extend(self.lo_items.get("extra_perk") or [])
            un = pm.read_unlocks()
            ok = (lambda k: bool(k)) if un is None else (lambda k: bool(k) and (k in un or k in hl.FREE_ITEMS))
            value = next((k for k in (self.lo_last.get(slot), self._lo_current(slot)) if ok(k)), "") \
                or next((k for k, _n in items if ok(k)), "")
            if not value:
                self.app.say(tr("还没有物品名单，没法固定。"), "err")
                self._lo_sync_vars()
                return
        self._lo_set(slot, value)
        self._lo_fill()
        self._lo_save()

    def _lo_pick(self, slot, value):
        if not value or hl.mode_of(self.lo[slot]) != "fixed":
            self._lo_sync_vars()
            return
        self._lo_set(slot, value)
        self._lo_save()

    def _lo_copy(self):
        cur = self.lo_items.get("loadout")
        if not (self.app.state.get("running") and cur and len(cur) >= 6):
            self.app.say(tr("读不到你现在的武装配置：需要游戏正在运行，位于主菜单或飞船。"), "err")
            return
        for slot, key in zip(hl.BASE_SLOTS, cur):
            self._lo_set(slot, key)
        self._lo_sanitize_for_mode()
        self._lo_fill()
        self._lo_save(tr("已抄下你现在这套武装配置。"))

    def _lo_clear(self):
        self._lo_all("", tr("已全部改成「自由」。"))

    def _lo_all_random(self):
        self._lo_all(hl.RANDOM, tr("已全部改成「随机」。"))

    def _lo_all(self, value, msg):
        for slot in self._lo_active_slots():
            if hl.mode_of(self.lo[slot]) == "fixed":
                self.lo_last[slot] = self.lo[slot]
            self._lo_set(slot, value)
        self._lo_fill()
        self._lo_save(msg)

    def _lo_feed(self):
        if self.lo_reading or not self.app.state.get("running") or self.app.current is not self:
            return
        self.lo_feed_n -= 1
        if self.lo_feed_n > 0:
            return
        self.lo_feed_n = 5
        self.lo_reading = True
        self.app.bg(profile_feed.read, self._lo_got)

    def _lo_got(self, ok, st):
        self.lo_reading = False
        if not ok or not isinstance(st, dict) or not st.get("ok"):
            return
        items = hl.items_from_feed(st)
        if hl.builtin_items():
            self.lo_items["loadout"] = items["loadout"]
        elif items["perk"] and items["primary"] and items["strat"]:
            changed = any(items[k] != self.lo_items.get(k) for k in ("perk", "primary", "strat"))
            self.lo_items = items
            if changed:
                try:
                    hl.save_items(items)
                except OSError:
                    pass
                self._lo_fill()
        else:
            self.lo_items["loadout"] = items["loadout"]

    def _lo_text(self):
        slots = self._lo_active_slots()
        n = hl.locked_count(self.lo, slots)
        st = hl.read_status() if self.app.state.get("running") else {}
        role, rule = st.get("role"), (st.get("rule") or "").strip()
        if role == "guest":
            if st.get("api") not in (None, "", "ok"):
                return T("你在别人的房间里，读不到房主的武装配置规则（{0}），照你自己的武装配置。", st.get("api")), ui.WARN
            if rule.startswith("1|"):
                fx, rd = hl.counts(rule.split("|")[1:])
                return T("你在别人的房间里：房主定了固定 {0} 格、随机 {1} 格，按房主的来（你这里的设置这时不管用）。", fx, rd), ui.WARN
            return tr("你在别人的房间里：房主没定武装配置。"), ui.MUTED
        if not n:
            return tr("已开启，但目前都是「自由」。") if self._is_better_lo() else tr("已开启，但六格都是「自由」。"), ui.MUTED
        locked = self._lo_locked()
        if locked:
            return T("已开启，但这几格固定的是你尚未解锁的，游戏里当「自由」：{0}。换一个已解锁的即可。",
                     tr("、").join(locked)), ui.WARN
        fx, rd = hl.counts(self.lo[k] for k in slots)
        what = T("固定 {0} 格、随机 {1} 格", fx, rd)
        if not self.app.state.get("running"):
            return T("已开启：{0}。启动游戏并当房主后生效。", what), ui.GOOD
        if not st:
            return T("已开启：{0}。正在等待游戏回应。", what), ui.WARN
        return T("已开启：{0}。你当房主时，运行 HellBox 的队友按这套配置。", what), ui.GOOD

    def _boss_allowed(self):
        return bool(build.get_eight_players())

    def _custom_support(self, key):
        if key == "reload_surprise":
            return "self"
        for k, _n, _d, s in pm.CUSTOM_EVENTS:
            if k == key:
                return s
        return None

    def _events(self):
        return [e for e in pm.split_list(self.cfg.get("event")) if e in pm.CUSTOM_KEYS]

    def _conflict(self, key):
        other = pm.CONFLICTS.get(key)
        return other if other and other in self._events() and key not in self._events() else None

    FULL = {
        "drop": "以房主时间为准，隔一阵（打击类 15 秒、别的 20 秒）在某个活着的队友身边 4～10 米落一个战略配备，掉哪些在下面的名单里挑。",
        "emp": "电磁脉冲轮着来：开 15 秒，关 40 秒。",
        "get_ammo_from_hits_double_reload_time": "弹匣容量减半（向上取整），每打中敌人一发，弹匣里补回一发子弹。",
        "marksman": "只有打中弱点才有伤害，打中弱点时伤害翻倍。",
        "super_boots": "自带心肺加速器（体力不消耗），但怪物打你的伤害 +50%。",
        "what_goes_around": "你打到队友：队友照样受伤，同样大小的伤害也会打回你自己身上。",
        "reload_surprise": "每次换弹，手里的枪随机换成另一把。",
        "sidearm_saber": "每次出生把手枪换成试炼场「只有近战」里的那把军刀。",
        "boss_invasion": "在难度 ≥ N12 的普通关卡中，全队每击杀 200 名敌人就会刷出一只对应阵营的 Boss（虫族 / 生化人 / 光能者），并在小地图显示 Boss 图标与血条。",
        "split": "分屏：镜头不再框住全队、只跟着你自己，能走出全队的画面范围，各自去做各自的事。你当房主时，离开主画面的人周围单独刷一份怪，分开几个人就是几倍（测试中，人太多可能卡）。阵亡后镜头停 2 秒，再自动看活着的队友（W / A 上一位，S / D 下一位），增援回来后回到自己。在远处关掉，要先走回队伍画面里才会还原。只支持本机 1 名玩家。来自 CameraCTRL。",
        "better_loadout": "副武器与手雷从天赋剥离为独立槽位（严格检测 DLC），新增装填大师 / 机动车驾驶证 / 静默协议 / 阵地核心 / 拾荒者 / 轨道火力权限六大天赋，并启用全套天赋、武器、载具与战略配备强化重做。",
    }

    def _hint_custom(self, cell):
        full = tr(self.FULL.get(cell.key) or cell.desc)
        other = self._conflict(cell.key)
        if other:
            return full + "\n" + T("不能和「{0}」一起开，请先取消「{0}」。", tr(pm.NAMES.get(other, other)))
        if cell.key == "boss_invasion":
            if not self._boss_allowed():
                return full + "\n" + tr("当前未开启多人：请先到「多人」页打开 13 人房间后再选择。")
            return full + "\n" + tr("已开启多人：你当房主时，进入 ≥N12 关卡后主客机都会自动加载对应阵营 Boss 资源；不支持无 HellBox 玩家。")
        if cell.key == "split":
            return full + "\n" + tr("跟随房主：你当房主，开了就是全队（装了 HellBox 的队友）一起分头行动；你在别人房间里照房主的，自己开不了。")
        if self._custom_support(cell.key) == "team":
            extra = tr("只在虫族、生化人关卡有。") if cell.key == "emp" else ""
            return full + "\n" + tr("你当房主时全队都有；队友无需安装 HellBox。") + extra
        return full + "\n" + tr("只对安装了 HellBox 的玩家有效：你当房主，队友照你的；你在别人房间，照房主的。")

    def _env(self):
        e = self.cfg.get("env") or ""
        return e if e in pm.ENV_KEYS else ""

    def _hint_env(self, cell):
        if cell.key == "ghost_town":
            return tr("只对安装了 HellBox 的玩家有效，房主说了算；没装的人看到正常光照，也能一起玩。下面三盏灯也照房主的设置，你在别人房间里自己选的不算。")
        return ""

    def _pick_env(self, key):
        self.cfg["env"] = key
        self._sync_env_rows()
        self._save(T("环境：{0}。下一关生效。", tr("鬼城" if key == "ghost_town" else "原版")))

    def _sync_env_rows(self):
        ghost = self._env() == "ghost_town"
        for row in (self.drone_row, self.beacon_row, self.vehicle_row):
            row.setVisible(ghost)
            if row.sep is not None:
                row.sep.setVisible(ghost)

    def _pick_c_mod(self, key):
        evs = self._events()
        if key == "boss_invasion" and key not in evs and not self._boss_allowed():
            self.app.say(tr("需要先在「多人」页打开 13 人房间，才能选择「Boss 入侵」。"), "warn")
            self.sync()
            return
        if key in evs:
            evs.remove(key)
        elif not self._conflict(key):
            evs.append(key)
        self.cfg["event"] = ",".join(e for e in pm.CUSTOM_KEYS if e in evs)
        if key == "drop":
            self.drop_open = "drop" in evs
            self._drop_show()
        if key == "better_loadout":
            if self._lo_sanitize_for_mode():
                try:
                    hl.save(self.lo)
                except OSError:
                    pass
            self._sync_lo_rows()
            self._lo_fill()
        self._save()

    # ------------------------------------------------------------ 真训练场
    def _build_trial(self):
        m = ui.Card(self.view, "MAP", "地图", fill=ui.YELLOW)
        self.v_race = ui.Var(self.cfg["race"])
        self.v_tod = ui.Var(self.cfg["tod"])
        self.v_diff = ui.Var(self.cfg["diff"])
        seg = dict(font=ui.f_zh(9, True), padx=9, pady=2, shadow=2)
        self.seg_race = ui.Segmented(None, pm.RACES, self.v_race, command=lambda v: self._set("race", v), **seg)
        self.seg_tod = ui.Segmented(None, pm.TIMES, self.v_tod, command=lambda v: self._set("tod", v), **seg)
        self.seg_diff = ui.Segmented(None, pm.DIFFS, self.v_diff, command=lambda v: self._set("diff", v), **seg)
        m.row("种族", self.seg_race, help="打哪个种族。")
        m.row("时间", self.seg_tod, help="黎明 / 白天 / 黄昏 / 夜晚。")
        m.row("难度", self.seg_diff, help="试炼场只有三档：简单（难度 5）、中等（难度 9）、困难（难度 15）。有的规则在某些难度不能选。")
        self.t_thumb = map_picker.ClickMap(120, self._pick_terrain)
        m.row("地形", self.t_thumb, help="点击地图挑选地形（需游戏正在运行）。")
        self._t_requested = None
        self.t_chal = [ModeCell(k, name, desc, self._pick_t_chal, self._hint_trial)
                       for k, name, desc in pm.CHALLENGES]
        self.t_cond = [ModeCell(k, name, desc, self._pick_t_cond, self._hint_trial) for k, _g, name, desc, _s in pm.CONDITIONS]
        self.t_mod = [ModeCell(k, name, desc, self._pick_t_mod, self._hint_trial) for k, name, desc, _s in pm.MODIFIERS]
        c0 = ui.Card(self.view, "GOAL", "目标", fill=ui.TAN)
        c0.add(grid(self.t_chal))
        c1 = ui.Card(self.view, "RULE", "条件", fill=ui.SALMON)
        c1.add(grid(self.t_cond))
        c2 = ui.Card(self.view, "EVENT", "修正参数", fill=ui.SKY)
        c2.add(grid(self.t_mod))

        go = ui.Card(self.view, "GO", "出发", fill=ui.MINT)
        self.btn_arm = ui.Button(None, "设为下一局", self._arm, kind="primary", font=ui.f_zh(11, True), padx=20, pady=5)
        self.btn_cancel = ui.Button(None, "取消", self._cancel, font=ui.f_zh(10, True), padx=12, pady=4)
        go.add(ui.line(self.btn_arm, 10, self.btn_cancel), align=ui.Qt.AlignmentFlag.AlignLeft)
        self.trial_status = go.add(ui.text(go.body, "", size=10, bold=True), top=10)
        self.t_rows = [self.view.row(c) for c in (m, c0, c1, c2, go)]

    def _hint_trial(self, cell):
        why = self._why_blocked(cell)
        if not why:
            return ""
        item, who = why
        return T("不能开：游戏规定「{0}」不能和「{1}」一起开。", tr(pm.NAMES.get(item, item)), tr(who))

    def _why_blocked(self, cell):
        c = self.cfg
        diff, chal, cond, mod = c["diff"], c["chal"], c["pcond"], c["pmod"]
        if cell in self.t_chal:
            chal = cell.key
        elif cell in self.t_cond:
            cond = cell.key
        else:
            mod = cell.key
        return pm.blocked(diff, chal, cond, mod)

    def _set(self, key, value):
        self.cfg[key] = value
        self._save()

    def _pick_t_chal(self, key):
        self._set("chal", key)

    def _pick_t_cond(self, key):
        self._set("pcond", key)

    def _pick_t_mod(self, key):
        self._set("pmod", key)

    def _trial_key(self, terrain=None):
        c = self.cfg
        t = int(c["terrain"]) // 10000000 if terrain is None else terrain
        return mt.trial_key(c["race"], c["tod"], c["diff"], c["chal"], t)

    def _trial_thumb(self):
        key = self._trial_key()
        if key != self._t_requested:
            self._t_requested = key
            mt.request([key], owner="play")
        self.t_thumb.set_cells(mt.load(key))

    def _pick_terrain(self):
        c = self.cfg
        cands = [self._trial_key(t) for t in range(pm.TERRAINS)]
        names = dict(pm.RACES), dict(pm.TIMES), dict(pm.DIFFS), {k: n for k, n, _d in pm.CHALLENGES}
        title = " · ".join(tr(x) for x in (T("试炼场"), names[0].get(c["race"], ""), names[1].get(c["tod"], ""),
                                           names[2].get(c["diff"], ""), names[3].get(c["chal"], "")) if x)

        def picked(key):
            self._set("terrain", str(cands.index(key) * 10000000))
            self._trial_thumb()

        map_picker.MapPicker(self.view, self._trial_key(), cands, picked,
                             lambda: bool(self.app.state.get("running")), title=title).exec()

    def _arm(self):
        c = self.cfg
        bad = pm.blocked(c["diff"], c["chal"], c["pcond"], c["pmod"])
        if bad:
            item, who = bad
            self.app.warn(T("这个组合游戏不让开：「{0}」不能和「{1}」一起。换一张再设。", tr(pm.NAMES.get(item, item)), tr(who)))
            return
        c["trial"] = pm.new_trial_id()
        self.finished = False
        self._save("已设为下一局：在飞船上当房主照常进出发舱就是这一关。" if self.app.state["running"]
                   else "已设为下一局：开游戏进飞船后自动设好，照常进出发舱就是这一关。")

    def _cancel(self):
        self.cfg["trial"] = ""
        self._save("已取消，下一局照常。")

    def drop_hidden_settings(self, hidden):
        """app._drop_hidden 调：普通模式这页看不到（2026-11-28 用户定），自己选的玩法按原版（总开关一直开着，进别人房间照样跟随房主）：
        把 cond / event / env / trial 清空、武装配置六格清成自由。
        鬼城三盏灯不动（2026-12-02 起跟随房主、只在鬼城亮；自己的鬼城清掉了，灯也就不亮）。
        回开发者模式重新点。"""
        if not hidden:
            return
        what = []
        if self.cfg.get("cond") or self.cfg.get("event") or self.cfg.get("env") or self.cfg.get("trial"):
            self.cfg["cond"] = ""
            self.cfg["event"] = ""
            self.cfg["env"] = ""
            self.cfg["trial"] = ""
            pm.save(self.cfg)
            what.append(tr("HellBox 版玩法 / 训练场"))
        if hl.locked_count(self.lo):
            for slot in hl.SLOTS:
                self.lo[slot] = ""
                self.lo["name." + slot] = ""
            self._lo_fill()
            hl.save(self.lo)
            what.append(tr("武装配置"))
        if not what:
            return
        self._badge()
        self.sync()
        self.app.say(T("普通模式下你自己的玩法按原版（进别人房间照样跟随房主），已清掉：{0}。要用的话打开开发者模式重新设。",
                       tr("、").join(what)), "info")

    # ------------------------------------------------------------ 公共
    def _switch(self, value):
        for r in self.c_rows:
            r.setVisible(value == "custom")
        for r in self.t_rows:
            r.setVisible(value == "trial")
        self.custom_sub.setVisible(value == "custom")
        self.guest_row.setVisible(value == "custom" and self._is_guest())
        self.view_note.config(text=tr(
            "任何关卡都能用；修正参数你当房主全队都有，其余只对安装了 HellBox 的玩家有效，房主说了算。"
            if value == "custom" else
            "开一局真正的试炼场：全队完整生效，队友无需安装 HellBox，外观固定是试炼场。"))
        self.sync()

    def _save(self, msg=None):
        try:
            pm.save(self.cfg)
        except OSError as e:
            self.app.say(T("保存失败：{0}", e), "err")
            return
        if msg:
            self.app.say(msg, "ok")
        self._badge()
        self.sync()

    def _tick(self):
        if self.app.state.get("running"):
            self.status = pm.read_status()
        else:
            self.status = {}
        st = self.status
        if self.cfg["trial"] and st.get("state") == "done" and st.get("trial") == self.cfg["trial"]:
            self.cfg["trial"] = ""
            self.finished = True
            self._save("试炼场这一局打完了，飞船已恢复正常。想再来就再点击「设为下一局」。")
        self._badge()
        room_desc.refresh()
        if self.app.current is self:
            self._lo_feed()
            self.sync()
        self.app.after(POLL_MS, self._tick)

    def _badge(self):
        c, parts = self.cfg, []
        if self._is_guest():
            parts.append(tr("别人房间：玩法照房主"))
        else:
            if c["cond"] or self._events() or self._env():
                parts.append(tr("HellBox 玩法已开启"))
            if any(it.get("enabled") for it in getattr(self, "cm_items", ())):
                parts.append(tr("自定义修正参数已开启"))
            if hl.locked_count(self.lo, self._lo_active_slots()):
                parts.append(tr("武装配置已开启"))
        if c["trial"] and self.status.get("state") != "done":
            parts.append(tr("下一局：试炼场"))
        footer = getattr(self.app, "footer", None)
        if footer is not None and hasattr(footer, "set_badge"):
            footer.set_badge(" · ".join(parts))

    def on_show(self):
        self.sync()

    def sync(self):
        if hasattr(self, "hop"):
            self.hop.sync(self.app.mod_on() and not self.app.busy)
        xf = pm.xp_freeze_on()
        if getattr(self, "_last_xp_freeze", None) != xf:
            self._last_xp_freeze = xf
            if getattr(self, "lo_drops", None):
                self._lo_fill()
        c = self.cfg
        guest = self._is_guest()
        self.guest_row.setVisible(guest and self.view_var.get() == "custom")
        if guest:
            first, second = self._guest_text()
            self.guest_lab.config(text=first)
            self.guest_note.config(text=second)
        evs = self._events()
        boss_ok = self._boss_allowed()
        if not boss_ok and "boss_invasion" in evs:
            evs = [e for e in evs if e != "boss_invasion"]
            c["event"] = ",".join(e for e in pm.CUSTOM_KEYS if e in evs)
            if "--check-ui" not in sys.argv:
                try:
                    pm.save(c)
                except OSError:
                    pass
        if guest:
            sub = tr("在别人房间里：跟随房主的玩法")
        else:
            names = [pm.NAMES[k] for k in [c["cond"], *evs, self._env()] if k in pm.NAMES]
            names += [it["name"] for it in getattr(self, "cm_items", ()) if it.get("enabled")]
            sub = T("当前玩法：{0}", tr("、").join(tr(n) for n in names)) if names else tr("还没选玩法，和原版一样")
            if "emp" in evs:
                sub += tr("（电磁干扰只在虫族、生化人关卡有）")
            if "boss_invasion" in evs:
                sub += tr("（Boss 入侵在难度 ≥ N12 关卡每杀 200 敌人触发）")
            if "drop" in evs and not [k for k in self._drop_keys() if not self._drop_locked(k)]:
                sub += tr("（随机掉落还没勾战略配备）")
            from pages import custom_modifiers as _cm_chk
            cm_active = [it for it in getattr(self, "cm_items", ()) if it.get("enabled")]
            if cm_active:
                cm_m = _cm_chk.merge_payloads([it["payload"] for it in cm_active])
                cm_mods = cm_m.get("mods") or {}
                cm_mech = cm_m.get("mechanics") or {}
                dup_hints = []
                if "emp" in evs and (cm_mods.get("emp_on") or cm_mech.get("emp_on")):
                    dup_hints.append("电磁干扰")
                if "marksman" in evs and (cm_mods.get("marksman_on") or cm_mech.get("marksman_on")):
                    dup_hints.append("精确打击")
                if "drop" in evs and (cm_mods.get("drop_on") or cm_mech.get("drop_on")):
                    dup_hints.append("随机掉落")
                if dup_hints:
                    sub += T("（提示：「{0}」与自定义修正参数同时开启，建议只留一项）", tr("、").join(tr(h) for h in dup_hints))
                if _cm_chk.needs_boss_multi(cm_m) and not boss_ok:
                    sub += tr("（提示：已启用含 Boss 召唤的自定义修正参数，联机需开启多人拓展，单人可直接玩）")
            running = [e for e in pm.split_list(self.status.get("events")) if e in pm.NAMES]
            if running:
                sub += "  " + T("这一关正在跑：{0}", tr("、").join(tr(pm.NAMES[e]) for e in running))
        self.custom_sub.config(text=sub)
        self._sync_lo_rows()
        self._lo_sync_vars()
        lo_text, lo_color = self._lo_text()
        self.lo_sub.config(text=lo_text, fg=lo_color)
        for cell in self.c_cond + self.c_mod:
            s = self._custom_support(cell.key)
            sel = c["cond"] == "reload_surprise" if cell.key == "reload_surprise" else cell.key in evs
            enabled = s is not None and not self._conflict(cell.key)
            tag = TAG_TEXT[s]
            if cell.key == "boss_invasion":
                enabled = enabled and boss_ok
                tag = "需 13 人房"
            cell.set_state(sel and enabled, enabled, tag)
        for cell in self.c_env:
            cell.set_state(cell.key == self._env(), True, TAG_TEXT["self"] if cell.key else "")
        from pages import custom_modifiers as cm
        cm_by_id = {it["id"]: it for it in getattr(self, "cm_items", ())}
        for cell in getattr(self, "cm_cells", ()):
            it = cm_by_id.get(cell.key)
            if it:
                scope = cm.modifier_scope(it["payload"])
                cell.set_state(bool(it.get("enabled")), True, TAG_TEXT.get(scope, "自定义"))
        self._cm_sync_btns()
        self._sync_env_rows()
        self._drop_refresh_unlocks()
        chosen = set(self._drop_keys())
        for key, v in self.drop_vars.items():
            if v.get() != (key in chosen):
                v.set(key in chosen)
        self.drop_count.config(text=T("勾了 {0} 个", sum(1 for k in chosen if not self._drop_locked(k))))
        self.drop_sum.config(text=self._drop_summary())
        for var, key in ((self.v_race, "race"), (self.v_tod, "tod"), (self.v_diff, "diff")):
            if var.get() != c[key]:
                var.set(c[key])
        self._trial_thumb()
        for cells, key in ((self.t_chal, "chal"), (self.t_cond, "pcond"), (self.t_mod, "pmod")):
            for cell in cells:
                cell.set_state(cell.key == c[key], self._why_blocked(cell) is None or cell.key == c[key], "")
        bad = pm.blocked(c["diff"], c["chal"], c["pcond"], c["pmod"])
        text, color = self._trial_text(bad)
        self.trial_status.config(text=text, fg=color)
        self.btn_cancel.set_enabled(bool(c["trial"]))

    def _trial_text(self, bad):
        c, st = self.cfg, self.status
        if bad:
            item, who = bad
            return T("这个组合游戏不让开：「{0}」不能和「{1}」一起。", tr(pm.NAMES.get(item, item)), tr(who)), ui.BAD
        if not c["trial"]:
            if self.finished:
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
