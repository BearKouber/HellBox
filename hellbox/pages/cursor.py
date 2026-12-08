"""
指针页：调整指针颜色、不透明度和黑边，实时预览；设置只在安装或恢复时保存。
"""
from PySide6.QtCore import QPointF, QRect
from PySide6.QtGui import QColor, QImage, QPen, QPixmap, QRadialGradient
from PySide6.QtWidgets import QColorDialog, QGridLayout, QWidget

import aura_ring_mod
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
        with ui.painter(self) as p:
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
        with ui.painter(self) as p:
            p.fillRect(self.rect(), ui.qc(ui.INK))
            p.fillRect(QRect(2, 2, self.width() - 4, self.height() - 4), QColor(*self.bg))
            if self.pm is not None:
                p.drawPixmap(2, 2, self.pm)


class RingPreviewTile(QWidget):
    """在雪地/沙地/暗处底色上实时预览敌人地面光圈的柔和发光效果。"""

    def __init__(self, bg, rgb):
        super().__init__()
        self.bg = bg
        self.rgb = tuple(rgb)
        self.setFixedSize(68, 68)

    def set_color(self, rgb):
        self.rgb = tuple(rgb)
        self.update()

    def paintEvent(self, _e):
        with ui.painter(self) as p:
            p.fillRect(self.rect(), ui.qc(ui.INK))
            p.fillRect(QRect(2, 2, self.width() - 4, self.height() - 4), QColor(*self.bg))
            cx, cy = self.width() / 2.0, self.height() / 2.0
            r, g, b = self.rgb
            # 外圈柔和光晕（贴合原版 1d62 光圈质感）
            grad = QRadialGradient(QPointF(cx, cy), 28.0)
            grad.setColorAt(0.0, QColor(r, g, b, 0))
            grad.setColorAt(0.62, QColor(r, g, b, 30))
            grad.setColorAt(0.82, QColor(min(255, r + 50), min(255, g + 50), min(255, b + 50), 215))
            grad.setColorAt(0.93, QColor(r, g, b, 125))
            grad.setColorAt(1.0, QColor(r, g, b, 0))
            p.setPen(ui.Qt.PenStyle.NoPen)
            p.setBrush(grad)
            p.drawEllipse(QPointF(cx, cy), 28.0, 28.0)
            # 内环细亮圈
            p.setBrush(ui.Qt.BrushStyle.NoBrush)
            p.setPen(QPen(QColor(min(255, r + 70), min(255, g + 70), min(255, b + 70), 190), 1.6))
            p.drawEllipse(QPointF(cx, cy), 22.0, 22.0)


CURSOR_STATE = {"on": ("已替换", ui.GOOD), "old": ("待更新", ui.WARN), "off": ("原版", ui.MUTED),
                "unknown": ("无法识别", ui.BAD)}


class CursorPage(Page):
    key = "cursor"
    tab = "指针与光圈"
    when = "要先关游戏 · 装好后重新打开游戏生效"
    when_color = ui.DISABLED

    def build(self):
        cfg = cursor_mod.load()
        self.state_lab = ui.Label("", font=ui.f_zh(10, True))
        self.head_lay.addWidget(self.state_lab, 0, ui.Qt.AlignmentFlag.AlignVCenter)
        self.color = tuple(cfg["color"])
        self.opacity = ui.Var(cfg["opacity"])
        self.outline = ui.Var(cfg["outline"])
        self._pending = None

        # ---- 左：设置
        card = ui.Card(self.view, "CURSOR", "指针设置", fill=ui.MINT)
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
        card.add(ui.line(ui.Slider(None, self.opacity, 30, 100, command=lambda final: self.schedule(), width=250),
                         8, self.op_text))

        self._label(card, "黑边")
        w, lay = ui.hbox()
        lay.addWidget(ui.Toggle(None, self.outline, command=self.refresh), 0, ui.Qt.AlignmentFlag.AlignVCenter)
        lay.addStretch(1)
        card.add(w)

        self.btn_install = ui.Button(None, "应用到游戏", self.install, kind="primary")
        self.btn_restore = ui.Button(None, "恢复原版", self.restore)
        card.add(ui.line(self.btn_install, 14, self.btn_restore), top=18)
        self.hint = card.add(ui.text(card.body, "", muted=True, size=9), top=10)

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

        # ---- 下：光环 / 冠军怪地面光圈颜色（与指针同做法，单独打包敌人光圈粒子，不动电塔）
        acfg = aura_ring_mod.load()
        self.ring_color = tuple(acfg["color"])
        ring_card = ui.Card(self.view, "AURA RING", "光环与冠军怪光圈颜色", fill=ui.SKY)
        self._label(ring_card, "地面光圈颜色（只改敌人光环与冠军怪，不动电塔）")
        rsw, rswl = ui.hbox()
        self.ring_swatches = []
        for _name, rgb in aura_ring_mod.PRESETS.items():
            s = Swatch(rgb, self.set_ring_color)
            rswl.addWidget(s)
            rswl.addSpacing(4)
            self.ring_swatches.append(s)
        self.ring_custom = Swatch(self.ring_color, lambda _c: self.pick_ring_color())
        rswl.addSpacing(4)
        rswl.addWidget(self.ring_custom)
        rswl.addSpacing(10)
        self.btn_ring_pick = ui.Button(None, "自选", self.pick_ring_color, padx=10, pady=2, font=ui.f_zh(9, True))
        rswl.addWidget(self.btn_ring_pick, 0, ui.Qt.AlignmentFlag.AlignVCenter)
        rswl.addStretch(1)
        ring_card.add(rsw)

        self.btn_ring_install = ui.Button(None, "应用光圈颜色", self.install_ring, kind="primary")
        self.btn_ring_restore = ui.Button(None, "恢复原版蓝", self.restore_ring)
        ring_card.add(ui.line(self.btn_ring_install, 14, self.btn_ring_restore), top=14)
        self.ring_state_lab = ring_card.add(ui.text(ring_card.body, "", muted=True, size=9), top=8)

        rpv = ui.Card(self.view, "RING PREVIEW", "光圈预览", fill=ui.YELLOW)
        rgw = QWidget()
        rgrid = QGridLayout(rgw)
        rgrid.setContentsMargins(0, 0, 0, 0)
        rgrid.setHorizontalSpacing(10)
        rgrid.setVerticalSpacing(6)
        self.ring_tiles = []
        for c, (name, bg) in enumerate(GROUNDS):
            rgrid.addWidget(ui.Label(name, font=ui.f_zh(9, True), fg=ui.MUTED), 0, c, ui.Qt.AlignmentFlag.AlignCenter)
            rt = RingPreviewTile(bg, self.ring_color)
            rgrid.addWidget(rt, 1, c)
            self.ring_tiles.append(rt)
        rpv.add(rgw, align=ui.CENTER)
        rpv.add(ui.text(rpv.body, "保持与游戏原版电塔光圈一致的柔和发光画风。", muted=True, size=9), top=8)

        self.view.row(ring_card, rpv, weights=(5, 4))
        self.update_labels()
        self.update_ring_ui()
        self.app.bg(cursor_mod.load_textures, self._loaded)

    def _label(self, card, s):
        card.add(ui.Label(s, font=ui.f_zh(10, True)), top=10 if card.blay.count() else 0)
        card.blay.addSpacing(4)

    # ---- 设置
    def current(self):
        cfg = cursor_mod.load()
        cfg.update(color=list(self.color), opacity=int(self.opacity.get()),
                   outline=bool(self.outline.get()))
        return cfg

    def set_color(self, rgb):
        self.color = tuple(rgb)
        self.refresh()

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
        self._sync_cursor_apply_btn()

    def schedule(self):
        self.op_text.config(text=f"{int(self.opacity.get())}%")
        self._sync_cursor_apply_btn()
        ui.cancel(self._pending)
        self._pending = ui.after(60, self.refresh)

    def _is_cursor_same_as_installed(self):
        icfg = cursor_mod.installed_cfg()
        if icfg is None and self.app.state.get("cursor") == "on":
            saved = cursor_mod.load()
            if saved.get("on"):
                icfg = saved
        if not isinstance(icfg, dict):
            return False
        cur = self.current()
        return (
            list(icfg.get("color") or [])[:3] == list(cur.get("color") or [])[:3]
            and int(icfg.get("opacity", 100)) == int(cur.get("opacity", 100))
            and bool(icfg.get("outline", True)) == bool(cur.get("outline", True))
            and str(icfg.get("mode", "keep")) == str(cur.get("mode", "keep"))
        )

    def _sync_cursor_apply_btn(self):
        running = bool(self.app.state.get("running"))
        ok = not self.app.busy and not running and cursor_mod.ready()
        already = self._is_cursor_same_as_installed()
        self.btn_install.set_text("当前已是此颜色" if already else "应用到游戏")
        self.btn_install.set_enabled(ok and not already)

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
            self.pv_note.config(text="这里只是预览，点击「装到游戏里」才会生效。\n“不瞄准”需要在游戏设置里开启“准星总是可见”。")
            self.refresh()
        else:
            self.pv_note.config(text=T('读不到原版指针：{0}', tr(str(res))), fg=ui.BAD)
        self.sync()

    # ---- 装 / 还原
    def install(self):
        cfg = self.current()

        def action():
            cursor_mod.save(cfg)
            return cursor_mod.install() + "重新打开游戏就生效。"

        self.app.run(action, working="正在装指针…（大概十几秒）")

    def restore(self):
        cfg = self.current()

        def action():
            cursor_mod.save(cfg)
            return cursor_mod.restore() + "重新打开游戏就生效。"

        self.app.run(action, working="正在恢复原版指针…")

    def set_ring_color(self, rgb):
        self.ring_color = tuple(rgb)
        self.update_ring_ui()

    def pick_ring_color(self):
        c = QColorDialog.getColor(QColor(*self.ring_color), self.app, "选光圈颜色")
        if c.isValid():
            self.set_ring_color((c.red(), c.green(), c.blue()))

    def update_ring_ui(self):
        for s in self.ring_swatches:
            s.draw(s.rgb == self.ring_color)
        custom = self.ring_color not in [s.rgb for s in self.ring_swatches]
        self.ring_custom.rgb = self.ring_color
        self.ring_custom.draw(True)
        self.ring_custom.setVisible(custom)
        for rt in self.ring_tiles:
            rt.set_color(self.ring_color)
        self._sync_ring_apply_btn()

    def _is_ring_same_as_installed(self):
        ic = aura_ring_mod.installed_color()
        return ic is not None and tuple(ic) == tuple(self.ring_color)

    def _sync_ring_apply_btn(self):
        running = bool(self.app.state.get("running"))
        ring_ok = not self.app.busy and not running
        already = self._is_ring_same_as_installed()
        self.btn_ring_install.set_text("当前已是此颜色" if already else "应用光圈颜色")
        self.btn_ring_install.set_enabled(ring_ok and not already)

    def install_ring(self):
        col = list(self.ring_color)

        def action():
            return aura_ring_mod.install(col)

        self.app.run(action, working="正在打包敌人光圈颜色…")

    def restore_ring(self):
        def action():
            return aura_ring_mod.restore()

        self.app.run(action, working="正在恢复原版蓝色光圈…")

    def sync(self):
        running = bool(self.app.state["running"])
        ok = not self.app.busy and not running and cursor_mod.ready()
        self._sync_cursor_apply_btn()
        self.btn_restore.set_enabled(ok and self.app.state["cursor"] != "off")
        self.hint.config(text="游戏正在运行，请先关闭游戏再安装。" if running else "", fg=ui.WARN)
        self.hint.setVisible(running)
        text, color = CURSOR_STATE.get(self.app.state.get("cursor"), ("…", ui.MUTED))
        self.state_lab.config(text=T("现在：{0}", tr(text)), fg=color)
        ring_ok = not self.app.busy and not running
        self._sync_ring_apply_btn()
        rst = aura_ring_mod.status()
        self.btn_ring_restore.set_enabled(ring_ok and rst != "off")
        rtext, rcol = CURSOR_STATE.get(rst, ("…", ui.MUTED))
        self.ring_state_lab.config(text=T("光圈状态：{0}", tr(rtext)), fg=rcol)
