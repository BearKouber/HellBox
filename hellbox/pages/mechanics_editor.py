"""
「战场机制」块编辑器（V1.20.0）：
把原本写死在玩法页的 Boss 入侵、命中补给、精确打击、侦察兵、以牙还牙、友伤倍率、换弹惊喜、副武器、随机空投、EMP、环境光照、敌人密集度
全部参数化，方便开发者在「改数据」里自由组合并导出为自定义修正参数码。
"""
from PySide6.QtCore import Qt

import ui
from pages import custom_modifiers as cm
from pages.edit_util import ParamList, parse_num_input, small_button

try:
    from i18n import T, tr
except ImportError:
    def tr(s):
        return s

    def T(template, *args, **kw):
        return template.format(*args, **kw)

VC = Qt.AlignmentFlag.AlignVCenter


class MechanicsEditor:
    def __init__(self, app, view, drop_strats_getter=None, on_pick_drop_strats=None):
        self.app, self.view = app, view
        self.drop_strats_getter = drop_strats_getter
        self.on_pick_drop_strats = on_pick_drop_strats
        self.state = dict(cm.DEFAULT_MECH)
        self.dirty = False

        self.card = ui.Card(view, "MECH", "战场机制（Boss 入侵 / 命中补给 / 环境 / 战斗规则）", fill=ui.SKY)
        self.btn_reset = small_button("全部还原", self._reset)
        self.card.head_lay.addSpacing(10)
        self.card.head_lay.addWidget(self.btn_reset, 0, VC)
        self.body_w, self.body_lay = ui.vbox(spacing=0)
        self.card.add(self.body_w, top=4)
        self.rows = [view.row(self.card)]
        self._refresh()

    def load(self, data, race=None):
        self.state = cm.clean_mech(data)
        self.dirty = False
        self._refresh()

    def dump(self):
        return cm.mech_diff(self.state)

    def set_visible(self, on):
        for r in self.rows:
            r.setVisible(on)

    def _set(self, key, val, rebuild=False):
        self.state[key] = val
        self.dirty = True
        self._mark()
        if rebuild:
            self._refresh()

    def _mark(self):
        self.btn_reset.set_enabled(bool(cm.mech_diff(self.state)))

    def _toggle(self, plist, key, label, help_text, rebuild=False):
        var = ui.Var(bool(self.state[key]))
        t = ui.Toggle(None, var, command=lambda: self._set(key, bool(var.get()), rebuild=rebuild))
        plist.row(label, t, help=help_text)

    def _seg(self, plist, key, label, options, help_text, rebuild=False):
        var = ui.Var(self.state[key])
        s = ui.Segmented(None, options, var, command=lambda v: self._set(key, v, rebuild=rebuild),
                         padx=10, pady=3, shadow=2, font=ui.f_zh(9, True))
        plist.row(label, s, help=help_text)

    def _drop(self, plist, key, label, options, help_text, rebuild=False):
        var = ui.Var(self.state[key])
        d = ui.Dropdown(None, options, var, command=lambda v: self._set(key, v, rebuild=rebuild))
        plist.row(label, d, help=help_text)

    def _slider(self, plist, key, label, values, fmt_fn, help_text):
        cur = self.state[key]
        if cur not in values:
            values = sorted(set(list(values) + [cur]))
        var = ui.Var(cur)
        opts = [(v, fmt_fn(v)) for v in values]
        is_float = isinstance(cm.DEFAULT_MECH[key], float) or any(isinstance(v, float) for v in values)

        def parse_m(text, flt=is_float):
            fv = parse_num_input(text)
            if fv is None:
                return None
            return round(max(0.0, min(50.0, fv)), 2) if flt else max(0, min(10000, int(round(fv))))

        sl = ui.StepSlider(None, opts, var, width=250, text_width=84, on_type=parse_m, format_val=fmt_fn)
        sl.changed = (abs(float(cur) - float(cm.DEFAULT_MECH[key])) > 1e-6) if isinstance(cur, float) else (cur != cm.DEFAULT_MECH[key])

        def on_ch(v):
            sl.changed = (abs(float(v) - float(cm.DEFAULT_MECH[key])) > 1e-6) if isinstance(v, float) else (v != cm.DEFAULT_MECH[key])
            sl.update()
            self._set(key, v)

        sl.command = on_ch
        plist.row(label, sl, help=help_text)

    def _refresh(self):
        ui.clear_layout(self.body_lay)
        m = self.state
        plist = ParamList(self.body_lay, ui.SKY)

        # ---- Boss 入侵
        plist.section("Boss 入侵（可自定义触发节奏、最低难度与跨阵营）")
        self._toggle(plist, "boss_on", "开启 Boss 入侵",
                     "对局中满足条件时动态召唤阵营 Boss 参战（房主生效，全队共享）。", rebuild=True)
        if m["boss_on"]:
            self._seg(plist, "boss_trigger", "触发方式", cm.BOSS_TRIGGER_MODES,
                      "选择按累计击杀数触发，或按固定时间间隔定时入侵。", rebuild=True)
            if m["boss_trigger"] == "kills":
                self._slider(plist, "boss_kills", "击杀阈值",
                             [25, 50, 75, 100, 150, 200, 300, 500],
                             lambda v: T("每 {0} 杀", v), "全队每累计击杀这么多敌人，触发一次 Boss 入侵（原版 200）。")
            else:
                self._slider(plist, "boss_interval", "时间间隔",
                             [45, 60, 90, 120, 180, 240, 300, 420],
                             lambda v: T("每 {0} 秒", v), "进入任务后每隔多少秒自动刷新一只 Boss。")
            self._slider(plist, "boss_min_diff", "最低难度",
                         [1, 3, 6, 9, 12, 13, 14, 15],
                         lambda v: f"N{v}+" + ((" " + tr("全难度")) if v == 1 else ""), "低于该难度的关卡不会触发 Boss 入侵（原版 N12+）。")
            self._drop(plist, "boss_race", "Boss 类型", cm.BOSS_RACES,
                       "可固定按当前地图阵营刷新，或指定跨阵营 / 随机三族 Boss。")
            self._slider(plist, "boss_max", "同场上限", [1, 2, 3],
                         lambda v: T("最多 {0} 只", v), "场上同时存活的入侵 Boss 数量上限。")
            self._slider(plist, "boss_hp", "Boss 血量倍率",
                         [0.15, 0.3, 0.5, 0.75, 1.0, 1.5, 2.0, 3.0],
                         lambda v: f"×{v:g}", "入侵 Boss 的生命值独立缩放倍率（默认 ×0.3，即原血量的 30%）。")

        # ---- 命中补给
        plist.section("命中补给 & 精准打击")
        self._toggle(plist, "hit_ammo_on", "开启命中补给",
                     "命中敌人回复弹药或击杀回满弹匣，并可自由调整弹匣与换弹惩罚。", rebuild=True)
        if m["hit_ammo_on"]:
            self._seg(plist, "hit_ammo_mode", "回弹方式", cm.HIT_AMMO_MODES,
                      "原版命中回弹：子弹打中怪直接回弹；击杀回满弹匣：每次击杀立即填满当前弹匣。")
            self._slider(plist, "hit_ammo_mag", "弹匣容量倍率",
                         [0.25, 0.5, 0.75, 1.0, 1.5, 2.0],
                         lambda v: f"×{v:g}", "原版命中补给为 ×0.5（弹匣减半），这里可自由调整。")
            self._slider(plist, "hit_ammo_reload", "换弹时间倍率",
                         [0.5, 0.75, 1.0, 1.5, 2.0, 3.0],
                         lambda v: f"×{v:g}", "换弹耗时倍率，大于 1 为惩罚、小于 1 为加速。")

        self._toggle(plist, "marksman_on", "开启精确打击",
                     "强化弱点命中伤害，并可调整非弱点部位伤害比例。", rebuild=True)
        if m["marksman_on"]:
            self._slider(plist, "marksman_crit", "弱点伤害倍率",
                         [1.5, 2.0, 2.5, 3.0, 4.0, 5.0],
                         lambda v: f"×{v:g}", "击中敌人弱点时的伤害倍率（原版 ×2）。")
            self._slider(plist, "marksman_body", "非弱点伤害",
                         [0.0, 0.25, 0.5, 0.75, 1.0],
                         lambda v: "0（免疫）" if v == 0 else f"{int(v * 100)}%", "打在非弱点上的伤害保留比例（原版精确打击为 0）。")

        # ---- 潜兵战斗规则
        plist.section("潜兵机制 & 友伤规则")
        self._toggle(plist, "boots_on", "开启侦察兵",
                     "赋予无限冲刺体力（心肺加速器），同时自定义受到的伤害倍率。", rebuild=True)
        if m["boots_on"]:
            self._toggle(plist, "boots_stamina", "体力无限（心肺）", "冲刺不消耗体力。")
            self._slider(plist, "boots_dmg_taken", "受击伤害倍率",
                         [0.5, 0.75, 1.0, 1.25, 1.5, 2.0, 3.0],
                         lambda v: f"×{v:g}", "侦察兵状态下承受伤害的倍率（HellBox 默认 ×1.5，原版试炼场 ×2）。")
        self._toggle(plist, "wga_on", "开启以牙还牙", "打到队友的伤害同样反弹给自己。")
        self._slider(plist, "ff_mult", "友军伤害倍率",
                     [0.0, 0.25, 0.5, 1.0, 1.5, 2.0, 3.0],
                     lambda v: "0（免友伤）" if v == 0 else f"×{v:g}", "全局友军伤害缩放：0 = 无友伤，2 = 双倍友伤。")
        self._toggle(plist, "reload_surprise", "开启换弹惊喜", "每次换弹时手中的主武器随机换成另一把。")
        self._seg(plist, "sidearm", "副武器替换", cm.SIDEARM_MODES, "将所有潜兵副武器强制替换为军刀。")

        # ---- 周期事件与环境
        plist.section("周期空投 / 电磁干扰 / 光照与集群")
        self._toggle(plist, "drop_on", "开启随机空投", "每隔固定时间在活着的队友附近自动空投战略配备。", rebuild=True)
        if m["drop_on"]:
            self._slider(plist, "drop_interval", "空投间隔",
                         [5, 10, 15, 20, 30, 45, 60],
                         lambda v: T("每 {0} 秒", v), "两次随机空投之间的等待秒数（原版约 20 秒）。")
            self._drop(plist, "drop_pool", "掉落战备池", cm.DROP_POOL_MODES, "选择随机空投会从哪一类战备里抽取（选「自选战备」可自由勾选）。")
            if callable(getattr(self, "on_pick_drop_strats", None)):
                ds_cur = self.drop_strats_getter() if callable(getattr(self, "drop_strats_getter", None)) else []
                ds_lab = ui.ElideLabel(cm.drop_strats_summary(ds_cur), font=ui.f_zh(9, True), fg=ui.GOOD if ds_cur else ui.MUTED)
                ds_btn = small_button("自选战备…", self._pick_drop_strats, kind="accent" if m.get("drop_pool") == "custom" else "plain")
                plist.row("自选支援战备", ui.line(ds_lab, 8, ds_btn),
                          help="自由勾选随机空投的战略配备，对局时按房主等级与解锁过滤。")

        self._toggle(plist, "emp_on", "开启电磁干扰（EMP）", "周期性触发电磁干扰，短时间禁用战略配备。", rebuild=True)
        if m["emp_on"]:
            self._slider(plist, "emp_interval", "EMP 间隔",
                         [20, 30, 45, 55, 75, 90, 120],
                         lambda v: T("每 {0} 秒", v), "两次电磁干扰之间的间隔（原版 55 秒）。")
            self._slider(plist, "emp_duration", "EMP 持续",
                         [5, 10, 15, 20, 30],
                         lambda v: T("{0} 秒", v), "每次电磁干扰的持续时间（原版 15 秒）。")

        self._seg(plist, "env_mode", "环境光照", cm.ENV_MODES,
                  "原版光照 / 鬼城（全程黑夜手电筒） / 周期停电（白天与鬼城交替切换）。", rebuild=True)
        if m["env_mode"] == "blackout":
            self._slider(plist, "blackout_interval", "停电周期",
                         [30, 45, 60, 90, 120],
                         lambda v: T("每 {0} 秒", v), "每隔多少秒发生一次全图停电。")
            self._slider(plist, "blackout_duration", "停电持续",
                         [10, 15, 20, 30, 45],
                         lambda v: T("{0} 秒", v), "每次停电进入鬼城光照的持续秒数。")

        self._toggle(plist, "enemy_dense", "敌人可更密集扎堆",
                     "缩小全阵营敌人的群体排斥半径，允许怪潮更密集压迫（等同 K-ON 密集参数）。")

        self._mark()

    def _pick_drop_strats(self):
        if callable(self.on_pick_drop_strats):
            if self.on_pick_drop_strats():
                self.state["drop_on"] = True
                self.state["drop_pool"] = "custom"
                self.dirty = True
                self._refresh()

    def _reset(self):
        self.state = dict(cm.DEFAULT_MECH)
        self.dirty = True
        self._refresh()
