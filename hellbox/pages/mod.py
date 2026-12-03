"""
功能页：HellBox 装进游戏的各个小功能，按用途分组显示，鼠标悬停时底栏显示说明。
"""
import build
import hellbox_hop as hop
import hellbox_options as options
import ui
from pages import profile_feed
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

POLL_MS = 2000
LHGRZR = "来自 Lhgrzr"
HALFSUGAR = "来自 半糖（HalfSugar）"
OCT = "来自 Oct0pu5"
DOGGO_OCT = "来自 SomeDoggo & Oct0pu5"
DH_YIELD = "此项已由 DH 提供"
QOL_BASED = "借鉴 QoL Mod"  # 2026-11-23 用户：过场加速写回来，「标注是借鉴qol并需要给跟qol兼容」
SPEED_OPTIONS = [(n, f"×{n}") for n in options.SPEEDS]

# 2026-11-23 V1.06：解锁战线三选一（build.FRONT_MODES）；保卫超级地球再选种族
FRONT_OPTIONS = [("", "关"), ("1", "普通星区"), ("home", "进攻母星"), ("se", "保卫超级地球")]
SE_RACES = [("1", "虫族"), ("2", "生化人"), ("3", "光能者")]

STRIKE_OPTIONS = [("", "原版"), ("0", "0 个"), ("33", "1 个"), ("66", "2 个"), ("100", "3 个")]
REFRESH_KEYS = [(k, v) for k, v in options.ACTIONS.items() if k]
DROP_KEYS = list(options.DROP_KEYS.items())
DROP_FIRST = list(options.DROP_FIRST.items())
SUPPLY_KEYS = list(options.SUPPLY_KEYS.items())


def _strike_value():
    g = build.get_genocide()
    s = "" if g is None else str(g)
    return s if s in dict(STRIKE_OPTIONS) else ""


ROW_NAMES = {}


class ModPage(Page):
    key = "mod"
    tab = "功能"
    when = "立即生效 · 游戏运行时也能修改"

    def build(self):
        cfg = options.load()
        self.controls = []
        self.flags = {}
        self.live_actions = None
        self.dh_rows = {}
        self.reading_actions = False

        VC = ui.Qt.AlignmentFlag.AlignVCenter
        self._master_inited = False
        self.master_on = ui.Var(False)
        self.master_toggle = self._ctl(ui.Toggle(None, self.master_on, command=self._toggle_all))
        self.head_lay.addWidget(ui.Label("总开关", font=ui.f_zh(10, True)), 0, VC)
        self.head_lay.addSpacing(4)
        self.head_lay.addWidget(ui.Help("一键开启或关闭本页所有开关（不锁定，开启后仍可单独关闭某项；可再次关闭/打开以全关或全开）。"), 0, VC)
        self.head_lay.addSpacing(8)
        self.head_lay.addWidget(self.master_toggle, 0, VC)

        self.off_card = ui.Box(None, fill=ui.SALMON, border=2, shadow=4, pad=(14, 10, 14, 10), vertical=False)
        self.off_card.lay.addWidget(ui.Label("「核心」未开启，本页功能不可用。", font=ui.f_zh(10, True)), 0,
                                    ui.Qt.AlignmentFlag.AlignVCenter)
        self.off_card.lay.addStretch(1)
        self.off_card.lay.addWidget(ui.Button(None, "去「关于」打开", lambda: self.app.show_page("about"),
                                              font=ui.f_zh(9, True), padx=9, pady=2, shadow=2), 0,
                                    ui.Qt.AlignmentFlag.AlignVCenter)
        self.off_row = self.view.row(self.off_card)

        self.obs_card = ui.Box(None, fill=ui.SKY, border=2, shadow=4, pad=(14, 10, 14, 10))
        self.obs_card.lay.addWidget(ui.Label("游戏里也装着 Obsidian，两边一起用", font=ui.f_zh(10, True)))
        self.obs_text = ui.Label("", font=ui.f_zh(9), wrap=True)
        self.obs_card.lay.addWidget(self.obs_text)
        self.obs_row = self.view.row(self.obs_card)
        self.obs_row.setVisible(False)
        self.obs_key = None

        self.st = None
        self.reading = False
        mission = ui.Card(self.view, "MISSION", "任务中", fill=ui.SALMON)
        self.carry_on = ui.Var(build.get_carry_vehicle())
        self.carry_toggle = self._ctl(ui.Toggle(None, self.carry_on, command=self.apply_carry))
        self._row(mission, "带箱子上车", "搬箱子时对着载具按 E，能带着箱子上车。下车后箱子会卡在手上，到传送带前可交互放下。",
                  toggle=self.carry_toggle)
        self.drop_key = ui.Var(cfg["drop_key"] if cfg["drop_key"] in options.DROP_KEYS else "x")
        self.seg_drop = self._ctl(ui.Segmented(None, DROP_KEYS, self.drop_key, command=self.set_drop_key,
                                               font=ui.f_zh(9, True), padx=7, pady=2, shadow=2))
        self._row(mission, "丢支援装备", "丢下支援武器或背包：键盘按右边选的键，手柄按住交互键（A）0.6 秒。丢下的东西队友也能捡。",
                  extras=(self.seg_drop,), flag="drop")
        self.drop_first = ui.Var(cfg["drop_first"] if cfg["drop_first"] in options.DROP_FIRST else "")
        self.seg_drop_first = self._ctl(ui.Segmented(None, DROP_FIRST, self.drop_first, command=self.set_drop_first,
                                                     font=ui.f_zh(9, True), padx=7, pady=2, shadow=2))
        self._row(mission, "先丢哪个", "看手上：优先丢手持装备。",
                  extras=(self.seg_drop_first,))
        self.supply_key = ui.Var(cfg["supply_key"] if cfg["supply_key"] in options.SUPPLY_KEYS else "5")
        self.seg_supply = self._ctl(ui.Segmented(None, SUPPLY_KEYS, self.supply_key, command=self.set_supply_key,
                                                 font=ui.f_zh(9, True), padx=7, pady=2, shadow=2))
        self._row(mission, "补给背包自己用", "背着补给背包时随时给自己补一次弹药，背包少一格。键盘按右边选的数字键，"
                                       "手柄按住换弹键（RB）0.6 秒。",
                  extras=(self.seg_supply,), flag="supply", credit=LHGRZR)
        # 「隐藏样本描边」「HUD 显示延迟」2026-11-26 用户要求挪到「显示」页
        h = self.hop = HopRows(self)
        # 2026-11-28 用户改：不用按 R，打一发自动补一发（开关名还是 bolt_reload，设置沿用）
        h.toggle(mission, "bolt_reload", "建构自动装填", "M2016 “建构” 不用按 R：打一发、松开开火就自动补一发，弹仓总是满的或只少一发。"
                 "按着开火时不装；正在装的这一发开枪打断不了（翻滚、冲刺、切枪可以）。不改装填速度和弹药。", credit=HALFSUGAR)
        self._dh_row(mission, "自动定位任务位置", "黄色问号表示的未定位目标一开局就显示在地图上。当客机时：房主也装了 HellBox（或开着分屏）才生效。", "dh_hidden", OCT)
        mission.add(ui.text(mission.body, "带箱子上车、丢支援装备、补给背包自己用、自动定位任务位置、分屏：当客机时，"
                                          "跟随房主（房主装了 HellBox 或开着分屏时生效）；自己当房主、单机、本机多人照常用。",
                            muted=True, size=9), top=8)
        self.view.row(mission)

        ship = ui.Card(self.view, "SHIP", "星图和飞船", fill=ui.YELLOW)
        self.flags["refresh"] = ui.Var(cfg["refresh"])
        self.refresh_key = ui.Var(cfg["action"] or "reload")
        self.seg_key = self._ctl(ui.Segmented(None, REFRESH_KEYS, self.refresh_key, command=self.set_key,
                                              font=ui.f_zh(9, True), padx=7, pady=2, shadow=2))
        self.btn_refresh = self._ctl(ui.Button(None, "全部刷新", self.refresh_now, font=ui.f_zh(9, True),
                                               padx=7, pady=2, shadow=2))
        self.key_hint = ui.Label("", font=ui.f_zh(9), fg=ui.BAD)
        self._row(ship, "刷新星球", "在选择星球界面按选好的键换一批星球（要当房主，刷掉的星球没打完的进度会清掉）；光标在母星 / 超级地球这种事件星上时，只重抽这颗星的任务。「全部刷新」三个阵营一起刷，事件星也重抽。",
                  note=self.key_hint, extras=(self.seg_key, self.btn_refresh), flag="refresh")
        self.strike = ui.Var(_strike_value())
        self.seg_strike = self._ctl(ui.Segmented(None, STRIKE_OPTIONS, self.strike, command=self.set_strike,
                                                 font=ui.f_zh(9, True), padx=7, pady=2, shadow=2))
        self._row(ship, "报复关数量", "每颗星球固定带几个报复关（母星 / 超级地球这种事件星的 5 关也算，难度 3 那关不会是报复关）。只影响之后新出的星球，想马上生效就刷新星球。原版：难度 4 以上每颗 33% 带 1 个。",
                  extras=(self.seg_strike,))
        self.speed = ui.Var(cfg["speed_factor"] if cfg["speed_factor"] in options.SPEEDS else 3)
        self.seg_speed = self._ctl(ui.Segmented(None, SPEED_OPTIONS, self.speed, command=self.set_speed,
                                                font=ui.f_zh(9, True), padx=7, pady=2, shadow=2))
        self._row(ship, "过场加速", "加速结算、进图、星球扫描等过场动画速度，跳过游戏片头。",
                  extras=(self.seg_speed,), flag="speed", credit=QOL_BASED)
        # 2026-11-22 用户定：解锁其他战线发布版也有（以前只有自用版）
        mode = build.get_front_mode()
        self.front_mode = ui.Var("se" if mode.startswith("se") else mode)
        self.se_race = ui.Var(mode[2:] if mode.startswith("se") else "1")
        self.seg_front = self._ctl(ui.Segmented(None, FRONT_OPTIONS, self.front_mode, command=self.set_front,
                                                font=ui.f_zh(9, True), padx=7, pady=2, shadow=2))
        self.seg_se = self._ctl(ui.Segmented(None, SE_RACES, self.se_race, command=self.set_front,
                                             font=ui.f_zh(9, True), padx=7, pady=2, shadow=2))
        self._row(ship, "解锁其他战线", "未开放的战线也能选。进攻母星 / 保卫超级地球是本机任务，不算进银河战争。退出战役地图再进一次生效。",
                  extras=(self.seg_front, self.seg_se))
        self.view.row(ship)

        coop = ui.Card(self.view, "COOP", "联机和操作", fill=ui.SKY)
        self.cf_on = ui.Var(build.get_commend_friends())
        self.cf_toggle = self._ctl(ui.Toggle(None, self.cf_on, command=self.apply_commend))
        self.cf_left = ui.Label("", font=ui.f_zh(9), fg=ui.MUTED)
        self._row(coop, "给好友点赞", "游戏里右键 Steam 好友也能点赞。每周 10 次。",
                  note=self.cf_left, toggle=self.cf_toggle)
        # 2026-11-26 用户要：战备输入优化，默认关（原版）
        self._row(coop, "战备输入优化", "键盘输完战备指令后，最后按的那个方向键不会再让潜兵走一步，要松开再按才走（和输任务指令一样）。"
                                    "手柄的战备指令在十字键上，本来就没有这个问题。",
                  flag="strat_nostep")
        self._dh_row(coop, "好友列表自动刷新", "多人界面切到「好友」马上刷新一次。", "dh_friends", OCT)
        self.view.row(coop)

        fix = ui.Card(self.view, "FIX", "Bug 修复", fill=ui.MINT)
        self._row(fix, "冲刺时换弹不往前滑", "原版冲刺中换弹会锁着方向往前冲一段。启用后换弹时松开摇杆 / 方向键就停。",
                  flag="noslide")
        # 2026-11-26 用户要：出生地优化（刷怪和复活不出图，一个开关），默认关（原版）
        # 2026-11-27 用户：说明去掉「贴着墙的照留」，写复活离墙 5 米（11-26 深夜改的 WALL_GAP）
        self._row(fix, "出生地优化", "原版刷怪和复活都不看在不在地图里：怪偶尔刷到图外、卡进边上的墙里，复活偶尔落到地图外面（比如报复关围墙外）。"
                                 "启用后刷怪不用图外和墙后面的位置；复活落点和墙、地图边至少隔 5 米，落到外面或太贴边就往里拉。"
                                 "怎么刷、刷几只照原版。刷怪由房主决定；当客机时只在有 MOD 的房间管自己的复活。",
                  flag="spawn_inside")
        self._row(fix, "下车防穿地", "修复载具停在斜坡、洼地或台阶边缘时，下车点落在地表碰撞网格下方导致直接掉穿地图的问题。"
                                 "仅当脚下本来有实心地面时将落点抬回地表；若车门探出悬崖外、下方本来无地面，仍照原版掉下去。"
                                 "对载具归属方及本机下车均生效，无 HellBox 的队友照常同玩。",
                  flag="seat_exit_fix")
        # 2026-12-02 用户要：半糖的飞船出舱防卡（只拿这一项），修卡死默认开
        self._row(fix, "飞船出舱防卡", "修复原版在飞船上从出发舱出来后偶尔卡在舱门口、只能原地转不能走的问题。"
                                   "出舱动画超过正常时长 3 秒还没结束，就替原版收尾，之后照原版走。只管本机自己的角色。",
                  flag="pod_exit_fix", credit=HALFSUGAR)
        self._row(fix, "聊天输入法防闪退", "修复原版用中文输入法在聊天框打字可能闪退的问题。",
                  flag="ime_fix", credit=HALFSUGAR)
        self._dh_row(fix, "配合 QoL 的两处修正", "只在游戏里装了 QoL Mod 时有用：结算、星球奖励界面的名字照 QoL「名字用聊天字体」的设置；"
                                              "QoL 的选项名不再显示成「LOC:……」，统一装进 MOD SETTINGS 列表。",
                     "dh_qol_fix", DOGGO_OCT)
        self.view.row(fix)
        self.app.after(300, self._tick)

    # ------------------------------------------------------------ 小工具
    def _ctl(self, w):
        self.controls.append(w)
        return w

    def _row(self, card, title, help_text, note=None, extras=(), toggle=None, flag=None, first=False, credit=None):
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
        return card.row(title, *items, help=help_text, sub=note, credit=credit)

    def _dh_row(self, card, title, help_text, flag, credit, extras=()):
        note = ui.Label("", font=ui.f_zh(9), fg=ui.MUTED)
        self._row(card, title, help_text, note=note, extras=extras, flag=flag, credit=credit)
        self.dh_rows[flag] = (self.controls[-1], note)
        note.setVisible(False)

    def _flag(self, key):
        apply(self.app, {key: bool(self.flags[key].get())})

    def _toggle_states(self, cfg, dh):
        hcfg = hop.load()
        given = hop.yielded()
        states = [bool(build.get_carry_vehicle()), bool(build.get_commend_friends())]
        for k in self.flags:
            if not (dh and k in self.dh_rows):
                states.append(bool(cfg[k]))
        for k in self.hop.toggles:
            if k not in given:
                states.append(bool(hcfg[k]))
        return states

    def _toggle_all(self):
        want = bool(self.master_on.get())
        dh = build.dive_harder_on()
        given = hop.yielded()
        opt_changes = {k: want for k in self.flags if not (dh and k in self.dh_rows)}
        hop_changes = {k: want for k in self.hop.toggles if k not in given}

        def action():
            build.set_carry_vehicle(want)
            build.set_commend_friends(want)
            if opt_changes:
                options.save(opt_changes)
            if hop_changes:
                hop.save(hop_changes)
            build.write_live_options()
            if build.game_running():
                return "已全部打开（游戏内立即生效）。" if want else "已全部关闭（游戏内立即生效）。"
            if build.status() in ("on", "old"):
                return "已全部打开，下次进游戏生效。" if want else "已全部关闭，下次进游戏生效。"
            return "已保存，打开「核心」开关时一起装。"

        self.app.run(action)

    # ------------------------------------------------------------ 刷新星球 / 报复关 / 丢装备 / 补给键
    def set_key(self, value):
        apply(self.app, {"action": value})

    def set_drop_key(self, value):
        apply(self.app, {"drop_key": value})

    def set_drop_first(self, value):
        apply(self.app, {"drop_first": value})

    def set_supply_key(self, value):
        apply(self.app, {"supply_key": value})

    def set_speed(self, value):
        apply(self.app, {"speed_factor": int(value)})

    def refresh_now(self):
        from room_name_live import MAGIC_REFRESH, live_set

        def action():
            if not build.game_running():
                raise RuntimeError("刷新星球需要在游戏运行时点击（在飞船中，未进入任务）。")
            live_set("", magic=MAGIC_REFRESH)
            return "已刷新：战役地图打开时立即更换一批新星球；未打开则下次打开地图时更换。"

        self.app.run(action)

    def set_front(self, _value=None):
        mode = self.front_mode.get()
        if mode == "se":
            mode = "se" + (self.se_race.get() or "1")
        self._campaign(lambda: build.set_front_mode(mode))

    def set_strike(self, value):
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
        return tuple(a for a in text.split(",") if a and a in options.ACTIONS)

    def _got_actions(self, ok, result):
        self.reading_actions = False
        if ok and result is not None:
            self.live_actions = result
        self.sync()

    # ------------------------------------------------------------ 带箱子上车 / 点赞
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

    def _tick(self):
        running = self.app.state["running"]
        if self.app.current is self and running and not self.reading:
            self.reading = True
            self.app.bg(profile_feed.read, self._got)
        elif not running:
            self._show_cf(None)
        if self.app.current is self and running and not self.reading_actions:
            self.reading_actions = True
            self.app.bg(self._read_actions, self._got_actions)
        self.app.after(POLL_MS, self._tick)

    def on_show(self):
        if self.app.state["running"] and not self.reading:
            self.reading = True
            self.app.bg(profile_feed.read, self._got)

    def _got(self, ok, st):
        self.reading = False
        self._show_cf(st if ok else None)

    def _show_cf(self, st):
        self.st = st
        if st and st["ok"]:
            self.cf_left.config(text=T('本周还剩 {0} 次。', st['cl']), fg=ui.MUTED if st["cl"] > 0 else ui.BAD)
        else:
            self.cf_left.config(text="", fg=ui.MUTED)

    def apply_commend(self):
        on = self.cf_on.get()

        def action():
            build.set_commend_friends(on)
            build.write_live_options()
            word = tr("打开") if on else tr("关闭")
            if build.game_running():
                return T('好友点赞已{0}，下次打开右键菜单生效。', word)
            return T('好友点赞已{0}，下次开游戏生效。', word)

        self.app.run(action)

    # ------------------------------------------------------------ 同步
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
        on = self.app.mod_on()
        live = on and not self.app.busy
        self.off_row.setVisible(self.app.state["script"] is not None and not on)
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
        for var, val in ((self.carry_on, build.get_carry_vehicle()), (self.cf_on, build.get_commend_friends()),
                         (self.strike, _strike_value()),
                         (self.speed, cfg["speed_factor"] if cfg["speed_factor"] in options.SPEEDS else 3)):
            if var.get() != val:
                var.set(val)
        mode = build.get_front_mode()
        if self.front_mode.get() != ("se" if mode.startswith("se") else mode):
            self.front_mode.set("se" if mode.startswith("se") else mode)
        if mode.startswith("se") and self.se_race.get() != mode[2:]:
            self.se_race.set(mode[2:])
        self.seg_se.set_enabled(live and mode.startswith("se"))
        drop_key = cfg["drop_key"] if cfg["drop_key"] in options.DROP_KEYS else "x"
        if self.drop_key.get() != drop_key:
            self.drop_key.set(drop_key)
        self.seg_drop.set_enabled(live and cfg["drop"])
        drop_first = cfg["drop_first"] if cfg["drop_first"] in options.DROP_FIRST else ""
        if self.drop_first.get() != drop_first:
            self.drop_first.set(drop_first)
        self.seg_drop_first.set_enabled(live and cfg["drop"])
        supply_key = cfg["supply_key"] if cfg["supply_key"] in options.SUPPLY_KEYS else "5"
        if self.supply_key.get() != supply_key:
            self.supply_key.set(supply_key)
        self.seg_supply.set_enabled(live and cfg["supply"])
        if cfg["action"] and self.refresh_key.get() != cfg["action"]:
            self.refresh_key.set(cfg["action"])
        self.seg_key.allowed = self.live_actions if self.live_actions is not None else None
        self.seg_key.set_enabled(live and cfg["refresh"])
        self.seg_key.update()
        self.btn_refresh.set_enabled(live and bool(self.app.state["running"]))
        dh = build.dive_harder_on()
        for key, (toggle, note) in self.dh_rows.items():
            if dh:
                toggle.set_enabled(False)
            text = tr(DH_YIELD) if dh else ""
            if note.text() != text:
                note.config(text=text)
                note.setVisible(bool(text))
        self.seg_speed.set_enabled(live and cfg["speed"])
        if self.live_actions is None:
            hint = ""
        elif cfg["action"] not in self.live_actions:
            hint = "这个键在你用的键盘 / 手柄上用不了。"
        else:
            hint = ""
        self.key_hint.config(text=hint)
        self.key_hint.setVisible(bool(hint))
        states = self._toggle_states(cfg, dh)
        if states:
            if not self._master_inited:
                self._master_inited = True
                self.master_on.set(all(states))
            elif all(states):
                if not self.master_on.get():
                    self.master_on.set(True)
            elif not any(states):
                if self.master_on.get():
                    self.master_on.set(False)
