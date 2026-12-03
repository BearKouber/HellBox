"""
性能页：纯客户端画面性能优化，两档预设（流畅 / 极限）+ 原版 + 自定义（12 项细选，不含镜头晃动）。
档位不单独存，按 hellbox_perf 那 12 个键实时判断。
"""
import build
import hellbox_perf as perf
import ui
from pages.base import Page
from PySide6.QtWidgets import QGridLayout, QWidget

PERF_GROUPS = [
    ("镜头前", [
        ("no_fog", "去雾", "去掉远处的场景雾，看得更清楚，也略微减轻显卡负担。"),
        ("no_weather_fx", "去镜头前的风雪雨沙", "关掉贴在镜头前的暴风雪、雨滴、沙漠风沙、火山火星和落叶，能明显减轻集显和老显卡压力，不影响雪地减速等玩法。"),
        ("no_post_overlay", "去灰尘滤镜和暗角", "去掉画面上叠加的浮尘层和屏幕四周压暗效果，让画面更通透、略省显卡。"),
    ]),
    ("战场", [
        ("no_scorches", "去焦痕和弹坑", "不再在地面留下空袭、炮击、手雷和炸药包的焦痕和弹坑，越打到后面越不容易掉帧。"),
        ("no_decals", "去弹孔和脚印", "不再在地面和墙上留下子弹弹孔、弹片痕迹和脚印，减少后期画面卡顿。"),
        ("no_explosion_fx", "去爆炸火球粒子", "去掉爆炸时的火球、尘土、雪花和水花碎片，爆炸伤害、冲击波、音效和空投预警完全保留。"),
        ("no_hit_fx", "去命中火花和扬尘", "去掉子弹和激光打中时的火花碎石以及奔跑飞扑扬尘，保留虫子钻地预警、火焰和主弹道。"),
        ("no_scatter", "去地上的小草碎石", "不显示地面装饰用的小草和小碎石，减轻画面绘制压力；关掉后马上恢复。"),
    ]),
    ("显卡", [
        ("light_particles", "烟火不再发光投影", "关掉烟火粒子的光照和投影效果，大幅缓解满屏爆炸烟火时的掉帧，不会改动你的游戏配置文件。"),
        ("no_local_shadows", "爆炸和车灯不投影", "爆炸火光、火焰喷射器和车灯不再投射实时阴影（光照本身和太阳阴影保留），明显减轻团战显卡压力。"),
        ("no_tessellation", "地形不细分", "关掉地形和雪地的额外细节细分，降低老显卡和核显的画面压力，不影响地形碰撞。"),
        ("light_shading", "去云影和调色", "跳过全屏云层投影和画面后期调色，减少每帧显卡负担。"),
    ]),
]

PERF_KEYS = tuple(k for _title, items in PERF_GROUPS for k, _name, _help in items)
SMOOTH_KEYS = frozenset({"no_scorches", "no_decals", "light_particles", "no_local_shadows", "no_tessellation"})

PRESET_OPTS = [("vanilla", "原版"), ("smooth", "流畅"), ("max", "极限"), ("custom", "自定义")]
PRESET_DESC = {
    "vanilla": "什么都不关。",
    "smooth": "关掉 5 项：焦痕和弹坑、弹孔和脚印、烟火发光投影、爆炸和车灯投影、地形细分。画面几乎看不出区别，越打到后面越不卡。",
    "max": "12 项全关：画面明显变素（没雾、没天气、爆炸只剩伤害和声音），最省。",
    "custom": "下面自己勾。改了任何一项，档位自动变成「自定义」。",
}


def detect_preset(cfg):
    on = {k for k in PERF_KEYS if cfg.get(k)}
    if not on:
        return "vanilla"
    if on == SMOOTH_KEYS:
        return "smooth"
    if len(on) == len(PERF_KEYS):
        return "max"
    return "custom"


def apply_perf(app, changes):
    def action():
        perf.save(changes)
        build.write_live_options()
        if build.game_running():
            return "已生效（游戏内立即按新设置运行）。"
        if build.status() in ("on", "old"):
            return "已保存，下次进游戏生效。"
        return "已保存，打开「核心」开关时一起装。"

    app.run(action)


class PerfPanel:
    """可复用的性能档位卡片（Batch 3 用于 PerfPage，Batch 4 并入画面页）。"""

    def __init__(self, page):
        self.page = page
        self.vars = {}
        self.checks = {}
        cfg = perf.load()
        cur = detect_preset(cfg)
        self._custom_open = cur == "custom"
        self.preset_var = ui.Var(cur)

        card = ui.Card(page.view, "PERF", "性能", fill=ui.SALMON, note="卡的时候来这里")
        self.card = card
        self.seg_preset = ui.Segmented(
            None, PRESET_OPTS, self.preset_var, command=self._pick_preset,
            font=ui.f_zh(10, True), padx=14, pady=4, shadow=3,
        )
        card.row(
            "档位", self.seg_preset,
            help="流畅：关掉越打越多的焦痕弹孔和看不太出来的阴影，画面几乎不变。极限：再关掉雾、天气、爆炸和命中粒子、地上小草，画面明显变素，最省。",
        )
        self.desc_lab = card.add(ui.text(card.body, PRESET_DESC[cur], size=9, bold=cur != "custom"), top=6)
        self.btn_detail = ui.Button(None, "看看关了哪些…", self._toggle_detail,
                                    font=ui.f_zh(9, True), padx=7, pady=2, shadow=2)
        self.detail_bar = card.add(ui.line(self.btn_detail), top=8)

        box = QWidget()
        gl = QGridLayout(box)
        gl.setContentsMargins(8, 10, 8, 0)
        gl.setHorizontalSpacing(24)
        gl.setVerticalSpacing(8)
        for col, (title, items) in enumerate(PERF_GROUPS):
            gl.addWidget(ui.Label(title, font=ui.f_zh(9, True), fg=ui.MUTED), 0, col)
            for row_i, (key, name, help_text) in enumerate(items):
                var = ui.Var(bool(cfg[key]))
                cb = ui.CheckBox(None, name, var, command=lambda k=key, v=var: self._pick_sub(k, v),
                                 font=ui.f_zh(9, True))
                ui.hover_help(cb, name, help_text)
                self.vars[key] = var
                self.checks[key] = cb
                gl.addWidget(cb, row_i + 1, col)
            gl.setColumnStretch(col, 1)
        self.detail_box = card.add(box)
        self._sync_detail_vis(cur)

    def _pick_preset(self, level):
        if level == "custom":
            self._custom_open = True
            self._sync_detail_vis("custom")
            return
        self._custom_open = False
        if level == "vanilla":
            changes = {k: False for k in PERF_KEYS}
        elif level == "smooth":
            changes = {k: (k in SMOOTH_KEYS) for k in PERF_KEYS}
        else:
            changes = {k: True for k in PERF_KEYS}
        apply_perf(self.page.app, changes)

    def _pick_sub(self, key, var):
        self._custom_open = True
        apply_perf(self.page.app, {key: bool(var.get())})

    def _toggle_detail(self):
        self._custom_open = not self._custom_open
        self._sync_detail_vis(self.preset_var.get())

    def _sync_detail_vis(self, level):
        show_box = self._custom_open or level == "custom"
        self.detail_box.setVisible(show_box)
        self.detail_bar.setVisible(level != "custom")
        if level != "custom":
            self.btn_detail.set_text("收起详情" if self._custom_open else "看看关了哪些…")
        self.desc_lab.config(text=PRESET_DESC["custom" if show_box and level == "custom" else level])

    def sync(self, live):
        self.seg_preset.set_enabled(live)
        self.btn_detail.set_enabled(live)
        if self.page.app.busy:
            return
        cfg = perf.load()
        detected = detect_preset(cfg)
        shown = "custom" if (detected == "custom" or (self._custom_open and self.preset_var.get() == "custom")) else detected
        if self.preset_var.get() != shown:
            self.preset_var.set(shown)
        for key, var in self.vars.items():
            val = bool(cfg[key])
            if var.get() != val:
                var.set(val)
            self.checks[key].set_enabled(live)
        self._sync_detail_vis(shown)


class PerfPage(Page):
    key = "perf"
    tab = "性能"
    when = "立即生效"
    when_note = "只影响你自己的画面"
    needs_core = True

    def build(self):
        self.panel = PerfPanel(self)
        self.view.row(self.panel.card)

    def sync(self):
        self.sync_core()
        self.panel.sync(not self.app.busy)
