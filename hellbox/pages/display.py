"""
显示页：只调整自己画面的显示（名字、自己、任务画面），全部热生效。
"""
import build
import hellbox_hop as hop
import hellbox_options as options
import hellbox_perf as perf
import ui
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
OCT = "来自 Oct0pu5"
DH_YIELD = "此项已由 DH 提供"


class DisplayPage(Page):
    key = "display"
    tab = "显示"
    when = "立即生效"
    when_note = "只影响你自己的画面"
    needs_core = True

    def build(self):
        h = self.hop = HopRows(self)

        # ---- 名字
        names = ui.Card(self.view, "NAMES", "名字", fill=ui.SKY)
        # 2026-11-26 用户：「名字加深色底」删了；「长名字不乱码」改成「名字不乱码」，同一个开关加上字体缺字改用聊天字体（src/hellbox_name_font.lua）
        h.toggle(names, "long_text", "名字不乱码", "游戏字体只有游戏自己用到的字，名字里有别的字（比如「龙」「喵」、韩文）在头顶、状态栏、消息、"
                 "加载页、结算页、ESC 菜单里会变成乱码或问号。开着时这段名字改用聊天框的字体画，原版能显示的字不变；名字太长被截短时也按整个字截。")
        self.view.row(names)

        # ---- 自己（2026-12-03 决定：潜兵调亮固定 200%，只留开关）
        me = ui.Card(self.view, "ME", "自己", fill=ui.MINT)
        h.toggle(me, "self_bright", "潜兵调亮",
                 "把你自己的潜兵轮廓调亮（固定 200%），人多时好找。只影响你自己的画面。",
                 note="200%")
        self.no_shake = ui.Var(perf.load()["no_shake"])
        self.no_shake_toggle = ui.Toggle(None, self.no_shake, command=self._toggle_no_shake)
        me.row("去除镜头晃动", self.no_shake_toggle,
               help="爆炸、炮击、重武器开火、空投舱和重型敌人引起的屏幕抖动全部去掉，瞄准更稳（不影响手柄震动）。")
        self.view.row(me)

        # ---- 任务画面
        cfg = options.load()
        hud = ui.Card(self.view, "HUD", "任务画面", fill=ui.SALMON)
        self.samples = ui.Var(cfg["hide_samples"])
        self.samples_toggle = ui.Toggle(None, self.samples, command=lambda: self._flag("hide_samples", self.samples))
        hud.row("隐藏样本描边", self.samples_toggle, help="样本发光轮廓不显示。", credit=LHGRZR)
        self.ping = ui.Var(cfg["dh_ping"])
        self.ping_toggle = ui.Toggle(None, self.ping, command=lambda: self._flag("dh_ping", self.ping))
        self.ping_note = ui.Label("", font=ui.f_zh(9), fg=ui.MUTED)
        self.ping_note.setVisible(False)
        hud.row("HUD 显示延迟", self.ping_toggle, help="在队友状态卡下面标出延迟（最近 5 次平均）。",
                sub=self.ping_note, credit=OCT)
        h.toggle(hud, "simple_hud", "简化 HUD",
                 "关闭（默认）时任务中常驻显示所有队友的完整状态栏（4×4 板型，自己固定在左下第 1 格）；"
                 "开启后任务中平时只显示自己和右上角阵亡队友，按住 Tab 打开地图时再展开全部队友的完整状态栏。")
        h.toggle(hud, "net_conflict_show", "网络冲突显示",
                 "网络不稳定掉出房间或进房冲突时，将「失去连接」提示直接显示为与哪位玩家断开连接，方便排查冲突对象。")
        self.view.row(hud)

    def _flag(self, key, var):
        apply(self.app, {key: bool(var.get())})

    def _toggle_no_shake(self):
        want = bool(self.no_shake.get())

        def action():
            perf.save({"no_shake": want})
            build.write_live_options()
            if build.game_running():
                return "已生效（游戏内立即按新设置运行）。"
            if build.status() in ("on", "old"):
                return "已保存，下次进游戏生效。"
            return "已保存，打开「核心」开关时一起装。"

        self.app.run(action)

    def sync(self):
        live = not self.app.busy
        self.sync_core()
        self.hop.sync(live)
        if self.app.busy:
            return
        cfg = options.load()
        pcfg = perf.load()
        dh = build.dive_harder_on()  # 装了 Dive Harder 时延迟显示由它自己提供
        for var, val in ((self.samples, cfg["hide_samples"]), (self.ping, cfg["dh_ping"]),
                         (self.no_shake, bool(pcfg["no_shake"]))):
            if var.get() != val:
                var.set(val)
        self.samples_toggle.set_enabled(live)
        self.no_shake_toggle.set_enabled(live)
        self.ping_toggle.set_enabled(live and not dh)
        text = tr(DH_YIELD) if dh else ""
        if self.ping_note.text() != text:
            self.ping_note.config(text=text)
            self.ping_note.setVisible(bool(text))
