"""
指针页：调整指针颜色、不透明度和黑边，实时预览；设置只在安装或恢复时保存。
"""
from PySide6.QtCore import QRect
from PySide6.QtGui import QColor, QImage, QPainter, QPixmap
from PySide6.QtWidgets import QColorDialog, QGridLayout, QWidget

import cursor_mod
import ui
from pages.base import Page
try:
    from i18n import T, tr
except ImportError:
    def tr(s):
        return s

    def T(template, *args, **kw):
        return template.format(*args, **kw)

SCALE = 2
GROUNDS = [("雪地", (232, 236, 239)), ("沙地", (181, 154, 106)), ("暗处", (40, 52, 38))]
ROWS = [("game", "瞄准"), ("game_inactive", "不瞄准"), ("menu", "菜单箭头")]


def compose(w, h, px, bg):
    px = px[:w * h]
    seen = [i for i, (_r, _g, _b, a) in enumerate(px) if a > 8]
    dx = dy = 0
    if seen:
        xs = [i % w for i in seen]
        ys = [i // w for i in seen]
        dx = (w - 1 - max(xs) - min(xs)) // 2
        dy = (h - 1 - max(ys) - min(ys)) // 2
    buf = bytearray(bytes(bg) * (w * h))
    for i, (r, g, b, a) in enumerate(px):
        if not a:
            continue
        x, y = i % w + dx, i // w + dy
        if 0 <= x < w and 0 <= y < h:
            t = a / 255.0
            j = (y * w + x) * 3
            buf[j] = round(r * t + bg[0] * (1 - t))
            buf[j + 1] = round(g * t + bg[1] * (1 - t))
            buf[j + 2] = round(b * t + bg[2] * (1 - t))
    return QImage(bytes(buf), w, h, w * 3, QImage.Format.Format_RGB888).mirrored(False, True)


class Swatch(ui.Clickable):

    def __init__(self, rgb, on_pick):
        super().__init__()
        self.S = 30
        self.setFixedSize(self.S + 6, self.S + 6)
        self.rgb = tuple(rgb)
        self.on_pick = on_pick
        self.selected = False

    def draw(self, selected):
        self.selected = selected
        self.update()

    def paintEvent(self, _e):
        p = QPainter(self)
        s, b = self.S, 2
        ink = ui.qc(ui.INK)
        if self.selected:
            p.fillRect(0, 0, s + 6, s + 6, ink)
            p.fillRect(b, b, s + 6 - 2 * b, s + 6 - 2 * b, ui.qc(ui.CARD))
        p.fillRect(3, 3, s, s, ink)
        p.fillRect(3 + b, 3 + b, s - 2 * b, s - 2 * b, QColor(*self.rgb))
        if self.selected:
            c = (s + 6) // 2
            p.fillRect(c - 5, c - 5, 10, 10, ink)
            p.fillRect(c - 5 + b, c - 5 + b, 10 - 2 * b, 10 - 2 * b, ui.qc(ui.WHITE))

    def mousePressEvent(self, _e):
        self.on_pick(self.rgb)


class Tile(QWidget):

    def __init__(self, bg):
        super().__init__()
        self.bg = bg
        self.pm = None
        self.setFixedSize(32 * SCALE + 4, 32 * SCALE + 4)

    def set_image(self, img):
        dpr = self.devicePixelRatioF()
        self.pm = QPixmap.fromImage(img.scaled(img.width() * SCALE, img.height() * SCALE))
        self.pm.setDevicePixelRatio(dpr)
        self.setFixedSize(int(round(self.pm.width() / dpr)) + 4, int(round(self.pm.height() / dpr)) + 4)
        self.update()

    def paintEvent(self, _e):
        p = QPainter(self)
        p.fillRect(self.rect(), ui.qc(ui.INK))
        p.fillRect(QRect(2, 2, self.width() - 4, self.height() - 4), QColor(*self.bg))
        if self.pm is not None:
            p.drawPixmap(2, 2, self.pm)


CURSOR_STATE = {"on": ("已开启", ui.GOOD), "old": ("已开启", ui.GOOD), "off": ("原版", ui.MUTED),
                "unknown": ("原版", ui.MUTED)}


class CursorPage(Page):
    key = "cursor"
    tab = "指针"
    when = "游戏运行时也能修改，立即生效"
    when_color = ui.MINT

    def build(self):
        cfg = cursor_mod.load()
        self.state_lab = ui.Label("", font=ui.f_zh(10, True))
        self.head_lay.addWidget(self.state_lab, 0, ui.Qt.AlignmentFlag.AlignVCenter)
        self.enabled = ui.Var(bool(cfg["on"]))
        self.color = tuple(cfg["color"])
        self.opacity = ui.Var(cfg["opacity"])
        self.outline = ui.Var(cfg["outline"])
        self._pending = None
        self._save_pending = None

        # ---- 左：设置
        card = ui.Card(self.view, "CURSOR", "指针设置", fill=ui.MINT)
        self.tg_on = ui.Toggle(None, self.enabled, command=self._toggle_on)
        card.row("启用自定义指针", self.tg_on,
                 help="开启后使用热切换自定义颜色指针；关闭或退出 HellBox 后立即恢复原版系统光标。")

        self._label(card, "颜色")
        sw, swl = ui.hbox()
        self.swatches = []
        for _name, rgb in cursor_mod.PRESETS.items():
            s = Swatch(rgb, self.set_color)
            swl.addWidget(s)
            swl.addSpacing(4)
            self.swatches.append(s)
        self.custom = Swatch(self.color, lambda _c: self.pick_color())
        swl.addSpacing(4)
        swl.addWidget(self.custom)
        swl.addSpacing(10)
        self.btn_pick = ui.Button(None, "自选", self.pick_color, padx=10, pady=2, font=ui.f_zh(9, True))
        swl.addWidget(self.btn_pick, 0, ui.Qt.AlignmentFlag.AlignVCenter)
        swl.addStretch(1)
        card.add(sw)

        self._label(card, "不透明度")
        self.op_text = ui.Label("", font=ui.f_mono(12, True))
        self.op_text.setFixedWidth(ui.chars(self.op_text.font(), 5))
        card.add(ui.line(ui.Slider(None, self.opacity, 30, 100, command=lambda final: self.schedule(final), width=250),
                         8, self.op_text))

        self._label(card, "黑边")
        w, lay = ui.hbox()
        lay.addWidget(ui.Toggle(None, self.outline, command=self._on_param_change), 0, ui.Qt.AlignmentFlag.AlignVCenter)
        lay.addStretch(1)
        card.add(w)

        self.hint = card.add(ui.text(card.body, "", muted=True, size=9), top=12)

        # ---- 右：预览
        pv = ui.Card(self.view, "PREVIEW", "预览", fill=ui.YELLOW)
        gw = QWidget()
        grid = QGridLayout(gw)
        grid.setContentsMargins(0, 0, 0, 0)
        grid.setHorizontalSpacing(8)
        grid.setVerticalSpacing(8)
        for c, (name, _bg) in enumerate(GROUNDS):
            grid.addWidget(ui.Label(name, font=ui.f_zh(9, True), fg=ui.MUTED), 0, c + 1, ui.Qt.AlignmentFlag.AlignCenter)
        self.tiles = {}
        for r, (key, name) in enumerate(ROWS):
            lab = ui.Label(name, font=ui.f_zh(9, True), fg=ui.MUTED)
            lab.setMinimumWidth(ui._tw(lab.font(), lab.text()) + 8)
            grid.addWidget(lab, r + 1, 0,
                           ui.Qt.AlignmentFlag.AlignRight | ui.Qt.AlignmentFlag.AlignVCenter)
            for c in range(len(GROUNDS)):
                t = Tile(GROUNDS[c][1])
                grid.addWidget(t, r + 1, c + 1)
                self.tiles[(key, c)] = t
        pv.add(gw, align=ui.CENTER)
        self.pv_note = pv.add(ui.text(pv.body, "", muted=True, size=9), top=10)

        self.view.row(card, pv, weights=(5, 4))
        self.update_labels()
        self.app.bg(cursor_mod.load_textures, self._loaded)

    def _label(self, card, s):
        card.add(ui.Label(s, font=ui.f_zh(10, True)), top=10 if card.blay.count() else 0)
        card.blay.addSpacing(4)

    # ---- 设置
    def current(self):
        cfg = cursor_mod.load()
        cfg.update(on=bool(self.enabled.get()), color=list(self.color), opacity=int(self.opacity.get()),
                   outline=bool(self.outline.get()))
        return cfg

    def _push_live(self, say_msg=False):
        cfg = self.current()
        try:
            msg = cursor_mod.apply_live(cfg)
            self.app.state["cursor"] = "on" if cfg["on"] else "off"
            self.sync()
            if say_msg:
                self.app.say(msg, "ok")
        except OSError as e:
            self.app.say(T("没有完成：{0}", e), "err")

    def _toggle_on(self):
        self._push_live(say_msg=True)

    def _on_param_change(self):
        self.refresh()
        self._push_live(say_msg=False)

    def set_color(self, rgb):
        self.color = tuple(rgb)
        self._on_param_change()

    def pick_color(self):
        c = QColorDialog.getColor(QColor(*self.color), self.app, "选指针颜色")
        if c.isValid():
            self.set_color((c.red(), c.green(), c.blue()))

    def update_labels(self):
        self.op_text.config(text=f"{int(self.opacity.get())}%")
        for s in self.swatches:
            s.draw(s.rgb == self.color)
        custom = self.color not in [s.rgb for s in self.swatches]
        self.custom.rgb = self.color
        self.custom.draw(True)
        self.custom.setVisible(custom)

    def schedule(self, final=False):
        self.op_text.config(text=f"{int(self.opacity.get())}%")
        ui.cancel(self._pending)
        self._pending = ui.after(60, self.refresh)
        ui.cancel(self._save_pending)
        if final:
            self._push_live(say_msg=False)
        else:
            self._save_pending = ui.after(180, lambda: self._push_live(say_msg=False))

    def refresh(self):
        self._pending = None
        self.update_labels()
        if not cursor_mod.ready():
            return
        cfg = self.current()
        for key, _name in ROWS:
            w, h, px = cursor_mod.make_pixels(cfg, "hud/cursors/" + key)
            for c, (_g, bg) in enumerate(GROUNDS):
                self.tiles[(key, c)].set_image(compose(w, h, px, bg))

    def _loaded(self, ok, res):
        if ok:
            self.pv_note.config(text="调节颜色、不透明度、黑边会立即热生效；关闭开关或关闭 HellBox 立刻恢复原版指针。\n“不瞄准”需要在游戏设置里开启“准星总是可见”。")
            self.refresh()
        else:
            self.pv_note.config(text=T('读不到原版指针预览：{0}（不影响游戏内热生效）', tr(str(res))), fg=ui.MUTED)
        self.sync()

    def sync(self):
        on = self.app.mod_on()
        live = on and not self.app.busy
        self.tg_on.set_enabled(live)
        if not on:
            self.hint.config(text="「核心」未开启，请先到「关于」页开启核心。", fg=ui.WARN)
        else:
            self.hint.config(text="热切换：不需要关闭游戏，调节参数 1 秒内生效。", fg=ui.MUTED)
        self.hint.setVisible(True)
        cur = "on" if self.enabled.get() else "off"
        text, color = CURSOR_STATE.get(cur, ("…", ui.MUTED))
        self.state_lab.config(text=T("现在：{0}", tr(text)), fg=color)
