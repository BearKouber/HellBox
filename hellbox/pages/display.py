"""
画面页：合并原「显示」和「性能」两页，只影响你自己的画面（名字不乱码、潜兵调亮 200%、隐藏样本描边、去除镜头晃动 + 性能档位）。
"""
import build
import hellbox_options as options
import hellbox_perf as perf
import ui
from pages.base import Page
from pages.hop_rows import HopRows
from pages.options_widgets import apply
from pages.perf import PerfPanel, apply_perf

LHGRZR = "来自 Lhgrzr"


class DisplayPage(Page):
    key = "display"
    tab = "画面"
    when = "立即生效"
    when_note = "只影响你自己的画面"
    needs_core = True

    def build(self):
        h = self.hop = HopRows(self)
        cfg = options.load()

        disp = ui.Card(self.view, "DISPLAY", "显示", fill=ui.SKY)
        h.toggle(disp, "long_text", "名字不乱码",
                 "名字里有游戏字体没有的字时，改用聊天框字体画；原版能显示的字不变，太长被截短时也按整个字截。")
        h.toggle(disp, "self_bright", "潜兵调亮",
                 "把你自己的潜兵轮廓调亮（固定 200%），人多时好找。只影响你自己的画面。",
                 note="200%")
        self.samples = ui.Var(cfg["hide_samples"])
        self.samples_toggle = ui.Toggle(None, self.samples, command=lambda: apply(self.app, {"hide_samples": bool(self.samples.get())}))
        disp.row("隐藏样本描边", self.samples_toggle, help="样本发光轮廓不显示。", credit=LHGRZR)
        self.no_shake = ui.Var(perf.load()["no_shake"])
        self.no_shake_toggle = ui.Toggle(None, self.no_shake, command=lambda: apply_perf(self.app, {"no_shake": bool(self.no_shake.get())}))
        disp.row("去除镜头晃动", self.no_shake_toggle,
                 help="爆炸、炮击、重武器开火、空投舱和重型敌人引起的屏幕抖动全部去掉，瞄准更稳（不影响手柄震动）。")
        self.view.row(disp)

        self.perf_panel = PerfPanel(self)
        self.view.row(self.perf_panel.card)

    def sync(self):
        live = not self.app.busy
        self.sync_core()
        self.hop.sync(live)
        self.perf_panel.sync(live)
        if self.app.busy:
            return
        cfg = options.load()
        pcfg = perf.load()
        if self.samples.get() != cfg["hide_samples"]:
            self.samples.set(cfg["hide_samples"])
        if self.no_shake.get() != bool(pcfg["no_shake"]):
            self.no_shake.set(bool(pcfg["no_shake"]))
        self.samples_toggle.set_enabled(live)
        self.no_shake_toggle.set_enabled(live)
