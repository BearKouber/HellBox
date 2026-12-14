"""
Mod 页：常驻的游戏内小功能（任务中、飞船、Bug 修复）。星图已迁入「选图」，好友/语音/状态栏已迁入「联机」。
"""
import build
import hellbox_options as options
import ui
from pages import play_modes as pm
from pages.base import Page
from pages.hop_rows import HopRows
from pages.options_widgets import apply
try:
    from i18n import T, tr
except ImportError:
    def tr(s):
        return s

    def T(template, *args, **kw):
        return template.format(*args, **kw)

LHGRZR = "来自 Lhgrzr"
HALFSUGAR = "来自 半糖（HalfSugar）"
OCT = "来自 Oct0pu5"
DOGGO_OCT = "来自 SomeDoggo & Oct0pu5"
DH_YIELD = "此项已由 DH 提供"
QOL_BASED = "借鉴 QoL Mod"

DROP_KEYS = list(options.DROP_KEYS.items())
DROP_FIRST = list(options.DROP_FIRST.items())
SUPPLY_KEYS = list(options.SUPPLY_KEYS.items())

ROW_NAMES = {}


class ModPage(Page):
    key = "mod"
    tab = "Mod"
    when = "立即生效"
    when_note = "游戏开着也能改"
    needs_core = True

    FIX_KEYS = ("noslide", "spawn_inside", "seat_exit_fix", "pod_exit_fix", "ime_fix", "dh_qol_fix")

    def build(self):
        cfg = options.load()
        self.controls = []
        self.flags = {}
        self.dh_rows = {}
        self.follow_widgets = {}

        VC = ui.Qt.AlignmentFlag.AlignVCenter

        self.guest_banner = ui.banner("", ui.SKY)
        self.guest_row = self.view.row(self.guest_banner)
        self.guest_row.setVisible(False)

        self.obs_card = ui.Box(None, fill=ui.SKY, border=2, shadow=4, pad=(14, 10, 14, 10))
        self.obs_card.lay.addWidget(ui.Label("游戏里也装着 Obsidian，两边一起用", font=ui.f_zh(10, True)))
        self.obs_text = ui.Label("", font=ui.f_zh(9), wrap=True)
        self.obs_card.lay.addWidget(self.obs_text)
        self.obs_row = self.view.row(self.obs_card)
        self.obs_row.setVisible(False)
        self.obs_key = None

        mission = ui.Card(self.view, "MISSION", "任务中", fill=ui.SALMON)
        self.carry_on = ui.Var(build.get_carry_vehicle())
        self.carry_toggle = self._ctl(ui.Toggle(None, self.carry_on, command=self.apply_carry))
        self._row(mission, "带箱子上车", "搬箱子时对着载具按 E，能带着箱子上车。下车后箱子会卡在手上，到传送带前可交互放下。",
                  note=ui.tags("host"), toggle=self.carry_toggle, follow_key="carry")
        self.drop_key = ui.Var(cfg["drop_key"] if cfg["drop_key"] in options.DROP_KEYS else "x")
        self.seg_drop = self._ctl(ui.Segmented(None, DROP_KEYS, self.drop_key, command=self.set_drop_key,
                                               font=ui.f_zh(9, True), padx=7, pady=2, shadow=2))
        self.drop_first = ui.Var(cfg["drop_first"] if cfg["drop_first"] in options.DROP_FIRST else "")
        self.drop_first_drop = self._ctl(ui.Dropdown(None, DROP_FIRST, self.drop_first, command=self.set_drop_first,
                                                     width=7, font=ui.f_zh(9, True), shadow=2))
        self._row(mission, "丢支援装备",
                  "房主定开不开；开着时每人用自己选的键。键盘按选好的键、手柄按住交互键（A）0.6 秒，丢下支援武器或背包。右边下拉：同时有武器和背包时先丢哪个。",
                  note=ui.tags("host"), extras=(self.seg_drop, self.drop_first_drop), flag="drop", follow_key="drop")
        self.supply_key = ui.Var(cfg["supply_key"] if cfg["supply_key"] in options.SUPPLY_KEYS else "5")
        self.seg_supply = self._ctl(ui.Segmented(None, SUPPLY_KEYS, self.supply_key, command=self.set_supply_key,
                                                 font=ui.f_zh(9, True), padx=7, pady=2, shadow=2))
        self._row(mission, "补给背包自己用",
                  "背着补给背包时随时给自己补一次弹药，背包少一格。键盘按右边选的数字键，手柄按住换弹键（RB）0.6 秒。房主定开不开，按键按你自己的。",
                  note=ui.tags("host"), extras=(self.seg_supply,), flag="supply", credit=LHGRZR, follow_key="supply")
        h = self.hop = HopRows(self)
        h.toggle(mission, "bolt_reload", "单发换弹自动装填",
                 "适配 M2016「建构」与 SG-8「制裁者」，不用按 R：打一发、松开开火就自动补一发，弹仓总是满的或只少一发。"
                 "按着开火时不装；翻滚、近战、切枪等可打断装填，打断结束后立即继续补弹。不改装填速度和弹药。",
                 credit=HALFSUGAR, note=ui.tags("self"))
        self._dh_row(mission, "自动定位任务位置",
                     "黄色问号表示的未定位目标一开局就显示在地图上。跟随房主。",
                     "dh_hidden", OCT, tag="host", follow_key="dh_hidden")
        self._row(mission, "战备输入优化",
                  "键盘输完战备指令后，最后按的那个方向键不会再让潜兵走一步，要松开再按才走（和输任务指令一样）。手柄的战备指令在十字键上，本来就没有这个问题。",
                  note=ui.tags("self"), flag="strat_nostep")
        self.view.row(mission)

        ship = ui.Card(self.view, "SHIP", "飞船", fill=ui.YELLOW)
        self._row(ship, "过场加速", "结算、进图、星球扫描等过场按 5 倍速播放，跳过片头。",
                  note=ui.Label("×5", font=ui.f_mono(9, True), fg=ui.MUTED), flag="speed", credit=QOL_BASED)
        self.view.row(ship)

        fix = ui.Card(self.view, "FIX", "Bug 修复", fill=ui.MINT)
        self.btn_fix_all = self._ctl(ui.Button(None, "推荐：全开", self._enable_all_fixes, kind="accent",
                                               font=ui.f_zh(9, True), padx=7, pady=2, shadow=2))
        fix.head_lay.addWidget(self.btn_fix_all, 0, VC)
        self._row(fix, "冲刺换弹不往前滑", "原版冲刺中换弹会锁着方向往前冲一段。启用后换弹时松开摇杆 / 方向键就停。",
                  flag="noslide")
        self._row(fix, "出生地优化", "怪不刷到图外和墙里；复活离墙和地图边至少 5 米，落到外面或太贴边就往里拉。",
                  flag="spawn_inside")
        self._row(fix, "下车防穿地", "修复载具停在斜坡、洼地或台阶边缘时，下车点落在地表碰撞网格下方导致直接掉穿地图的问题。",
                  flag="seat_exit_fix")
        self._row(fix, "飞船出舱防卡", "修复原版在飞船上从出发舱出来后偶尔卡在舱门口、只能原地转不能走的问题。",
                  flag="pod_exit_fix", credit=HALFSUGAR)
        self._row(fix, "聊天输入法防闪退", "修复原版用中文输入法在聊天框打字可能闪退的问题。",
                  flag="ime_fix", credit=HALFSUGAR)
        self._dh_row(fix, "配合 QoL 的两处修正",
                     "只在游戏里装了 QoL Mod 时有用：结算、星球奖励界面的名字照 QoL「名字用聊天字体」的设置；"
                     "QoL 的选项名不再显示成「LOC:……」，统一装进 MOD SETTINGS 列表。",
                     "dh_qol_fix", DOGGO_OCT)
        self.view.row(fix)
        self.app.after(1500, self._guest_tick)

    def _guest_tick(self):
        if self.app.current is self and self.app.state.get("running"):
            self.sync()
        self.app.after(1500, self._guest_tick)

    def on_show(self):
        self.sync()

    def _ctl(self, w):
        self.controls.append(w)
        return w

    def _row(self, card, title, help_text, note=None, extras=(), toggle=None, flag=None, credit=None, follow_key=None):
        if flag:
            self.flags[flag] = ui.Var(options.load()[flag])
            toggle = self._ctl(ui.Toggle(None, self.flags[flag], command=lambda: self._flag(flag)))
        items = []
        for x in extras:
            items += [x, 6]
        if toggle is None:
            gap = ui.QWidget()
            gap.setFixedSize(73, 1)
            toggle = gap
        items.append(toggle)
        if follow_key:
            fl = ui.Follow("房主：关")
            fl.setVisible(False)
            items.append(fl)
            self.follow_widgets[follow_key] = (toggle, fl)
        return card.row(title, *items, help=help_text, sub=note, credit=credit)

    def _dh_row(self, card, title, help_text, flag, credit, extras=(), tag=None, follow_key=None):
        note = ui.Label("", font=ui.f_zh(9), fg=ui.MUTED)
        note.setVisible(False)
        if tag:
            sub, sl = ui.hbox(spacing=6)
            sl.addWidget(ui.Scope(tag), 0, ui.Qt.AlignmentFlag.AlignVCenter)
            sl.addWidget(note, 0, ui.Qt.AlignmentFlag.AlignVCenter)
        else:
            sub = note
        self._row(card, title, help_text, note=sub, extras=extras, flag=flag, credit=credit, follow_key=follow_key)
        self.dh_rows[flag] = (self.controls[-1], note)

    def _flag(self, key):
        apply(self.app, {key: bool(self.flags[key].get())})

    def _enable_all_fixes(self):
        dh = build.dive_harder_on()
        changes = {k: True for k in self.FIX_KEYS if not (dh and k in self.dh_rows)}
        if changes:
            apply(self.app, changes)

    def set_drop_key(self, value):
        apply(self.app, {"drop_key": value})

    def set_drop_first(self, value):
        apply(self.app, {"drop_first": value})

    def set_supply_key(self, value):
        apply(self.app, {"supply_key": value})

    def apply_carry(self):
        on = self.carry_on.get()

        def action():
            build.set_carry_vehicle(on)
            build.write_live_options()
            word = tr("打开") if on else tr("关闭")
            if build.game_running():
                return T("带箱子上车已{0}，游戏内立即生效。", word)
            return T('带箱子上车已{0}。', word)

        self.app.run(action)

    def _sync_obsidian(self):
        try:
            import obsidian_compat
            st = obsidian_compat.state()
        except Exception:
            st = {"deployed": False, "mods": {}}
        key = (st["deployed"], tuple(sorted((k, tuple(sorted(v.items()))) for k, v in st["mods"].items())))
        if key == self.obs_key:
            return
        self.obs_key = key
        if not st["deployed"]:
            self.obs_row.setVisible(False)
            return

        def work():
            import obsidian_compat
            given = obsidian_compat.yields()
            lines = [T("HellBox 的补丁和 Obsidian 的放在一起，互不干扰。")]
            if given:
                lines.append(T("HellBox 这几项让给 Obsidian：{0}",
                               "、".join(T("{0}（Obsidian已开启 {1}）", tr(ROW_NAMES.get(k, k)), v) for k, v in given.items())))
            lines += obsidian_compat.notes()
            return "\n".join("· " + x for x in lines)

        def done(ok, text):
            if ok:
                self.obs_text.config(text=text)
                self.obs_row.setVisible(True)

        self.app.bg(work, done)

    def sync(self):
        live = not self.app.busy
        self.sync_core()
        self._sync_obsidian()
        for w in self.controls:
            w.set_enabled(live)
        self.hop.sync(live)
        if self.app.busy:
            return
        cfg = options.load()
        for key, var in self.flags.items():
            if var.get() != cfg[key]:
                var.set(cfg[key])
        if self.carry_on.get() != build.get_carry_vehicle():
            self.carry_on.set(build.get_carry_vehicle())
        ginfo = pm.guest_info(running=bool(self.app.state.get("running")))
        guest = ginfo["guest"]
        self.guest_row.setVisible(guest)
        if guest:
            hname = ginfo["host_name"]
            if hname:
                txt = T("你在「{0}」的房间：标着「跟随房主」的 4 项照房主的开 / 关，只能看；按键、先丢哪个和标着「只影响自己」的项仍是你自己选。", hname)
            else:
                txt = tr("你在别人的房间：标着「跟随房主」的 4 项照房主的开 / 关，只能看；按键、先丢哪个和标着「只影响自己」的项仍是你自己选。")
            self.guest_banner.lab.config(text=txt)
        fl_map = ginfo["follow"] if (guest and ginfo["host_hb"]) else {}
        for fkey, (tog, flw) in self.follow_widgets.items():
            tog.setVisible(not guest)
            flw.setVisible(guest)
            if guest:
                if not ginfo["host_hb"]:
                    flw.set_text(tr("原版（关）"))
                else:
                    flw.set_text(tr("房主：开") if fl_map.get(fkey) else tr("房主：关"))

        eff_drop = bool(fl_map.get("drop")) if guest else bool(cfg["drop"])
        eff_supply = bool(fl_map.get("supply")) if guest else bool(cfg["supply"])
        drop_key = cfg["drop_key"] if cfg["drop_key"] in options.DROP_KEYS else "x"
        if self.drop_key.get() != drop_key:
            self.drop_key.set(drop_key)
        self.seg_drop.set_enabled(live and eff_drop)
        drop_first = cfg["drop_first"] if cfg["drop_first"] in options.DROP_FIRST else ""
        if self.drop_first.get() != drop_first:
            self.drop_first.set(drop_first)
        self.drop_first_drop.set_enabled(live and eff_drop)
        supply_key = cfg["supply_key"] if cfg["supply_key"] in options.SUPPLY_KEYS else "5"
        if self.supply_key.get() != supply_key:
            self.supply_key.set(supply_key)
        self.seg_supply.set_enabled(live and eff_supply)
        dh = build.dive_harder_on()
        for key, (toggle, note) in self.dh_rows.items():
            if dh:
                toggle.set_enabled(False)
            text = tr(DH_YIELD) if dh else ""
            if note.text() != text:
                note.config(text=text)
                note.setVisible(bool(text))
