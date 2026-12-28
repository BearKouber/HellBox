"""
「玩法」页：修正参数卡片（官方内置卡 + 导入的自定义卡）与武装配置；客机在别人房间里显示房主设置的只读视图。
"""
import sys

import build
import ui
from pages import host_loadout as hl
from pages import play_modes as pm
from pages import profile_feed
from pages import room_desc
from pages.base import Page
from PySide6.QtCore import QRect, Qt
from PySide6.QtGui import QFontMetrics, QTextLayout, QTextOption
from PySide6.QtWidgets import QGridLayout, QHBoxLayout, QSizePolicy, QWidget

try:
    from i18n import T, tr
except ImportError:
    def tr(s):
        return s

    def T(template, *args, **kw):
        return template.format(*args, **kw)

POLL_MS = 1000
COLS = 4
VC = Qt.AlignmentFlag.AlignVCenter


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

    def __init__(self, key, title, desc, command, hint, big=False, show_desc=True,
                 on_share=None, on_delete=None, on_save=None, locked=False):
        super().__init__(None)
        self.key, self.title, self.desc = key, title, desc
        self.command, self.hint = command, hint
        self.big, self.show_desc = big, show_desc
        self.locked = bool(locked)
        self.selected = False
        self.tag = ""
        self.setMinimumWidth(120)
        self.setFixedHeight(self.H)
        self.setSizePolicy(QSizePolicy.Policy.Expanding, QSizePolicy.Policy.Fixed)
        self.icons = []
        if not self.locked:
            if on_share is not None:
                self.icons.append(ui.ShareButton(self, on_share, size=24))
            if on_delete is not None:
                self.icons.append(ui.TrashButton(self, on_delete, size=24, compact=True, tip="删掉这张卡"))
        else:
            self.setCursor(Qt.CursorShape.PointingHandCursor if self.command is not None else Qt.CursorShape.ArrowCursor)
            if on_save is not None:
                self.icons.append(ui.SaveButton(self, on_save, size=24))
        ui.hover_help(self, lambda: self.title, lambda: self.hint(self))

    def resizeEvent(self, e):
        super().resizeEvent(e)
        if not self.icons:
            return
        shadow = 0 if self.locked else 3
        x = self.width() - shadow - 6
        for ic in reversed(self.icons):
            x -= ic.width()
            ic.move(x, self.height() - shadow - 4 - ic.height())
            x -= 2

    def set_state(self, selected, enabled, tag):
        if (selected, enabled, tag) != (self.selected, self.enabled, self.tag):
            self.selected, self.tag = selected, tag
            self.set_enabled(enabled)
            if self.locked:
                self.setCursor(Qt.CursorShape.PointingHandCursor if (enabled and self.command is not None) else Qt.CursorShape.ArrowCursor)
            self.update()

    def paintEvent(self, _e):
        with ui.painter(self) as p:
            if not self.enabled:
                # 2026-12-04（批次 0c）：灰掉时开着的卡仍带一点绿（灰绿），和关着的灰卡分得清
                fill = ui.DISABLED_ON if self.selected else ui.DISABLED
            elif self.locked:
                if self.command is not None and self.hovered:
                    fill = ui.MINT_HOVER if self.selected else ui.PLAIN_HOVER
                else:
                    fill = ui.MINT if self.selected else ui.INSET
            elif self.selected:
                fill = ui.MINT_HOVER if self.hovered else ui.MINT
            else:
                fill = ui.PLAIN_HOVER if self.hovered else ui.CARD
            r = ui.paint_box(p, self.width(), self.height(), fill, 2, 0 if self.locked else 3)
            ink = ui.INK if (self.enabled and (self.selected or not self.locked)) else ui.MUTED
            x, w = r.x() + 8, r.width() - 16
            f = ui.f_zh(14 if self.big else 10, True)
            p.setFont(f)
            p.setPen(ui.qc(ink))
            tl = two_lines(tr(self.title), f, w)
            th = QFontMetrics(f).lineSpacing() + 2
            for i, t in enumerate(tl):
                p.drawText(QRect(x, r.y() + 5 + i * th, w, th), Qt.AlignmentFlag.AlignLeft | VC, t)
            if self.show_desc:
                dy = 5 + len(tl) * th + 2
                f = ui.f_zh(8)
                p.setFont(f)
                p.setPen(ui.qc(ui.MUTED if (not self.enabled or not self.selected) else ui.INK))
                lh = QFontMetrics(f).lineSpacing()
                for i, s in enumerate(two_lines(tr(self.desc), f, w)):
                    p.drawText(QRect(x, r.y() + dy + i * lh, w, lh), Qt.AlignmentFlag.AlignLeft | VC, s)
            if self.tag:
                tag_s = tr(self.tag)
                tag_w = max(20, r.width() - 12 - len(self.icons) * 25)
                tf = ui.f_zh(8, True)
                if QFontMetrics(tf).horizontalAdvance(tag_s) > tag_w:
                    tf = ui.f_zh(7, True)
                p.setFont(tf)
                p.setPen(ui.qc(ui.BAD if self.tag == "需 13 人房" else ink))
                p.drawText(QRect(x, r.bottom() - 18, tag_w, 16),
                           Qt.AlignmentFlag.AlignLeft | VC,
                           QFontMetrics(tf).elidedText(tag_s, Qt.TextElideMode.ElideRight, tag_w))

    def mouseReleaseEvent(self, e):
        if e.button() == Qt.MouseButton.LeftButton and self.enabled and self.command and self.rect().contains(e.position().toPoint()):
            self.command(self.key)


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
    when = "下一关生效"
    when_note = "HellBox 开着才生效，关掉就按原版 · 跟随房主"
    when_color = ui.YELLOW
    needs_core = True

    OFFICIAL_FULL = {
        "off_ghost_town": "深夜作战，只剩手电、探照灯和车灯（默认开启并跟随房主）。没装 HellBox 的队友看到正常光照，照常同玩。",
        "off_drop": "以房主时间为准，隔一阵（打击类 15 秒、别的 20 秒）在某个活着的队友身边 4～10 米落一个战略配备。你当房主时全队都有；队友无需安装 HellBox。",
        "off_emp": "电磁脉冲轮着来：开 15 秒，关 40 秒。你当房主时全队都有；队友无需安装 HellBox（只在虫族、生化人关卡有）。",
        "off_reload_surprise": "每次换弹，手里的枪随机换成另一把。只对安装了 HellBox 的玩家有效：你当房主，队友照你的；你在别人房间，照房主的。",
        "off_hit_ammo": "弹匣容量减半（向上取整），每打中敌人一发，弹匣里补回一发子弹。只对安装了 HellBox 的玩家有效。",
        "off_marksman": "只有打中弱点才有伤害，打中弱点时伤害翻倍。只对安装了 HellBox 的玩家有效。",
        "off_boots": "自带心肺加速器（体力不消耗），但怪物打你的伤害 +50%。只对安装了 HellBox 的玩家有效。",
        "off_wga": "你打到队友：队友照样受伤，同样大小的伤害也会打回你自己身上。只对安装了 HellBox 的玩家有效。",
        "off_boss_invasion": "在难度 ≥ N12 的普通关卡中，全队每击杀 200 名敌人就会刷出一只对应阵营的 Boss（虫族 / 生化人 / 光能者），并在小地图显示 Boss 图标与血条。联机需先在「联机」页开启 13 人房间。",
        "off_better_gear_balance": "开启武器、背包、载具、炮台、战备与天赋的全面平衡重做，并解锁 6 项新增专属天赋与 4 项原版天赋增强（含更新后的阵地核心）；可与下方「更自由的战备选择」及各类修正参数自由叠加，受房间门禁保护。",
        "off_better_enemy_balance": "开启敌军全面平衡重做（保留原版移速与原版同屏上限：全局 16、巡逻 虫9/生化8/光能6、警报 12）：生化人带盾军团士兵 15m 低平快雷、光能全员本体血量 +25%；N12～N15 普通关卡三族巡逻队替换为原版体量协同编组（虫/生化 2~4 只、光能 2~3 只，必带 1~2 警报员 + 95%～97% 随机普通怪，仅 3%～5% 小概率互斥出 1 只重甲/高危精英如触手怪、盾哥、大轮椅且单人限 1 / 多人限 2，全队紧密同行并在警报期主动让路）；同步重做 N12～N15 正常关卡警报与报复打击波次（单波 ≤ 8 只，告别单兵种堆怪改为梯次多兵种协同，N1～N11 保持原版）。",
    }

    def build(self):
        from pages import custom_modifiers as cm

        self.cfg = pm.load()
        self.status = {}
        self._guest_sig = None
        self._guest_live_sig = None

        self.cm_items, did_init = cm.ensure_official_cards(
            migrate_play=True, write=("--check-ui" not in sys.argv)
        )
        if did_init:
            self.cfg = pm.load()
        if "--check-ui" not in sys.argv:
            # 启动时核对共享 data-live.txt 与本目录本地配置是否一致：
            # 防止从旧版本/另一目录切换过来，或上次客机退出残留旧修正参数。
            try:
                from pages import data_blocks as db
                if not self._is_guest() and db.is_live_stale():
                    self._sync_cmod_live()
            except OSError:
                pass

        self._build_custom()
        migrated_cfg = self.cfg.pop("_was_off", None)
        migrated_lo = self.lo.pop("_was_off", None)
        if (migrated_cfg or migrated_lo) and "--check-ui" not in sys.argv:
            try:
                pm.save(self.cfg)
                hl.save(self.lo)
            except OSError:
                pass
        room_desc.refresh()
        self.sync()
        self.app.after(500, self._tick)

    # ------------------------------------------------------------ 玩法页主体
    def _is_mixed(self):
        return pm.room_mixed(running=bool(self.app.state.get("running")))

    def _cm_more(self):
        """玩法热度排行网站，用默认浏览器打开。"""
        if self._is_mixed():
            self.sync()
            return
        import webbrowser
        import hub_telemetry
        webbrowser.open(hub_telemetry.HUB_URL)

    def _build_custom(self):
        self.guest_banner = ui.banner("", ui.SKY)
        self.guest_row = self.view.row(self.guest_banner)
        self.guest_row.setVisible(False)

        self.mixed_banner = ui.banner("房间有普通玩家，不支持开启玩法", ui.SALMON)
        self.mixed_row = self.view.row(self.mixed_banner)
        self.mixed_row.setVisible(False)

        c2 = ui.Card(self.view, "EVENT", "修正参数", fill=ui.SKY, note=" ")
        self.mod_card = c2
        seg = dict(font=ui.f_zh(9, True), padx=7, pady=2, shadow=2)
        self.cm_btn_random = ui.Button(None, "随机玩法", self._cm_random, kind="primary", **seg)
        self.cm_btn_import = ui.Button(None, "导入修正参数", self._cm_import, kind="accent", **seg)
        c2.head_lay.addSpacing(8)
        c2.head_lay.addWidget(self.cm_btn_random, 0, VC)
        c2.head_lay.addSpacing(6)
        c2.head_lay.addWidget(self.cm_btn_import, 0, VC)
        self.cm_btn_more = ui.Button(None, "更多修正参数", self._cm_more, **seg)
        c2.head_lay.addSpacing(6)
        c2.head_lay.addWidget(self.cm_btn_more, 0, VC)
        self.cm_btn_guest_detail = ui.Button(None, "查看详细参数", self._open_guest_room_detail, kind="accent", **seg)
        self.cm_btn_guest_detail.setVisible(False)
        c2.head_lay.addSpacing(6)
        c2.head_lay.addWidget(self.cm_btn_guest_detail, 0, VC)

        # 分头行动（从联机页挪进修正参数顶部）
        self.split_var = ui.Var(pm.split_on(self.cfg))
        self.split_toggle = ui.Toggle(None, self.split_var, command=self._toggle_split)
        self.split_follow = ui.Follow("房主：关")
        self.split_follow.setVisible(False)
        self.split_row = c2.row(
            "分头行动", self.split_toggle, self.split_follow, sub=ui.tags("host"),
            help="镜头只跟着自己，全队能各自走开。死后按 W / A 看上一位、S / D 看下一位。画面比例跟游戏设置走。",
        )

        # 房主卡片区
        self.cm_box, self.cm_lay = ui.vbox(spacing=6)
        self.cm_cells = []
        c2.add(self.cm_box, top=8)

        # 超级地球支援自选战备条（仅房主且开启「超级地球支援」卡时显示；严格按房主已解锁与升级等级生效）
        self.drop_pick_box = QWidget()
        ui.filled(self.drop_pick_box, ui.PANEL)
        dp_lay = QHBoxLayout(self.drop_pick_box)
        dp_lay.setContentsMargins(10, 6, 10, 6)
        dp_lay.setSpacing(8)
        dp_lay.addWidget(ui.Label("超级地球支援战备：", font=ui.f_zh(9, True), fg=ui.INK), 0, VC)
        self.drop_pick_lab = ui.ElideLabel("", font=ui.f_zh(9), fg=ui.MUTED)
        dp_lay.addWidget(self.drop_pick_lab, 1, VC)
        self.drop_pick_btn = ui.Button(None, "选择战备…", self._cm_pick_drop_strats, kind="accent", **seg)
        self.drop_reset_btn = ui.Button(None, "恢复默认", self._cm_reset_drop_strats, **seg)
        dp_lay.addWidget(self.drop_pick_btn, 0, VC)
        dp_lay.addWidget(self.drop_reset_btn, 0, VC)
        self.drop_pick_box.setVisible(False)
        c2.add(self.drop_pick_box, top=8)

        # 房主底部提示 + 找回官方卡片
        self.cm_foot, foot_lay = ui.hbox()
        foot_lay.addWidget(ui.text(
            None,
            "点卡片开 / 关；右下角两个图标：分享（复制这张卡的分享码）、删除。别人发来的分享码点「导入修正参数」加进来；删掉的官方卡点右边找回。",
            muted=True, size=9,
        ), 1)
        foot_lay.addSpacing(12)
        self.cm_btn_restore = ui.Button(None, "找回官方卡片", self._cm_restore_official, **seg)
        foot_lay.addWidget(self.cm_btn_restore, 0, VC)
        c2.add(self.cm_foot, top=10)

        # 客机只读卡片区（仅客机时显示）
        self.guest_cm_box, self.guest_cm_lay = ui.vbox(spacing=6)
        self.guest_cm_box.setVisible(False)
        c2.add(self.guest_cm_box, top=8)

        self._cm_rebuild()

        self.view.row(c2)
        self.view.row(self._build_loadout())

    def _toggle_split(self):
        if self._is_mixed() or self._is_guest():
            self.sync()
            return
        on = bool(self.split_var.get())
        try:
            new_event = pm.set_split(on)
        except OSError as e:
            self.app.say(T("「分头行动」保存失败：{0}", e), "err")
            self.sync()
            return
        self.cfg["event"] = new_event
        room_desc.refresh()
        self.app.say(tr("「分头行动」已打开。") if on else tr("「分头行动」已关闭。"), "ok")
        self.sync()

    # ------------------------------------------------------------ 修正参数卡库
    def reload_custom_modifiers(self):
        from pages import custom_modifiers as cm
        self.cm_items = cm.load_library()
        self._cm_rebuild()
        self._guest_sig = None
        self.sync()

    def _cm_rebuild(self):
        ui.clear_layout(self.cm_lay)
        self.cm_cells = []
        if not self.cm_items:
            self.cm_lay.addWidget(ui.text(
                None, "还没有任何修正参数卡。点右上角「导入修正参数」，或点右下角「找回官方卡片」。",
                muted=True, size=9))
            return
        for it in self.cm_items:
            iid = it["id"]
            cell = ModeCell(
                iid, it["name"], it["desc"], self._cm_toggle, self._cm_hint,
                on_share=lambda i=iid: self._cm_share_one(i),
                on_delete=lambda i=iid: self._cm_delete_one(i),
            )
            self.cm_cells.append(cell)
        self.cm_lay.addWidget(ui.FlowGrid(self.cm_cells))

    def _cm_hint(self, cell):
        from pages import custom_modifiers as cm
        if cell.key in self.OFFICIAL_FULL:
            base = tr(self.OFFICIAL_FULL[cell.key])
            if cell.key == "off_drop":
                it = next((x for x in self.cm_items if x["id"] == "off_drop"), None)
                if it:
                    p = it.get("payload") or {}
                    m = p.get("mechanics") or {}
                    if m.get("drop_pool") == "custom" or p.get("drop_strats"):
                        ds = cm.clean_drop_strats(p.get("drop_strats"))
                        base = base + "\n" + T("当前自选战备池：{0}（仅掉落房主已解锁，升级等级按房主存档）。", cm.drop_strats_summary(ds))
            return base
        it = next((x for x in self.cm_items if x["id"] == cell.key), None)
        if not it:
            return tr(cell.desc)
        lines = cm.describe_modifier(it["payload"])
        sep = tr("；")
        return sep.join(lines[:4]) + (T("（共 {0} 项）", len(lines)) if len(lines) > 4 else "")

    def _sync_cmod_live(self):
        from pages import data_blocks as db
        if "--check-ui" in sys.argv:
            return
        synced = db.sync_live_from_disk()
        for key in ("data",):
            pg = next((p for p in getattr(self.app, "pages", ()) if getattr(p, "key", None) == key), None)
            if pg is not None and isinstance(getattr(pg, "data", None), dict):
                pg.data["seq"] = synced["seq"]

    def _lo_refresh_after_cmod(self):
        if getattr(self, "lo_drops", None):
            if self._lo_sanitize_for_mode():
                try:
                    hl.save(self.lo)
                except OSError:
                    pass
            self._lo_fill()

    def _cm_toggle(self, item_id):
        if self._is_mixed():
            self.sync()
            return
        from pages import custom_modifiers as cm
        it = next((x for x in self.cm_items if x["id"] == item_id), None)
        if not it:
            return
        turning_on = not bool(it.get("enabled"))
        if turning_on and cm.needs_boss_multi(it["payload"]) and not self._boss_allowed():
            self.app.say(tr("需要先在「联机」页打开 13 人房间，才能选择「Boss 入侵」。"), "warn")
            self.sync()
            return
        it["enabled"] = turning_on
        try:
            cm.save_library(self.cm_items)
            self._sync_cmod_live()
        except OSError as e:
            self.app.say(T("保存修正参数失败：{0}", e), "err")
            return
        self._lo_refresh_after_cmod()
        room_desc.refresh()
        self._badge()
        self.sync()
        state = tr("已开启") if it["enabled"] else tr("已关闭")
        self.app.say(T("修正参数「{0}」{1}。", tr(it["name"]), state), "ok")

    def _cm_drop_item(self):
        return next((x for x in self.cm_items if x.get("id") == "off_drop"), None)

    def _cm_pick_drop_strats(self):
        if self._is_mixed() or self._is_guest():
            self.sync()
            return
        from pages import custom_modifiers as cm
        from pages.modifier_dialogs import DropStratPickerDialog
        it = self._cm_drop_item()
        if not it:
            return
        p = it.get("payload") or {}
        m = p.get("mechanics") or {}
        if m.get("drop_pool") == "custom" or p.get("drop_strats"):
            initial = cm.clean_drop_strats(p.get("drop_strats"))
        else:
            pool_mode = m.get("drop_pool") or "red"
            colors = {"red": ("red",), "blue": ("blue",), "green": ("green",), "mixed": ("red", "blue", "green")}.get(pool_mode, ("red",))
            initial = [
                key
                for c, rows in pm.drop_pool()
                if c in colors
                for key, _zh, _en, _veh in rows
                if key not in pm.DROP_BAN
            ]
        dlg = DropStratPickerDialog(self.app, initial, restrict_unlocked=True)
        if not dlg.exec() or dlg.result_strats is None:
            return
        chosen = cm.clean_drop_strats(dlg.result_strats)
        new_p = cm.normalize_payload({"mechanics": {"drop_on": True, "drop_pool": "custom"}, "drop_strats": chosen})
        meta = {"name": it["name"], "desc": it["desc"], "color_idx": it.get("color_idx", 1)}
        it["payload"] = new_p
        it["code"] = cm.encode_code(new_p, meta, fmt="short", include_meta=True)
        try:
            cm.save_library(self.cm_items)
            self._sync_cmod_live()
        except OSError as e:
            self.app.say(T("保存自选战备失败：{0}", e), "err")
            return
        room_desc.refresh()
        self.sync()
        self.app.say(T("已更新超级地球支援战备：{0}（局内按房主等级与已解锁生效）。", cm.drop_strats_summary(chosen)), "ok")

    def _cm_reset_drop_strats(self):
        if self._is_mixed() or self._is_guest():
            self.sync()
            return
        from pages import custom_modifiers as cm
        it = self._cm_drop_item()
        if not it:
            return
        new_p = cm.normalize_payload({"mechanics": {"drop_on": True}})
        meta = {"name": it["name"], "desc": it["desc"], "color_idx": it.get("color_idx", 1)}
        it["payload"] = new_p
        it["code"] = cm.encode_code(new_p, meta, fmt="short", include_meta=True)
        try:
            cm.save_library(self.cm_items)
            self._sync_cmod_live()
        except OSError as e:
            self.app.say(T("恢复默认战备池失败：{0}", e), "err")
            return
        room_desc.refresh()
        self.sync()
        self.app.say(tr("已恢复默认战备池（全部红色进攻，按房主等级与已解锁生效）。"), "ok")

    def _sync_drop_picker(self, guest, live, mixed):
        from pages import custom_modifiers as cm
        it = None if guest else self._cm_drop_item()
        show = bool(it and it.get("enabled"))
        self.drop_pick_box.setVisible(show)
        if not show:
            return
        p = it.get("payload") or {}
        m = p.get("mechanics") or {}
        is_custom = (m.get("drop_pool") == "custom") or bool(p.get("drop_strats"))
        if is_custom:
            ds = cm.clean_drop_strats(p.get("drop_strats"))
            self.drop_pick_lab.config(
                text=T("{0}（按房主等级与已解锁）", cm.drop_strats_summary(ds)),
                fg=ui.GOOD if ds else ui.WARN,
            )
        else:
            self.drop_pick_lab.config(
                text=tr("默认：全部红色进攻（按房主等级与已解锁）"),
                fg=ui.MUTED,
            )
        self.drop_pick_btn.set_enabled(live and not mixed)
        self.drop_reset_btn.set_enabled(live and not mixed and is_custom)

    def _cm_restore_official(self):
        if self._is_mixed():
            self.sync()
            return
        from pages import custom_modifiers as cm
        merged, added = cm.restore_official_cards(self.cm_items)
        if added <= 0:
            self.app.say(tr("所有官方卡片都已经在列表里了。"), "info")
            return
        self.cm_items = merged
        try:
            cm.save_library(self.cm_items)
        except OSError as e:
            self.app.say(T("找回官方卡片失败：{0}", e), "err")
            return
        self._cm_rebuild()
        self.sync()
        self.app.say(T("已找回 {0} 张官方卡片。", added), "ok")

    def _cm_random(self):
        if self._is_mixed():
            self.sync()
            return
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
        self._lo_refresh_after_cmod()
        self.sync()
        self.app.say(T("已摇出并开启随机玩法「{0}」！", item["name"]), "ok")

    def _cm_import(self):
        if self._is_mixed():
            self.sync()
            return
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
        self._lo_refresh_after_cmod()
        self.sync()
        self.app.say(T("已导入并开启自定义修正参数「{0}」。", item["name"]), "ok")

    def _cm_share_one(self, item_id):
        from pages.modifier_dialogs import ExportModifierDialog
        it = next((x for x in self.cm_items if x["id"] == item_id), None)
        if not it:
            return
        init_meta = {"name": it["name"], "desc": it["desc"], "color_idx": it.get("color_idx", 0)}

        def _send_to_workshop(meta, payload):
            data_page = next((p for p in getattr(self.app, "pages", ()) if getattr(p, "key", None) == "data"), None)
            if data_page is None:
                return
            if hasattr(data_page, "load_card_into_workshop"):
                data_page.load_card_into_workshop(meta, payload)
            self.app.show_page("data")

        ExportModifierDialog(
            self.app, it["payload"],
            on_add_to_play=None, init_meta=init_meta,
            on_open_workshop=_send_to_workshop,
        ).exec()

    def _cm_delete_one(self, item_id):
        if self._is_mixed():
            self.sync()
            return
        from pages import custom_modifiers as cm
        it = next((x for x in self.cm_items if x["id"] == item_id), None)
        if not it:
            return
        if not self.app.ask(T("删掉修正参数卡「{0}」？", tr(it["name"]))):
            return
        self.cm_items = [x for x in self.cm_items if x["id"] != item_id]
        try:
            cm.save_library(self.cm_items)
            self._sync_cmod_live()
        except OSError as e:
            self.app.say(T("删除失败：{0}", e), "err")
            return
        self._cm_rebuild()
        self._lo_refresh_after_cmod()
        self.sync()
        self.app.say(T("已删掉：{0}。", tr(it["name"])), "ok")

    # ------------------------------------------------------------ 客机只读卡片区
    def _guest_info(self):
        return pm.guest_info(running=bool(self.app.state.get("running")))

    def _is_guest(self):
        return self._guest_info()["guest"]

    def _guest_host_cards(self, ginfo):
        from pages import custom_modifiers as cm
        cards = cm.decode_cards_sync(ginfo.get("host_cmod_cards_raw") or "")
        if cards:
            return cards
        # 兼容老版房主（只发 hellbox_play、没发 hellbox_cmod_cards）
        hp = ginfo.get("host_play")
        if not hp or not hp.get("custom"):
            return []
        ids = []
        if hp.get("env") == "ghost_town":
            ids.append("off_ghost_town")
        if hp.get("cond") == "reload_surprise":
            ids.append("off_reload_surprise")
        for ev in hp.get("events") or ():
            oid = cm.LEGACY_TO_OFFICIAL.get(("event", ev))
            if oid and oid not in ids:
                ids.append(oid)
        out = []
        for oid in ids:
            spec = cm.OFFICIAL_BY_ID.get(oid)
            if spec:
                out.append({"id": oid, "name": spec[1], "desc": spec[2], "code": ""})
        return out

    def _guest_owns_card(self, card):
        from pages import custom_modifiers as cm
        local_ids = {it["id"] for it in self.cm_items}
        cid = card.get("id") or ""
        if cid and cid in local_ids:
            return True
        code = (card.get("code") or "").strip()
        if code:
            if any((it.get("code") or "").strip() == code for it in self.cm_items):
                return True
            try:
                meta, payload = cm.decode_code(code)
                built = cm.make_item(meta, payload, code=code, enabled=False)
                if built["id"] in local_ids:
                    return True
            except Exception:
                pass
        return False

    def _guest_card_on_save(self, card):
        from pages import custom_modifiers as cm
        if self._guest_owns_card(card):
            return None
        cid = card.get("id") or ""
        code = (card.get("code") or "").strip()
        if cid in cm.OFFICIAL_BY_ID or code:
            return lambda c=dict(card): self._guest_import_host_card(c)
        return None

    def _guest_import_host_card(self, card):
        from pages import custom_modifiers as cm
        if self._guest_owns_card(card):
            self._guest_sig = None
            self.sync()
            return
        if len(self.cm_items) >= cm.MAX_ITEMS:
            self.app.say(T("最多保存 {0} 条自定义修正参数，请先删掉不用的卡片再导入。", cm.MAX_ITEMS), "warn")
            return
        cid = card.get("id") or ""
        code = (card.get("code") or "").strip()
        if cid in cm.OFFICIAL_BY_ID:
            spec = cm.OFFICIAL_BY_ID[cid]
            item = cm.make_item({"name": spec[1], "desc": spec[2], "color_idx": spec[3]}, spec[4], enabled=False)
            item["id"] = cid
            item["official"] = True
        else:
            try:
                meta, payload = cm.decode_code(code)
            except Exception as e:
                self.app.say(T("导入失败：{0}", e), "err")
                return
            merged_meta = {
                "name": (card.get("name") or meta.get("name") or "").strip(),
                "desc": (card.get("desc") or meta.get("desc") or "").strip(),
                "color_idx": meta.get("color_idx", 0),
            }
            item = cm.make_item(merged_meta, payload, code=code, enabled=False)
            if cid and cid not in {x["id"] for x in self.cm_items}:
                item["id"] = cid
        self.cm_items.append(item)
        try:
            cm.save_library(self.cm_items)
        except OSError as e:
            self.cm_items.pop()
            self.app.say(T("导入保存失败：{0}", e), "err")
            return
        self._cm_rebuild()
        self._guest_sig = None
        self.sync()
        self.app.say(T("已存到我的卡片库：「{0}」。", tr(item["name"])), "ok")

    def _guest_card_hint(self, card):
        if card.get("official_note"):
            return card["official_note"]
        lines = card.get("preview_lines") or []
        if lines:
            sep = tr("；")
            head = sep.join(lines[:5])
            cnt = card.get("item_count") or len(lines)
            if cnt > 5:
                return head + T("（共 {0} 项，点击卡片查看全部详细数值）", cnt)
            return head + tr("（点击卡片查看详细数值）")
        return tr(card.get("desc") or "") + tr("（点击卡片查看详情）")

    def _open_guest_card_detail(self, card):
        from pages import custom_modifiers as cm
        from pages.modifier_dialogs import HostModifierDetailDialog
        from pages import mod_registry as mr

        payload = card.get("payload")
        sections = card.get("sections") or []
        scope = cm.modifier_scope(payload) if payload else ""
        rating = mr.calc_rating(payload) if payload else None
        cname = tr(card.get("name") or "") or tr("修正参数")
        subtitle = card.get("official_note") or tr(card.get("desc") or "")
        on_save = self._guest_card_on_save(card)
        extra_note = ""
        if not sections and not payload:
            extra_note = tr("此卡的独立分享码因房间同步长度限制未随卡片附带，可点右上角「查看详细参数」查看本局完整生效配置。")
        HostModifierDetailDialog(
            self.app,
            T("修正参数详情 · {0}", cname),
            sections,
            subtitle=subtitle,
            scope=scope,
            rating=rating,
            share_code=card.get("code") or "",
            on_save=on_save,
            extra_note=extra_note,
        ).exec()

    def _open_guest_room_detail(self):
        from pages.modifier_dialogs import HostModifierDetailDialog

        details = getattr(self, "_guest_details", None)
        if not isinstance(details, dict):
            return
        ginfo = self._guest_info()
        hname = ginfo.get("host_name") or ""
        title = T("房主「{0}」房间参数详情", hname) if hname else tr("房主房间参数详情")
        HostModifierDetailDialog(
            self.app,
            title,
            details.get("all_sections") or [],
            subtitle=tr("以下为本局从房主同步并生效的全部玩法开关、修正参数与属性数值修改明细。"),
            scope=details.get("scope") or "",
            rating=details.get("rating"),
            cards=details.get("cards") or [],
            share_code=details.get("share_code") or "",
        ).exec()

    def _rebuild_guest_cards(self, ginfo, host_rule=None):
        from pages import custom_modifiers as cm

        rule_sig = tuple(sorted((host_rule or {}).items())) if isinstance(host_rule, dict) else ()
        hp = ginfo.get("host_play") or {}
        fl = ginfo.get("follow") or {}
        sig = (
            ginfo.get("host_hb"),
            ginfo.get("plain_room"),
            ginfo.get("host_cam"),
            ginfo.get("host_cmod_cards_raw") or "",
            ginfo.get("host_cmod_code") or "",
            tuple(sorted(fl.items())),
            (hp.get("custom"), hp.get("cond"), tuple(hp.get("events") or ()), hp.get("env")),
            rule_sig,
            tuple(it["id"] for it in self.cm_items),
        )
        if sig == self._guest_sig and isinstance(getattr(self, "_guest_details", None), dict):
            return self._guest_details
        self._guest_sig = sig
        details = cm.resolve_guest_room_details(
            ginfo, host_rule=host_rule, local_items=self.cm_items,
            official_notes=self.OFFICIAL_FULL, lo_name_fn=self._lo_name,
        )
        self._guest_details = details
        ui.clear_layout(self.guest_cm_lay)
        if not ginfo.get("host_hb"):
            self.guest_cm_lay.addWidget(ui.text(
                None, "房主没装 HellBox，本局按原版游玩。", muted=True, size=9))
            return details
        cards = details["cards"]
        has_mods = bool(details["merged_sections"])
        if not cards and not has_mods:
            self.guest_cm_lay.addWidget(ui.text(
                None, "房主没有开启任何修正参数（按原版游玩）。", muted=True, size=9))
            return details

        cells = []
        for card in cards:
            on_save = self._guest_card_on_save(card)
            preview_desc = tr("；").join(card["preview_lines"][:2]) if card["preview_lines"] else card["desc"]
            tag_txt = T("点看详情 · {0} 项", card["item_count"]) if card["item_count"] > 0 else tr("点看详情")
            cell = ModeCell(
                card["id"], card["name"], preview_desc,
                lambda _k, c=card: self._open_guest_card_detail(c),
                lambda _cell, c=card: self._guest_card_hint(c),
                on_save=on_save, locked=True,
            )
            cell.set_state(True, True, tag_txt)
            cells.append(cell)

        if details["has_unlinked_data"] and has_mods:
            extra_title = tr("房主数据 / 难度修改") if not cards else tr("完整生效参数（含数据/难度修改）")
            extra_desc = tr("；").join(cm.preview_section_lines(details["merged_sections"], limit=2))
            extra_tag = T("点看详情 · {0} 项", details["mod_items_count"])
            extra_cell = ModeCell(
                "_guest_merged_data", extra_title, extra_desc,
                lambda _k: self._open_guest_room_detail(),
                lambda _cell: tr("点击查看房主本局所有开启的修正参数、数据修改与精确数值明细。"),
                locked=True,
            )
            extra_cell.set_state(True, True, extra_tag)
            cells.append(extra_cell)

        if cells:
            self.guest_cm_lay.addWidget(ui.FlowGrid(cells))

        # 客机参数修改速览盒：进房无需点开弹窗也能一眼看到房主改了哪些具体数值
        preview_lines = cm.preview_section_lines(details["merged_sections"], limit=6)
        if preview_lines:
            sum_box = ui.Box(None, fill=ui.PANEL, border=2, shadow=2, pad=(10, 8, 10, 8))
            sum_box.lay.addWidget(ui.line(
                ui.Label("房主参数修改速览", font=ui.f_zh(9, True), fg=ui.INK),
                8,
                ui.Label(T("共 {0} 项详细修改", details["total_items"]), font=ui.f_zh(8, True), fg=ui.MUTED),
                "<>",
                ui.Button(None, "展开全部明细", self._open_guest_room_detail, font=ui.f_zh(8, True), padx=8, pady=1, shadow=2),
            ))
            sum_box.lay.addSpacing(4)
            body_txt = "\n".join("· " + ln for ln in preview_lines)
            if details["mod_items_count"] > len(preview_lines):
                body_txt += "\n" + T("… 还有 {0} 项，点击卡片或「展开全部明细」查看完整对比", details["mod_items_count"] - len(preview_lines))
            sum_box.lay.addWidget(ui.Label(body_txt, font=ui.f_zh(9), fg=ui.INK, wrap=True))
            self.guest_cm_lay.addWidget(sum_box)

        return details

    # ------------------------------------------------------------ 武装配置
    LO_NAMES = (
        ("perk", "天赋"), ("primary", "主武器"),
        ("sidearm", "副武器"), ("grenade", "手雷"),
        ("s5", "战略配备 1"), ("s6", "战略配备 2"), ("s7", "战略配备 3"), ("s8", "战略配备 4"),
    )

    def _build_loadout(self):
        self.lo = hl.load()
        self.lo_items = hl.load_items()
        self.lo_feed_n = 0
        self.lo_reading = False
        self.lo_unlocked = pm.read_unlocks()
        card = ui.Card(self.view, "LOADOUT", "武装配置", fill=ui.TAN, note=" ")
        self.lo_card = card
        self.better_lo_var = ui.Var(self._is_better_lo())
        self.better_lo_toggle = ui.Toggle(None, self.better_lo_var, command=self._toggle_better_lo)
        self.better_lo_follow = ui.Follow("房主：关")
        self.better_lo_follow.setVisible(False)
        card.row(
            "更自由的战备选择", self.better_lo_toggle, self.better_lo_follow,
            help="把手枪、手雷、天赋拆开独立选择，不改任何数值或平衡；开启时下方多出副武器与手雷两格。",
        )
        seg = dict(font=ui.f_zh(9, True), padx=7, pady=2, shadow=2)
        self.lo_vars, self.lo_drops, self.lo_follows, self.lo_rows = {}, {}, {}, {}
        tip = ("自由 = 队友自己选；随机 = 游戏自己的随机配装（显示 ???）；选具体物品 = 固定这一格（只显示你已解锁的）。")
        for slot, name in self.LO_NAMES:
            v = ui.Var(self.lo[slot])
            d = ui.Dropdown(None, [("", "自由（队友自己选）")], v, command=lambda val, s=slot: self._lo_pick(s, val),
                            width=16, font=ui.f_zh(9, True), shadow=2)
            fl = ui.Follow("自由")
            fl.setVisible(False)
            self.lo_vars[slot], self.lo_drops[slot], self.lo_follows[slot] = v, d, fl
            self.lo_rows[slot] = card.row(name, d, fl, help=tip)
        self.lo_copy = ui.Button(None, "抄我现在这套", self._lo_copy, kind="accent", **seg)
        self.lo_clear = ui.Button(None, "全部自由", self._lo_clear, **seg)
        self.lo_rand = ui.Button(None, "全部随机", self._lo_all_random, **seg)
        self.lo_quick_row = card.row("快速设置", self.lo_copy, 6, self.lo_clear, 6, self.lo_rand)
        if self._lo_sanitize_for_mode() and "--check-ui" not in sys.argv:
            try:
                hl.save(self.lo)
            except OSError:
                pass
        self._sync_lo_rows()
        self._lo_fill()
        return card

    def _toggle_better_lo(self):
        if self._is_mixed():
            self.sync()
            return
        evs = self._events()
        if "better_loadout" in evs:
            evs.remove("better_loadout")
        else:
            evs.append("better_loadout")
        self.cfg["event"] = ",".join(e for e in pm.CUSTOM_KEYS if e in evs)
        if self._lo_sanitize_for_mode():
            try:
                hl.save(self.lo)
            except OSError:
                pass
        self._sync_lo_rows()
        self._lo_fill()
        self._save()

    def _is_better_lo(self):
        return "better_loadout" in self._events()

    def _is_better_balance(self):
        for it in getattr(self, "cm_items", ()) or ():
            if it.get("enabled") and bool((it.get("payload") or {}).get("mods", {}).get("better_gear_balance")):
                return True
        return False

    def _lo_active_slots(self):
        return hl.SLOTS if self._is_better_lo() else hl.BASE_SLOTS

    def _sync_lo_rows(self, guest=False, host_better=False):
        if not getattr(self, "lo_rows", None):
            return
        better = host_better if guest else self._is_better_lo()
        if not guest and hasattr(self, "better_lo_var") and self.better_lo_var.get() != better:
            self.better_lo_var.set(better)
        for slot in ("sidearm", "grenade"):
            row = self.lo_rows.get(slot)
            if row is not None:
                row.setVisible(better)
                if row.sep is not None:
                    row.sep.setVisible(better)

    def _lo_sanitize_for_mode(self):
        changed = False
        better = self._is_better_lo()
        bal = self._is_better_balance()
        if not better:
            for slot in ("sidearm", "grenade"):
                if self.lo.get(slot) or self.lo.get("name." + slot):
                    self.lo[slot] = ""
                    self.lo["name." + slot] = ""
                    changed = True
        else:
            if self.lo.get("perk") in hl.SPLIT_PERKS:
                self.lo["perk"] = ""
                self.lo["name.perk"] = ""
                changed = True
        if not bal and (self.lo.get("perk") in hl.EXTRA_PERK_KEYS or self.lo.get("perk") == "perk_mysterious"):
            self.lo["perk"] = ""
            self.lo["name.perk"] = ""
            changed = True
        return changed

    def _lo_options(self, slot):
        opts = [("", "自由（队友自己选）"), (hl.RANDOM, "随机（显示 ???）")]
        items = list(self.lo_items.get(hl.kind_of(slot)) or [])
        better = self._is_better_lo()
        bal = self._is_better_balance()
        if slot == "perk":
            if better:
                items = [(k, n) for k, n in items if k not in hl.SPLIT_PERKS]
            if bal:
                items.extend(self.lo_items.get("extra_perk") or [])
        un = pm.read_unlocks()
        if un is not None:
            items = [(k, n) for k, n in items if k in un or k in hl.FREE_ITEMS]
        opts.extend(items)
        cur = self.lo[slot]
        if hl.mode_of(cur) == "fixed" and all(k != cur for k, _ in opts):
            opts.append((cur, self.lo.get("name." + slot) or cur))
        return opts

    def _lo_allowed(self, slot):
        un = pm.read_unlocks()
        if un is None:
            return None
        return {k for k, _n in self._lo_options(slot) if k in ("", hl.RANDOM) or k in un or k in hl.FREE_ITEMS}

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
            cur = self.lo[slot]
            if self.lo_vars[slot].get() != cur:
                self.lo_vars[slot].set(cur)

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

    def _lo_pick(self, slot, value):
        if self._is_mixed():
            self.sync()
            return
        if value == self.lo[slot]:
            return
        self._lo_set(slot, value)
        self._lo_save()

    def _lo_copy(self):
        if self._is_mixed():
            self.sync()
            return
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
        if self._is_mixed():
            self.sync()
            return
        self._lo_all("", tr("已全部改成「自由」。"))

    def _lo_all_random(self):
        if self._is_mixed():
            self.sync()
            return
        self._lo_all(hl.RANDOM, tr("已全部改成「随机」。"))

    def _lo_all(self, value, msg):
        for slot in self._lo_active_slots():
            self._lo_set(slot, value)
        self._lo_fill()
        self._lo_save(msg)

    def _lo_refresh_unlocks(self):
        now = pm.read_unlocks()
        if now != self.lo_unlocked:
            self.lo_unlocked = now
            if getattr(self, "lo_drops", None):
                self._lo_fill()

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

    def _lo_text(self, guest=False, ginfo=None, host_rule=None):
        if guest:
            if not (ginfo and ginfo.get("host_hb")):
                return tr("房主没装 HellBox（按原版）"), ui.MUTED
            if host_rule:
                fx, rd = hl.counts(host_rule.values())
                return T("房主定的：固定 {0} 格 · 随机 {1} 格", fx, rd), ui.MUTED
            return tr("房主没设武装限制"), ui.MUTED
        slots = self._lo_active_slots()
        n = hl.locked_count(self.lo, slots)
        if not n:
            return tr("已开启，但目前都是「自由」。") if self._is_better_lo() else tr("已开启，但六格都是「自由」。"), ui.MUTED
        locked = self._lo_locked()
        if locked:
            return T("已开启，但这几格固定的是你尚未解锁的，游戏里当「自由」：{0}。换一个已解锁的即可。",
                     tr("、").join(locked)), ui.WARN
        fx, rd = hl.counts(self.lo[k] for k in slots)
        return T("固定 {0} 格 · 随机 {1} 格 · 你当房主时全队照这个选", fx, rd), ui.GOOD

    def _boss_allowed(self):
        return bool(build.get_eight_players())

    def _events(self):
        return [e for e in pm.split_list(self.cfg.get("event")) if e in pm.CUSTOM_KEYS]

    def _save(self, msg=None):
        try:
            self.cfg = pm.update_keys({
                "cond": self.cfg.get("cond", ""),
                "event": self.cfg.get("event", ""),
                "env": self.cfg.get("env", ""),
            })
        except OSError as e:
            self.app.say(T("保存失败：{0}", e), "err")
            return
        if msg:
            self.app.say(msg, "ok")
        self._badge()
        self.sync()

    def _sync_guest_cmod_live(self):
        """客机进房主房间时自动解码并临时镜像房主自定义修正参数到 data-live.txt；离房自动恢复本地设置。"""
        if "--check-ui" in sys.argv:
            return
        from pages import custom_modifiers as cm
        from pages import data_blocks as db

        ginfo = self._guest_info()
        guest = ginfo["guest"]
        follow_on = self.cfg.get("follow", True) is not False
        host_code = (ginfo.get("host_cmod_code") or "").strip() if (guest and ginfo.get("host_hb") and follow_on) else ""
        cards_raw = (ginfo.get("host_cmod_cards_raw") or "").strip() if (guest and ginfo.get("host_hb") and follow_on) else ""

        if guest and ginfo.get("host_hb") and follow_on and (host_code or cards_raw):
            sig = (True, host_code, cards_raw)
            if sig == self._guest_live_sig:
                return
            payload = None
            sync_code = ""
            if host_code:
                try:
                    _meta, payload = cm.decode_code(host_code)
                    sync_code = host_code
                except Exception:
                    payload = None
            if payload is None and cards_raw:
                payloads = []
                for card in cm.decode_cards_sync(cards_raw):
                    ccode = (card.get("code") or "").strip()
                    cid = card.get("id") or ""
                    if ccode:
                        try:
                            _m, p = cm.decode_code(ccode)
                            if p:
                                payloads.append(p)
                                continue
                        except Exception:
                            pass
                    spec = cm.OFFICIAL_BY_ID.get(cid)
                    if spec:
                        payloads.append(spec[4])
                if payloads:
                    payload = cm.merge_payloads(payloads)
            if payload:
                try:
                    db.write_guest_live(payload, host_code=sync_code, host_cards_raw=cards_raw)
                    self._guest_live_sig = sig
                except OSError:
                    pass
                return

        if self._guest_live_sig is not None or db.is_guest_mirror_live():
            try:
                self._sync_cmod_live()
            except OSError:
                pass
            self._guest_live_sig = None

    def _tick(self):
        if self.app.state.get("running"):
            self.status = pm.read_status()
        else:
            self.status = {}
        self._sync_guest_cmod_live()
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
            if any(it.get("enabled") for it in getattr(self, "cm_items", ())):
                parts.append(tr("修正参数已开启"))
            if hl.locked_count(self.lo, self._lo_active_slots()):
                parts.append(tr("武装配置已开启"))
        if c.get("trial") and self.status.get("state") != "done":
            parts.append(tr("下一局：试炼场"))
        footer = getattr(self.app, "footer", None)
        if footer is not None and hasattr(footer, "set_badge"):
            footer.set_badge(" · ".join(parts))

    def on_show(self):
        self.cfg = pm.load()
        self.cfg.pop("_was_off", None)
        self.sync()

    def sync(self):
        from pages import custom_modifiers as cm
        self.sync_core()
        xf = pm.xp_freeze_on()
        if getattr(self, "_last_xp_freeze", None) != xf:
            self._last_xp_freeze = xf
            if getattr(self, "lo_drops", None):
                self._lo_fill()

        ginfo = self._guest_info()
        guest = ginfo["guest"]
        plain_room = bool(ginfo.get("plain_room"))
        mixed = self._is_mixed()
        # 2026-12-04（批次 0d）：这一局中途换我当房主、沿用原房主的配置：借客机那条蓝条说明一下
        inherit = (not guest) and pm.room_inherit(running=bool(self.app.state.get("running")))
        live = not self.app.busy
        self.guest_row.setVisible(guest or inherit)
        if inherit:
            self.guest_banner.lab.config(text=tr(pm.INHERIT_TEXT))
        self.mixed_row.setVisible(mixed)
        if mixed:
            self.mixed_banner.lab.config(text=pm.mixed_text(running=bool(self.app.state.get("running"))))
        if not mixed:
            ui.lock_clickables(self.mod_card, False)
            ui.lock_clickables(self.lo_card, False)

        # ---- 分头行动（修正参数卡顶部）
        if not guest:
            self.split_toggle.setVisible(True)
            self.split_follow.setVisible(False)
            sp = pm.split_on(self.cfg)
            if self.split_var.get() != sp:
                self.split_var.set(sp)
            self.split_toggle.set_enabled(live and build.camera_enabled() and not mixed)
        elif plain_room and ginfo.get("host_cam"):
            # 2026-12-04（批次 0c）：房主开着单独版分屏（CameraCTRL）：照「分头行动」那样跟着房主分屏
            self.split_toggle.setVisible(False)
            self.split_follow.setVisible(True)
            self.split_follow.set_text(tr("房主：开（单独版分屏）"))
        elif plain_room:
            self.split_toggle.setVisible(True)
            self.split_follow.setVisible(False)
            if self.split_var.get() is not False:
                self.split_var.set(False)
            self.split_toggle.set_enabled(False)
        else:
            self.split_toggle.setVisible(False)
            self.split_follow.setVisible(True)
            fl = ginfo["follow"]
            hp = ginfo.get("host_play") or {}
            on_sp = bool(fl["split"]) if "split" in fl else ("split" in (hp.get("events") or ()))
            self.split_follow.set_text(tr("房主：开") if on_sp else tr("房主：关"))

        # ---- 修正参数卡区：客机只读 vs 房主编辑
        host_rule = None
        if guest:
            lo_st = hl.read_status()
            host_rule = hl.parse_rule((lo_st.get("host_rule") or lo_st.get("rule") or "").strip())

        self.cm_btn_random.setVisible(not guest)
        self.cm_btn_import.setVisible(not guest)
        self.cm_box.setVisible(not guest)
        self.cm_foot.setVisible(not guest)
        self.guest_cm_box.setVisible(guest)

        if guest:
            hname = ginfo["host_name"]
            if hname:
                btext = T("你在「{0}」的房间：这一页照房主的来，只能看（点卡片或「查看详细参数」可查具体数值）。你自己的卡和设置都没丢，回到自己当房主时照旧。", hname)
            else:
                btext = tr("你在别人的房间：这一页照房主的来，只能看（点卡片或「查看详细参数」可查具体数值）。你自己的卡和设置都没丢，回到自己当房主时照旧。")
            self.guest_banner.lab.config(text=btext)
            details = self._rebuild_guest_cards(ginfo, host_rule=host_rule)
            n_host = len(details.get("cards") or ())
            n_items = int(details.get("mod_items_count") or 0)
            has_detail = bool(ginfo.get("host_hb") and details.get("all_sections"))
            self.cm_btn_guest_detail.setVisible(has_detail)
            if self.mod_card.note_lab is not None:
                if not ginfo["host_hb"]:
                    self.mod_card.note_lab.config(text=tr("房主没装 HellBox"))
                elif n_host and n_items:
                    self.mod_card.note_lab.config(text=T("房主开了 {0} 张 · 共 {1} 项修改", n_host, n_items))
                elif n_items:
                    self.mod_card.note_lab.config(text=T("房主改了 {0} 项数据", n_items))
                elif n_host:
                    self.mod_card.note_lab.config(text=T("房主开了 {0} 张", n_host))
                else:
                    self.mod_card.note_lab.config(text=tr("房主未开启"))
        else:
            self.cm_btn_guest_detail.setVisible(False)
            boss_ok = self._boss_allowed()
            # 13 人房关闭时自动取消开启中的 Boss 卡
            boss_changed = False
            if not boss_ok:
                for it in self.cm_items:
                    if it.get("enabled") and cm.needs_boss_multi(it["payload"]):
                        it["enabled"] = False
                        boss_changed = True
                if boss_changed and "--check-ui" not in sys.argv:
                    try:
                        cm.save_library(self.cm_items)
                        self._sync_cmod_live()
                    except OSError:
                        pass
            on_cnt = sum(1 for it in self.cm_items if it.get("enabled"))
            if self.mod_card.note_lab is not None:
                self.mod_card.note_lab.config(text=T("开了 {0} 张 · 共 {1} 张", on_cnt, len(self.cm_items)))
            cm_by_id = {it["id"]: it for it in self.cm_items}
            for cell in self.cm_cells:
                it = cm_by_id.get(cell.key)
                if it:
                    need_13 = cm.needs_boss_multi(it["payload"])
                    tag = "需 13 人房" if need_13 else ""
                    cell.set_state(bool(it.get("enabled")), True, tag)
        self._sync_drop_picker(guest=guest, live=live, mixed=mixed)

        # ---- 武装配置卡：客机只读 Follow vs 房主下拉
        host_better = False
        if guest:
            hp = ginfo.get("host_play") or {}
            host_better = ("better_loadout" in (hp.get("events") or ())) or bool(
                host_rule and (host_rule.get("sidearm") or host_rule.get("grenade"))
            )
            self.better_lo_follow.set_text(
                tr("原版（关）") if not ginfo["host_hb"] else (tr("房主：开") if host_better else tr("房主：关"))
            )
            for slot, _name in self.LO_NAMES:
                val = (host_rule or {}).get(slot, "")
                if val == hl.RANDOM:
                    label = tr("随机")
                elif val:
                    nm = self._lo_name(slot, val) or val
                    label = T("固定：{0}", nm)
                else:
                    label = tr("自由")
                self.lo_follows[slot].set_text(label)

        self.better_lo_toggle.setVisible(not guest)
        self.better_lo_follow.setVisible(guest)
        for slot, _name in self.LO_NAMES:
            self.lo_drops[slot].setVisible(not guest)
            self.lo_follows[slot].setVisible(guest)
        self.lo_quick_row.setVisible(not guest)
        if self.lo_quick_row.sep is not None:
            self.lo_quick_row.sep.setVisible(not guest)

        self._sync_lo_rows(guest=guest, host_better=host_better)
        if not guest:
            self._lo_sync_vars()
            self._lo_refresh_unlocks()
        lo_text, lo_color = self._lo_text(guest=guest, ginfo=ginfo, host_rule=host_rule)
        if self.lo_card.note_lab is not None:
            self.lo_card.note_lab.config(text=lo_text, fg=lo_color)

        if mixed:
            ui.lock_clickables(self.mod_card, True)
            ui.lock_clickables(self.lo_card, True)
