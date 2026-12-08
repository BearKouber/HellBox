"""
「世界与地图」块编辑器（V1.20.0）：
深度挖掘 HD1 原生引擎能力：
- 全局时间流速（_G.TIME_SCALE）与动态变速（渐进加速 / 波浪呼吸）
- 地图昼夜实时循环（dawn -> day -> dusk -> night -> ghost_town 平滑混合）与跨星球强制天气粒子
- 任务点重兵驻守（接近任务点伏击 / 开局全部任务点满驻，可自定义人数、兵种风格与警戒半径）
- 撤离倒计时、占点速度、巡逻刷新/上限、警报波次速度、追杀脱战距离
- 地形减速、搬箱负重、精神反转、火焰/毒素强化、镜头距离与旋转视角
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


class WorldEditor:
    def __init__(self, app, view):
        self.app, self.view = app, view
        self.state = dict(cm.DEFAULT_WORLD)
        self.dirty = False

        self.card = ui.Card(view, "WORLD", "世界与地图（时间流速 / 昼夜天气 / 任务驻军 / 撤离 / 镜头）", fill=ui.SKY)
        self.btn_reset = small_button("全部还原", self._reset)
        self.card.head_lay.addSpacing(10)
        self.card.head_lay.addWidget(self.btn_reset, 0, VC)
        self.body_w, self.body_lay = ui.vbox(spacing=0)
        self.card.add(self.body_w, top=4)
        self.rows = [view.row(self.card)]
        self._refresh()

    def load(self, data, race=None):
        self.state = cm.clean_world(data)
        self.dirty = False
        self._refresh()

    def dump(self):
        return cm.world_diff(self.state)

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
        self.btn_reset.set_enabled(bool(cm.world_diff(self.state)))

    def _seg(self, plist, key, label, options, help_text, rebuild=False):
        var = ui.Var(self.state[key])
        s = ui.Segmented(None, options, var, command=lambda v: self._set(key, v, rebuild=rebuild),
                         padx=9, pady=3, shadow=2, font=ui.f_zh(9, True))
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
        default = cm.DEFAULT_WORLD[key]
        is_float = isinstance(default, float) or any(isinstance(v, float) for v in values)

        def parse_w(text, flt=is_float):
            fv = parse_num_input(text)
            if fv is None:
                return None
            return round(max(0.0, min(50.0, fv)), 2) if flt else max(0, min(10000, int(round(fv))))

        sl = ui.StepSlider(None, opts, var, width=250, text_width=88, on_type=parse_w, format_val=fmt_fn)
        sl.changed = (abs(float(cur) - float(default)) > 1e-6) if isinstance(cur, float) else (cur != default)

        def on_ch(v):
            sl.changed = (abs(float(v) - float(default)) > 1e-6) if isinstance(v, float) else (v != default)
            sl.update()
            self._set(key, v)

        sl.command = on_ch
        plist.row(label, sl, help=help_text)

    def _refresh(self):
        ui.clear_layout(self.body_lay)
        w = self.state
        plist = ParamList(self.body_lay, ui.SKY)

        # ---- 1. 时间流速
        plist.section("时间流速（基于引擎原生 TIME_SCALE）")
        self._slider(plist, "time_scale", "全局时间流速",
                     [0.5, 0.75, 1.0, 1.25, 1.5, 1.75, 2.0],
                     lambda v: f"×{v:g}" + (" 原版" if v == 1.0 else (" 慢动作" if v < 1.0 else " 加速")),
                     "直接改变游戏物理、动作、弹道、敌人 AI 与冷却的全局时间流速（原版 1.0×）。")
        self._drop(plist, "time_mode", "时间变化模式", cm.TIME_MODES,
                   "固定倍速：整局保持设定倍速；渐进加速：随局内时间逐步提速最高 +0.8×；波浪变速：在快慢之间周期呼吸波动。")

        # ---- 2. 地图昼夜与天气
        plist.section("地图昼夜轮转 & 强制天气")
        self._drop(plist, "tod_mode", "地图时间 / 昼夜", cm.TOD_MODES,
                   "强行覆盖地图时间段，或开启「实时昼夜循环」让地图在黎明 → 白天 → 黄昏 → 夜晚之间平滑过渡！", rebuild=True)
        if w["tod_mode"] == "cycle":
            self._slider(plist, "tod_cycle_sec", "昼夜循环周期",
                         [40, 60, 90, 120, 180, 240, 360],
                         lambda v: T("{0} 秒/天", v), "完成一次 黎明→白天→黄昏→夜晚 完整日夜交替所需秒数。")
        self._drop(plist, "weather", "强制天气粒子", cm.WEATHER_MODES,
                   "跨星球强制叠加或清除镜头天气特效（暴风雪、夜雨、火山余烬、沙漠风沙等）。")

        # ---- 3. 任务点重兵驻守
        plist.section("任务点驻军（让每个任务点里都有重兵把守）")
        self._seg(plist, "garrison_mode", "驻军方式", cm.GARRISON_MODES,
                  "接近任务点伏击：潜兵靠近任意未完成任务点时涌出守军；开局满驻：进图时所有任务点直接刷好守军（房主生效，野人同玩）。",
                  rebuild=True)
        if w["garrison_mode"] != "off":
            self._slider(plist, "garrison_count", "每点守军人数",
                         [4, 6, 8, 12, 16, 20, 30],
                         lambda v: T("{0} 只/点", v), "每个任务点周围额外生成的守军数量。")
            self._drop(plist, "garrison_style", "守军兵种配置", cm.GARRISON_STYLES,
                       "常规混编 / 全重甲精锐（坦克、巨兽、三脚架）/ 高速突袭（狗、猎手、跳虫）/ 含阵营 Boss 镇守。")
            if w["garrison_mode"] == "approach":
                self._slider(plist, "garrison_radius", "接近触发距离",
                             [15, 22, 28, 36, 48],
                             lambda v: T("{0} 米", v), "玩家距离任务点小于该半径时立刻触发驻军现身。")

        # ---- 4. 撤离、占点、巡逻与警报节奏
        plist.section("撤离、任务节奏与巡逻 / 警报生态")
        self._slider(plist, "extract_time", "撤离倒计时",
                     [15, 30, 45, 60, 90, 120, 150, 240],
                     lambda v: T("{0} 秒", v) + ((" " + tr("原版")) if v == 90 else ""),
                     "呼叫撤离飞船后的等待倒计时秒数（原版 90 秒；可做 15 秒极速撤离或 240 秒地狱死守）。")
        self._slider(plist, "obj_hold_speed", "占点 / 防守速度",
                     [0.5, 0.75, 1.0, 1.5, 2.0, 3.0],
                     lambda v: f"×{v:g}", "升旗、防空、发射台等据点进度条推进速度倍率。")
        self._slider(plist, "patrol_freq", "巡逻刷新间隔",
                     [0.25, 0.5, 0.75, 1.0, 1.5, 2.0, 3.0],
                     lambda v: f"×{v:g}", "越小巡逻队刷得越勤（0.25× = 四倍频率），越大越稀疏。")
        self._slider(plist, "patrol_max", "巡逻最大支数",
                     [0.5, 1.0, 1.5, 2.0, 3.0, 4.0],
                     lambda v: f"×{v:g}", "地图上同时活跃的巡逻队上限倍率。")
        self._slider(plist, "wave_speed", "警报波次间隔",
                     [0.25, 0.5, 0.75, 1.0, 1.5, 2.0],
                     lambda v: f"×{v:g}", "拉响警报后各波增援之间的等待间隔倍率（越小越疯狂）。")
        self._slider(plist, "despawn_dist", "敌人远离清理距离",
                     [25, 40, 60, 80, 120, 200],
                     lambda v: T("{0} 米", v) + ((" " + tr("原版")) if v == 40 else ((" " + tr("追杀")) if v >= 120 else "")),
                     "敌人离潜兵超过多少米后会被引擎自动清理脱战（原版 40 米；拉大到 200 米 = 甩不掉、死追到底）。")

        # ---- 5. 地形、精神污染、异常状态与镜头
        plist.section("地形阻力、精神混乱、火毒状态与镜头视角")
        self._slider(plist, "terrain_slow", "雪地 / 深水减速",
                     [0.0, 0.5, 1.0, 1.4, 1.8],
                     lambda v: "0（畅行）" if v == 0 else f"×{v:g}",
                     "雪地与深水减速幅度：0 = 全员免费全地形军靴，1.8× = 寸步难行。")
        self._slider(plist, "carry_slow", "搬箱负重减速",
                     [0.0, 0.5, 1.0, 2.0],
                     lambda v: "0（无负重）" if v == 0 else f"×{v:g}",
                     "搬运黑匣子/炮弹时的移速惩罚倍率。")
        self._drop(plist, "confuse_mode", "精神反转干扰", cm.CONFUSE_MODES,
                   "借用光能者原生精神混乱状态：可设周期反转、全程反转或仅搓招方向反转。")
        self._slider(plist, "status_mult", "火 / 毒持续与伤害",
                     [0.5, 1.0, 1.5, 2.0, 3.0, 4.0],
                     lambda v: f"×{v:g}", "所有燃烧与毒素状态的持续时间与伤害缩放倍率。")
        self._slider(plist, "cam_dist", "镜头高度距离",
                     [11, 14, 17, 21, 25, 30],
                     lambda v: T("{0} 米", v) + ((" " + tr("原版")) if v == 17 else ((" " + tr("贴身")) if v <= 12 else ((" " + tr("广角")) if v >= 21 else ""))),
                     "调整主相机跟随高度距离（原版 PC 为 17 米；11 米极度压迫，25~30 米超大战术视野）。")
        self._drop(plist, "cam_spin", "镜头旋转视角", cm.CAM_SPIN_MODES,
                   "改变相机水平旋转角（90° / 180° 上下颠倒 / 缓慢自转眩晕挑战）。")

        self._mark()

    def _reset(self):
        self.state = dict(cm.DEFAULT_WORLD)
        self.dirty = True
        self._refresh()
