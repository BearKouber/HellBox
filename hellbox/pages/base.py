"""
页面基类：子类填 key、tab、when，在 build() 里往 self.view 加卡片；sync() 在状态变化时重算控件，set_dev() 响应开发者模式开关。
"""

import ui


class Page:

    key = ""
    tab = ""
    when = ""
    when_note = ""
    when_color = ui.MINT
    needs_core = False

    def __init__(self, app, parent):
        self.app = app
        self.view = ui.DotPage(parent)
        head, hl = ui.hbox()
        VC = ui.Qt.AlignmentFlag.AlignVCenter
        self.head_title = ui.Label(self.tab, font=ui.f_zh(16, True))
        hl.addWidget(self.head_title, 0, VC)
        hl.addSpacing(18)
        self.when_sq = ui.Square(None, self.when_color, 9)
        hl.addWidget(self.when_sq, 0, VC)
        hl.addSpacing(7)
        self.when_tag = ui.Label(self.when if self.when_note else "", font=ui.f_zh(10, True))
        hl.addWidget(self.when_tag, 0, VC)
        self.when_tag.setVisible(bool(self.when and self.when_note))
        self.when_gap = 8
        hl.addSpacing(self.when_gap if (self.when and self.when_note) else 0)
        self.when_lab = ui.ElideLabel(self.when_note if self.when_note else self.when, font=ui.f_zh(10), fg=ui.MUTED)
        hl.addWidget(self.when_lab, 1, VC)
        hl.addSpacing(10)
        self.when_sq.setVisible(bool(self.when))
        self.head_lay = hl
        self.view.pin(head)
        self.core_banner_row = None
        if self.needs_core:
            b = ui.banner("核心没开：这里的设置都会记住，打开右上角「核心」（游戏要先关）才会装进游戏。", ui.YELLOW)
            self.core_banner_row = self.view.row(b)
            self.core_banner_row.setVisible(False)
        self.build()

    def set_when(self, text, color=None, note=None):
        if note is not None:
            self.when_tag.config(text=text)
            self.when_tag.setVisible(bool(text))
            self.when_lab.config(text=note, fg=ui.MUTED)
        else:
            self.when_tag.setVisible(False)
            self.when_lab.config(text=text, fg=ui.MUTED)
        self.when_sq.set_color(color or self.when_color)
        self.when_sq.setVisible(bool(text))

    def sync_core(self):
        if self.core_banner_row is not None:
            self.core_banner_row.setVisible(self.app.state["script"] is not None and not self.app.mod_on())

    def build(self):
        pass

    def sync(self):
        self.sync_core()

    def on_show(self):
        pass

    def set_dev(self, on):
        pass
