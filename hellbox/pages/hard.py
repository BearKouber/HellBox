"""
难度页：面向全部玩家（发行版和开发者版都显示）的敌人属性、出怪倍率与三阵营增强。
数据仍然写入 mod/data_blocks.json 与 data-live.txt（与开发者工坊共用，互不覆盖）。
"""
import ui
from pages import data_blocks as db
from pages import play_modes as pm
from pages import room_desc
from pages.base import Page
from PySide6.QtCore import Qt
from PySide6.QtWidgets import QVBoxLayout, QWidget

try:
    from i18n import T, tr
except ImportError:
    def tr(s):
        return s

    def T(template, *args, **kw):
        return template.format(*args, **kw)

VC = Qt.AlignmentFlag.AlignVCenter


def _small(text, command, kind="plain"):
    return ui.Button(None, text, command, kind=kind, font=ui.f_zh(9, True), padx=7, pady=2, shadow=2)


class HardPage(Page):
    key = "hard"
    tab = "难度"
    when = "立即生效"
    when_note = "之后刷出来的敌人按新数值 · HellBox 开着才生效 · 跟随房主"
    when_color = ui.MINT
    needs_core = True

    def build(self):
        self.data = db.load()
        self.kon_data = db.clean_kon(self.data.get("kon"))
        self.sliders = {}
        self.faction_sliders = {}
        self.cur_race = ui.Var("cyborgs")

        self.btn_reset_all = _small("全部恢复原版", self.reset_all)
        self.head_lay.addWidget(self.btn_reset_all, 0, VC)

        self.guest_banner = ui.banner("", ui.SKY)
        self.guest_row = self.view.row(self.guest_banner)
        self.guest_row.setVisible(False)

        self.mixed_banner = ui.banner("房间有普通玩家，不支持开启玩法", ui.SALMON)
        self.mixed_row = self.view.row(self.mixed_banner)
        self.mixed_row.setVisible(False)

        self.hard_cards = []
        for group, title, color, note, rows in db.HARD_GROUPS:
            card = ui.Card(self.view, "", title, fill=color, note=note)
            for row in rows:
                self._slider_row(title, card, row)
            if group == "spawn":
                self.v_dense = ui.Var(self.kon_data["dense"])
                card.row(
                    "敌人可更密集",
                    ui.Toggle(None, self.v_dense, command=self._dense_flip),
                    help="敌人能挤得更紧、扎堆冲过来（三个阵营都改）。",
                )
            self.hard_cards.append(card)
            self.view.row(card)

        self.faction_card = self._build_faction_card()
        self.hard_cards.append(self.faction_card)
        self.view.row(self.faction_card)
        self._switch_race(self.cur_race.get())
        self._update_faction_note()
        self.app.after(1500, self._guest_tick)

    def _is_mixed(self):
        return pm.room_mixed(running=bool(self.app.state.get("running")))

    def _guest_tick(self):
        if self.app.current is self and self.app.state.get("running"):
            self.sync()
        self.app.after(1500, self._guest_tick)

    def on_show(self):
        self.sync()

    def _slider_row(self, card_title, card, row):
        key, name, values, default, _what, help_text = row
        var = ui.Var(self.data["simple"].get(key, default))
        options = [(v, db.simple_label(row, v, " 原版")) for v in values]
        s = ui.StepSlider(None, options, var, width=220, text_width=90, tail=key == "spawn.limit")
        s.changed = var.get() != default
        rs = _small("还原", None)
        sp = rs.sizePolicy()
        sp.setRetainSizeWhenHidden(True)
        rs.setSizePolicy(sp)
        rs.setVisible(s.changed)

        def done(val):
            if self._is_mixed():
                self._sync_widgets_from_data()
                self.sync()
                return
            self._reload_base()
            if val == default:
                self.data["simple"].pop(key, None)
            else:
                self.data["simple"][key] = val
            s.changed = val != default
            s.update()
            rs.setVisible(s.changed)
            what = T("{0}：{1}", tr(card_title), tr(name))
            self._write(T("{0} {1}", what, dict(options)[val]))

        def reset():
            var.set(default)
            done(default)

        s.command = done
        rs.command = reset
        card.row(name, s, 6, rs, help=help_text)
        self.sliders[key] = (var, default, s, rs)

    def _build_faction_card(self):
        c = ui.Card(self.view, "", "阵营增强", fill="#ec7a60", note=" ")
        seg = ui.Segmented(
            None, [("bugs", "虫族"), ("cyborgs", "生化人"), ("illuminates", "光能者")],
            self.cur_race, command=self._switch_race,
            font=ui.f_zh(10, True), padx=9, pady=4, shadow=3,
        )
        c.row(
            "看哪个阵营", seg,
            help="三个阵营的增强各自记住，打到哪个阵营就用哪个阵营的。这里只是切换看哪一组，不会改地图。",
        )

        # ---- 生化人
        self.race_panels = {}
        cyb = QWidget()
        cyb_l = QVBoxLayout(cyb)
        cyb_l.setContentsMargins(0, 0, 0, 0)
        cyb_l.setSpacing(0)
        self._build_cyborg_rows(cyb_l)
        c.add(cyb)
        self.race_panels["cyborgs"] = cyb

        # ---- 虫族 / 光能者
        for rk in ("bugs", "illuminates"):
            w = QWidget()
            wl = QVBoxLayout(w)
            wl.setContentsMargins(0, 0, 0, 0)
            wl.setSpacing(0)
            self._build_faction_sliders(wl, rk)
            c.add(w)
            self.race_panels[rk] = w
        return c

    def _build_faction_sliders(self, lay, race):
        for spec in db.FACTION_SPECS:
            key, r, name, values, default, _units, _path, _mode, _fmt, help_text = spec
            if r != race:
                continue
            var = ui.Var(self.kon_data[key])
            options = [(v, db.faction_val_label(spec, v)) for v in values]
            s = ui.StepSlider(None, options, var, width=220, text_width=90)
            s.changed = not db.faction_is_default(spec, var.get())
            rs = _small("还原", None)
            sp = rs.sizePolicy()
            sp.setRetainSizeWhenHidden(True)
            rs.setSizePolicy(sp)
            rs.setVisible(s.changed)

            def done(val, spc=spec, k=key, nm=name, opts=options, sl=s, btn=rs):
                if self._is_mixed():
                    self._sync_widgets_from_data()
                    self.sync()
                    return
                self.kon_data[k] = val
                sl.changed = not db.faction_is_default(spc, val)
                sl.update()
                btn.setVisible(sl.changed)
                lbl = dict(opts).get(val, str(val))
                self._save_kon(T("{0}：{1}", tr(nm), lbl))

            def reset(d=default, v=var, fn=done):
                v.set(d)
                fn(d)

            s.command = done
            rs.command = reset
            self._add_panel_row(lay, name, s, 6, rs, help=help_text)
            self.faction_sliders[key] = (var, spec, s, rs)

    def _add_panel_row(self, layout, name, *controls, help=None):
        sep = QWidget()
        sep.setFixedHeight(1)
        ui.filled(sep, ui.DISABLED)
        layout.addWidget(sep)
        r = ui.HoverRow(name, help)
        r.lay.addWidget(ui.Label(name, font=ui.f_zh(11, True)), 0, VC)
        r.lay.addStretch(1)
        for item in controls:
            if isinstance(item, int):
                r.lay.addSpacing(item)
            elif item is not None:
                r.lay.addWidget(item, 0, VC)
        layout.addWidget(r)
        return r

    def _build_cyborg_rows(self, lay):
        k = self.kon_data
        self.v_tank = ui.Var(k["tank"])
        self._add_panel_row(
            lay, "坦克增强",
            ui.Toggle(None, self.v_tank, command=self._tank_flip),
            help="步兵战车更快、转得更快、80 米外就开炮，并一次放出 35 只畸形人。",
        )
        self.v_tank_cd = ui.Var(k["tank_cd"])
        cd_opts = [(v, db.kon_tank_cd_label(v)) for v in db.KON_TANK_CD_VALUES]
        self.sl_tank_cd = ui.StepSlider(None, cd_opts, self.v_tank_cd, width=220, text_width=90)
        self.sl_tank_cd.changed = k["tank_cd"] != db.KON_TANK_CD_DEFAULT
        self.btn_tank_cd = _small("还原", self._tank_cd_reset)
        sp = self.btn_tank_cd.sizePolicy()
        sp.setRetainSizeWhenHidden(True)
        self.btn_tank_cd.setSizePolicy(sp)
        self.btn_tank_cd.setVisible(self.sl_tank_cd.changed)
        self.sl_tank_cd.command = self._tank_cd_change
        self._add_panel_row(
            lay, "　坦克出兵间隔",
            self.sl_tank_cd, 6, self.btn_tank_cd,
            help="开着「坦克增强」时，坦克每隔多久放一次兵。默认 16 秒；拖动时自动打开「坦克增强」。",
        )
        self.v_tank_base = ui.Var(k["tank_base"])
        self._add_panel_row(
            lay, "增加坦克数量",
            ui.Toggle(None, self.v_tank_base, command=self._tank_base_flip),
            help="巡逻坦克同时最多 12 辆，低难度也会出。",
        )
        self.v_patrol = ui.Var(k["patrol"])
        self.dd_patrol = ui.Dropdown(None, db.KON_PATROL_MODES, self.v_patrol, command=self._patrol_change,
                                     width=13, font=ui.f_zh(9, True), shadow=2)
        self.btn_patrol = _small("还原", self._patrol_reset)
        sp2 = self.btn_patrol.sizePolicy()
        sp2.setRetainSizeWhenHidden(True)
        self.btn_patrol.setSizePolicy(sp2)
        self.btn_patrol.setVisible(k["patrol"] != "vanilla")
        self._add_panel_row(
            lay, "班长和军团",
            self.dd_patrol, 6, self.btn_patrol,
            help="班长和军团士兵的打法。非原版时巡逻发现距离翻倍、一发现就拉警报（仅近战只改军团士兵）。",
        )

    def _switch_race(self, race):
        for rk, w in self.race_panels.items():
            w.setVisible(rk == race)

    def _faction_counts(self):
        return db.faction_active_counts(self.kon_data)

    def _update_faction_note(self):
        if self.faction_card.note_lab is None:
            return
        cnt = self._faction_counts()
        self.faction_card.note_lab.config(
            text=T("已开：虫族 {0} 项 · 生化人 {1} 项 · 光能者 {2} 项", cnt["bugs"], cnt["cyborgs"], cnt["illuminates"])
        )

    # ---- 生化人回调
    def _save_kon(self, what):
        if self._is_mixed():
            self._sync_widgets_from_data()
            self.sync()
            return
        self._reload_base()
        self.data["kon"] = db.clean_kon(self.kon_data)
        self._update_faction_note()
        self._write(what)

    def _dense_flip(self):
        if self._is_mixed():
            self._sync_widgets_from_data()
            self.sync()
            return
        on = bool(self.v_dense.get())
        self.kon_data["dense"] = on
        self._save_kon(tr("敌人可更密集：已开启") if on else tr("敌人可更密集：已恢复原版"))

    def _tank_flip(self):
        if self._is_mixed():
            self._sync_widgets_from_data()
            self.sync()
            return
        on = bool(self.v_tank.get())
        self.kon_data["tank"] = on
        if on:
            self._save_kon(T("坦克出兵增强：已开启（{0}）", db.kon_tank_cd_label(self.kon_data["tank_cd"], "")))
        else:
            self._save_kon(tr("坦克出兵增强：已恢复原版"))

    def _tank_cd_change(self, val):
        if self._is_mixed():
            self._sync_widgets_from_data()
            self.sync()
            return
        self.kon_data["tank_cd"] = int(val)
        self.sl_tank_cd.changed = int(val) != db.KON_TANK_CD_DEFAULT
        self.sl_tank_cd.update()
        self.btn_tank_cd.setVisible(self.sl_tank_cd.changed)
        if not self.kon_data["tank"]:
            self.kon_data["tank"] = True
            self.v_tank.set(True)
        self._save_kon(T("坦克出兵频率：{0}", db.kon_tank_cd_label(val, "")))

    def _tank_cd_reset(self):
        if self._is_mixed():
            self._sync_widgets_from_data()
            self.sync()
            return
        self.v_tank_cd.set(db.KON_TANK_CD_DEFAULT)
        self.kon_data["tank_cd"] = db.KON_TANK_CD_DEFAULT
        self.sl_tank_cd.changed = False
        self.sl_tank_cd.update()
        self.btn_tank_cd.setVisible(False)
        self._save_kon(T("坦克出兵频率：{0}", db.kon_tank_cd_label(db.KON_TANK_CD_DEFAULT, "")))

    def _tank_base_flip(self):
        if self._is_mixed():
            self._sync_widgets_from_data()
            self.sync()
            return
        on = bool(self.v_tank_base.get())
        self.kon_data["tank_base"] = on
        self._save_kon(tr("增加坦克数量：已开启") if on else tr("增加坦克数量：已恢复原版"))

    def _patrol_change(self, val):
        if self._is_mixed():
            self._sync_widgets_from_data()
            self.sync()
            return
        self.kon_data["patrol"] = val
        self.btn_patrol.setVisible(val != "vanilla")
        self._save_kon(T("班长和军团增强：{0}", tr(db.KON_PATROL_LABEL.get(val, val))))

    def _patrol_reset(self):
        if self._is_mixed():
            self._sync_widgets_from_data()
            self.sync()
            return
        self.v_patrol.set("vanilla")
        self._patrol_change("vanilla")

    def reset_all(self):
        if self._is_mixed():
            self.sync()
            return
        self._reload_base()
        if not db.shown_simple(self.data) and not db.has_kon(self.data):
            self.app.say("已经全是原版了。", "info")
            return
        self.data["simple"] = {k: v for k, v in self.data["simple"].items() if k not in db.HARD_ROWS}
        self.kon_data = db.clean_kon(None)
        self.data["kon"] = dict(self.kon_data)
        self._sync_widgets_from_data()
        self._write(tr("全部恢复原版"))

    def _sync_widgets_from_data(self):
        for key, (var, default, s, rs) in self.sliders.items():
            val = self.data["simple"].get(key, default)
            if var.get() != val:
                var.set(val)
            s.changed = val != default
            s.update()
            rs.setVisible(s.changed)
        k = self.kon_data
        for var, val in ((self.v_dense, k["dense"]), (self.v_tank, k["tank"]),
                         (self.v_tank_cd, k["tank_cd"]), (self.v_tank_base, k["tank_base"]),
                         (self.v_patrol, k["patrol"])):
            if var.get() != val:
                var.set(val)
        self.sl_tank_cd.changed = k["tank_cd"] != db.KON_TANK_CD_DEFAULT
        self.sl_tank_cd.update()
        self.btn_tank_cd.setVisible(self.sl_tank_cd.changed)
        self.btn_patrol.setVisible(k["patrol"] != "vanilla")
        for key, (var, spec, s, rs) in self.faction_sliders.items():
            val = k[key]
            if var.get() != val:
                var.set(val)
            s.changed = not db.faction_is_default(spec, val)
            s.update()
            rs.setVisible(s.changed)
        self._update_faction_note()

    def _reload_base(self):
        """从磁盘同步工坊/其他页改过的 blocks/live/mods/bindings，避免保存时互盖。"""
        disk = db.load()
        for k in ("blocks", "live", "mods", "bindings", "veh", "seq"):
            self.data[k] = disk[k]

    def _write(self, what):
        try:
            db.write_live(self.data)
        except OSError as e:
            self.app.say(T("写不进数据文件：{0}", e), "err")
            return
        data_page = next((p for p in getattr(self.app, "pages", ()) if p.key == "data"), None)
        if data_page is not None and isinstance(getattr(data_page, "data", None), dict):
            data_page.data["simple"] = dict(self.data["simple"])
            data_page.data["kon"] = dict(self.data["kon"])
            data_page.data["seq"] = self.data["seq"]
            if hasattr(data_page, "refresh"):
                data_page.refresh()
        room_desc.refresh()
        running = self.app.state.get("running")
        self.app.say(what + (tr("，游戏内立即生效。") if running else tr("，下次开游戏 / 进地图生效。")), "ok")

    def sync(self):
        self.sync_core()
        running = bool(self.app.state.get("running"))
        ginfo = pm.guest_info(running=running)
        guest = ginfo["guest"]
        mixed = self._is_mixed()
        inherit = (not guest) and pm.room_inherit(running=running)
        self.guest_row.setVisible(guest or inherit)
        self.mixed_row.setVisible(mixed)
        if mixed:
            self.mixed_banner.lab.config(text=pm.mixed_text(running=running))
        self.btn_reset_all.setVisible(not guest)
        if inherit:
            self.guest_banner.lab.config(text=tr(pm.INHERIT_TEXT))
        elif guest:
            hname = ginfo["host_name"]
            if hname:
                txt = T("你在「{0}」的房间：敌人的属性、出怪和阵营增强由房主决定。你自己的设置都没丢，回到自己当房主时照旧。", hname)
            else:
                txt = tr("你在别人的房间：敌人的属性、出怪和阵营增强由房主决定。你自己的设置都没丢，回到自己当房主时照旧。")
            self.guest_banner.lab.config(text=txt)
        self._update_faction_note()
        for card in self.hard_cards:
            ui.lock_clickables(card, mixed)
        ui.lock_clickables(self.btn_reset_all, mixed)
