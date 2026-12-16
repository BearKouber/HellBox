"""
自定义修正参数导出 / 导入弹窗（V1.20.0）：
- ExportModifierDialog：开发者版在「数据」页一键把当前启用项打包成「超短码（H1...）」或「纯数字码（81...）」
- ImportModifierDialog：发行版/玩法页或开发者版粘贴代码，自动校验 CRC16 并翻译成人话说明书后再导入
"""
from PySide6.QtCore import QPoint, QRect, Qt
from PySide6.QtGui import QGuiApplication
from PySide6.QtWidgets import QDialog, QFrame, QGridLayout, QPlainTextEdit, QScrollArea, QVBoxLayout, QWidget

import ui
from pages import custom_modifiers as cm

try:
    from i18n import T, tr
except ImportError:
    def tr(s):
        return s

    def T(template, *args, **kw):
        return template.format(*args, **kw)

VC = Qt.AlignmentFlag.AlignVCenter

_SCROLLBAR_CSS = (
    f"QScrollBar:vertical{{background:{ui.INSET};width:8px;margin:2px;border:none;}}"
    f"QScrollBar::handle:vertical{{background:{ui.INK};min-height:28px;border:none;}}"
    "QScrollBar::add-line:vertical,QScrollBar::sub-line:vertical{height:0px;border:none;background:none;}"
    "QScrollBar::add-page:vertical,QScrollBar::sub-page:vertical{background:none;}"
)


def _code_box(readonly=False, height=84):
    ed = QPlainTextEdit()
    ed.setReadOnly(readonly)
    ed.setFont(ui.f_mono(10, True))
    ed.setFixedHeight(ui.px(height))
    ed.setStyleSheet(
        f"QPlainTextEdit {{ background: {ui.WHITE}; color: {ui.INK}; "
        f"border: 2px solid {ui.INK}; padding: 6px; }}" + _SCROLLBAR_CSS
    )
    return ed


class _DetailScrollText(QPlainTextEdit):
    """带黑边凹槽（或无边框内嵌）与复古滚动条的只读多行详情框，长文本自动出滚动条且支持选中复制。"""

    def __init__(self, text="", *, fg=ui.INK, height=168, framed=True):
        super().__init__()
        self.setReadOnly(True)
        self.setFont(ui.f_zh(9))
        self.setFixedHeight(ui.px(height))
        self._framed = bool(framed)
        self._fg = None
        self._raw = None
        self.setFrameShape(QFrame.Shape.NoFrame)
        self.config(text=text, fg=fg)

    def config(self, text=None, fg=None):
        if fg is not None and fg != self._fg:
            self._fg = fg
            border_css = f"border: 2px solid {ui.INK}; padding: 6px 8px;" if self._framed else "border: none; padding: 0px 4px 0px 0px;"
            self.setStyleSheet(
                f"QPlainTextEdit {{ background: {ui.PANEL}; color: {fg}; {border_css} "
                f"selection-background-color: {ui.MINT}; selection-color: {ui.INK}; }}"
                + _SCROLLBAR_CSS
            )
        if text is not None:
            shown = tr(text)
            if shown != self._raw:
                self._raw = shown
                self.setPlainText(shown)
                self.verticalScrollBar().setValue(0)


class _BaseDialog(QDialog):
    def __init__(self, parent, title, fill=ui.SKY, min_w=520):
        super().__init__(parent)
        self.setWindowFlags(Qt.WindowType.Dialog | Qt.WindowType.FramelessWindowHint)
        self.setAttribute(Qt.WidgetAttribute.WA_TranslucentBackground)
        self.setModal(True)
        self._drag_offset = None
        outer = QVBoxLayout(self)
        outer.setContentsMargins(0, 0, 0, 0)
        self.box = ui.Box(self, fill=ui.CARD, border=2, shadow=6, pad=(18, 14, 18, 14))
        self.box.setMinimumWidth(ui.px(min_w))
        self.box.setMaximumWidth(ui.px(640))
        outer.addWidget(self.box)

        self._head, hl = ui.hbox(spacing=10)
        hl.addWidget(ui.Label(title, font=ui.f_zh(12, True)), 0, VC)
        hl.addStretch(1)
        self._btn_close_x = ui.Button(None, "×", self.reject, font=ui.f_zh(10, True), padx=8, pady=1, shadow=2)
        hl.addWidget(self._btn_close_x, 0, VC)
        self.box.lay.addWidget(self._head)
        self.box.lay.addSpacing(10)

    def _avail_geometry(self) -> QRect:
        par = self.parentWidget()
        scr = None
        if par is not None:
            win = par.window()
            scr = QGuiApplication.screenAt(win.mapToGlobal(win.rect().center()))
        if scr is None:
            scr = self.screen() or QGuiApplication.primaryScreen()
        return scr.availableGeometry() if scr is not None else QRect(0, 0, 1280, 720)

    def _fit_to_screen(self, *, recenter=False):
        avail = self._avail_geometry()
        max_h = max(360, avail.height() - 16)
        self.setMaximumHeight(max_h)
        self.box.setMaximumHeight(max_h)
        self.adjustSize()
        w, h = self.width(), self.height()
        if recenter:
            par = self.parentWidget()
            if par is not None:
                win = par.window()
                c = win.mapToGlobal(win.rect().center())
                x, y = c.x() - w // 2, c.y() - h // 2
            else:
                c = avail.center()
                x, y = c.x() - w // 2, c.y() - h // 2
        else:
            x, y = self.x(), self.y()
        x = max(avail.left() + 8, min(x, avail.right() - w - 7))
        y = max(avail.top() + 8, min(y, avail.bottom() - h - 7))
        self.move(x, y)

    def showEvent(self, e):
        super().showEvent(e)
        self._fit_to_screen(recenter=True)

    def mousePressEvent(self, e):
        if e.button() == Qt.MouseButton.LeftButton and e.position().y() <= 46:
            close_pos = self._btn_close_x.mapFrom(self, e.position().toPoint())
            if not self._btn_close_x.rect().contains(close_pos):
                self._drag_offset = e.globalPosition().toPoint() - self.frameGeometry().topLeft()
                e.accept()
                return
        super().mousePressEvent(e)

    def mouseMoveEvent(self, e):
        if self._drag_offset is not None and (e.buttons() & Qt.MouseButton.LeftButton):
            avail = self._avail_geometry()
            target = e.globalPosition().toPoint() - self._drag_offset
            x = max(avail.left() - self.width() + 80, min(target.x(), avail.right() - 80))
            y = max(avail.top(), min(target.y(), avail.bottom() - 44))
            self.move(x, y)
            e.accept()
            return
        super().mouseMoveEvent(e)

    def mouseReleaseEvent(self, e):
        if e.button() == Qt.MouseButton.LeftButton and self._drag_offset is not None:
            self._drag_offset = None
            e.accept()
            return
        super().mouseReleaseEvent(e)


class ExportModifierDialog(_BaseDialog):
    def __init__(self, parent, payload, on_add_to_play=None, init_meta=None, on_open_workshop=None):
        super().__init__(parent, "导出分享码", fill=ui.YELLOW, min_w=560)
        self.payload = cm.normalize_payload(payload)
        self.on_add_to_play = on_add_to_play
        self.on_open_workshop = on_open_workshop
        self.code = ""
        meta = init_meta or {}

        # 作用域 + 自动人话摘要
        scope = cm.modifier_scope(self.payload)
        if scope == "team":
            scope_tag, scope_fill, scope_text = "全队（房主定）", ui.MINT, "全队生效（房主开即可，队友无需装 HellBox）"
        elif scope == "multi":
            scope_tag, scope_fill, scope_text = "需 13 人房", ui.YELLOW, "含 Boss 召唤：单人可直接玩，联机需开 13 人房"
        else:
            scope_tag, scope_fill, scope_text = "客机也要装", ui.SKY, "全队需装 HellBox 并启用同一份分享码（含客户端规则/改数）"
        self.box.lay.addWidget(ui.line(
            ui.Tag(None, scope_tag, fill=scope_fill, font=ui.f_zh(8, True)),
            8, ui.Label(scope_text, font=ui.f_zh(9), fg=ui.MUTED),
        ))
        self.box.lay.addSpacing(8)

        lines = cm.describe_modifier(self.payload)
        avail_h = self._avail_geometry().height()
        sum_h = max(76, min(124, avail_h - 440))
        sum_ed = _DetailScrollText("\n".join("· " + x for x in lines), fg=ui.INK, height=sum_h, framed=True)
        self.box.lay.addWidget(sum_ed)
        self.box.lay.addSpacing(10)

        # 名称 / 简介 / 配色
        self.v_name = ui.Var(meta.get("name") or cm.auto_name(self.payload))
        self.v_desc = ui.Var(meta.get("desc") or "")
        self.v_color = ui.Var(int(meta.get("color_idx") or 0))
        e_name = ui.Entry(None, self.v_name, width=20, font=ui.f_zh(10), pad=(6, 3))
        e_name.edit.textChanged.connect(lambda _t: self._regen())
        color_opts = [(i, name) for i, (_hex, name) in enumerate(cm.CARD_COLORS)]
        dd_col = ui.Dropdown(None, color_opts, self.v_color, command=lambda _v: self._regen())
        self.box.lay.addWidget(ui.line(
            ui.Label("名称", font=ui.f_zh(9, True), fg=ui.MUTED), 6, e_name,
            12, ui.Label("卡片颜色", font=ui.f_zh(9, True), fg=ui.MUTED), 6, dd_col,
        ))
        self.box.lay.addSpacing(6)

        e_desc = ui.Entry(None, self.v_desc, width=36, font=ui.f_zh(9), pad=(6, 3))
        e_desc.edit.setPlaceholderText(tr("可选简介（留空可让分享码更短，导入时会自动生成说明）"))
        e_desc.edit.textChanged.connect(lambda _t: self._regen())
        self.box.lay.addWidget(ui.line(ui.Label("简介", font=ui.f_zh(9, True), fg=ui.MUTED), 6, e_desc))
        self.box.lay.addSpacing(10)

        # 编码格式选择：超短码 vs 纯数字码 + 是否附带名称
        self.v_fmt = ui.Var("short")
        seg_fmt = ui.Segmented(None, [("short", "超短码 (最短)"), ("digits", "纯数字码 (0-9)")],
                               self.v_fmt, command=lambda _v: self._regen(),
                               font=ui.f_zh(9, True), padx=10, pady=3, shadow=2)
        self.v_meta = ui.Var(False)
        cb_meta = ui.CheckBox(None, "分享码内附带名称与简介（取消勾选更短）", self.v_meta,
                              command=self._regen, font=ui.f_zh(9))
        self.box.lay.addWidget(ui.line(seg_fmt, 12, cb_meta))
        self.box.lay.addSpacing(8)

        # 实时分享码框 + 长度提示
        self.len_lab = ui.Label("", font=ui.f_zh(9, True), fg=ui.GOOD)
        self.box.lay.addWidget(self.len_lab)
        self.box.lay.addSpacing(4)
        self.code_ed = _code_box(readonly=True, height=84)
        self.box.lay.addWidget(self.code_ed)
        self.box.lay.addSpacing(12)

        # 底部按钮
        self.tip_lab = ui.Label("", font=ui.f_zh(9, True), fg=ui.GOOD)
        btn_copy = ui.Button(None, "复制分享码", self._copy, kind="accent", font=ui.f_zh(10, True), padx=12, pady=4, shadow=3)
        btns = [self.tip_lab, "<>"]
        if self.on_open_workshop is not None:
            btns += [ui.Button(None, "送入工坊修改", self._open_workshop, kind="primary",
                               font=ui.f_zh(9, True), padx=10, pady=4, shadow=2), 8]
        if self.on_add_to_play is not None:
            btns += [ui.Button(None, "加入「玩法 → 修正参数」", self._add_play, kind="primary",
                               font=ui.f_zh(9, True), padx=10, pady=4, shadow=2), 8]
        btns += [btn_copy, 8, ui.Button(None, "完成", self.accept, font=ui.f_zh(9, True), padx=10, pady=4, shadow=2)]
        self.box.lay.addWidget(ui.line(*btns))

        self._regen()

    def _current_meta(self):
        return {
            "name": (self.v_name.get() or "").strip(),
            "desc": (self.v_desc.get() or "").strip(),
            "color_idx": int(self.v_color.get() or 0),
        }

    def _regen(self):
        fmt = self.v_fmt.get()
        inc = bool(self.v_meta.get())
        self.code = cm.encode_code(self.payload, self._current_meta(), fmt=fmt, include_meta=inc)
        self.code_ed.setPlainText(self.code)
        kind_lab = tr("纯数字") if fmt == "digits" else tr("超短码（数字+字母，双击可全选）")
        self.len_lab.config(text=T("导出结果：{0} 位 · {1}", len(self.code), kind_lab))

    def _copy(self):
        QGuiApplication.clipboard().setText(self.code)
        self.tip_lab.config(text="已复制到剪贴板！", fg=ui.GOOD)

    def _open_workshop(self):
        cb = self.on_open_workshop
        if cb is None:
            return
        meta = self._current_meta()
        payload = self.payload
        self.accept()
        cb(meta, payload)

    def _add_play(self):
        if self.on_add_to_play is None:
            return
        item = cm.make_item(self._current_meta(), self.payload, code=self.code, enabled=False)
        res = self.on_add_to_play(item)
        if isinstance(res, tuple):
            msg, ok = res
            self.tip_lab.config(text=msg, fg=ui.GOOD if ok else ui.WARN)
        else:
            self.tip_lab.config(text=T("已加入「玩法 → 修正参数」：{0}", item["name"]), fg=ui.GOOD)


class ImportModifierDialog(_BaseDialog):
    def __init__(self, parent, mode="play"):
        title = "导入分享码" if mode == "play" else "从分享码载入工坊"
        super().__init__(parent, title, fill=ui.MINT, min_w=540)
        self.mode = mode
        self.parsed = None  # (meta, payload, clean_code)

        hint = ("粘贴别人分享的分享码，下面会自动翻译出具体改了什么，确认无误再导入。"
                if mode == "play" else
                "粘贴任意分享码，将自动拆解并填入工坊对应参数项，方便查看细节与继续修改。")
        self.box.lay.addWidget(ui.Label(hint, font=ui.f_zh(9), fg=ui.MUTED, wrap=True))
        self.box.lay.addSpacing(8)

        self.code_ed = _code_box(readonly=False, height=76)
        self.code_ed.setPlaceholderText(tr("在此粘贴分享码"))
        self.code_ed.textChanged.connect(self._on_text)
        self.box.lay.addWidget(self.code_ed)
        self.box.lay.addSpacing(6)

        self.status_lab = ui.Label("等待输入分享码…", font=ui.f_zh(9, True), fg=ui.MUTED)
        btn_paste = ui.Button(None, "从剪贴板粘贴", self._paste, font=ui.f_zh(9, True), padx=10, pady=2, shadow=2)
        self.box.lay.addWidget(ui.line(self.status_lab, "<>", btn_paste))
        self.box.lay.addSpacing(8)

        # 名称编辑行（仅 play 模式显示，允许重命名无名超短码）
        self.v_name = ui.Var("")
        self.name_entry = ui.Entry(None, self.v_name, width=22, font=ui.f_zh(10), pad=(6, 3))
        self.name_row = ui.line(ui.Label("卡片名称", font=ui.f_zh(9, True), fg=ui.MUTED), 8, self.name_entry)
        self.name_row.setVisible(mode == "play")
        self.box.lay.addWidget(self.name_row)
        if mode == "play":
            self.box.lay.addSpacing(8)

        # 人话说明书预览盒（带限高滚动条，适配高 DPI / 小分辨率笔记本屏幕）
        avail_h = self._avail_geometry().height()
        prev_h = max(108, min(184, avail_h - 375))
        self.preview_lab = _DetailScrollText(
            "粘贴有效分享码后，这里会显示完整改动明细与联机范围。",
            fg=ui.MUTED,
            height=prev_h,
            framed=True,
        )
        self.box.lay.addWidget(self.preview_lab)
        self.box.lay.addSpacing(12)

        ok_text = "导入分享码" if mode == "play" else "载入到工坊"
        self.btn_ok = ui.Button(None, ok_text, self._confirm, kind="accent", font=ui.f_zh(10, True), padx=14, pady=4, shadow=3)
        self.btn_ok.set_enabled(False)
        self.box.lay.addWidget(ui.line("<>", self.btn_ok, 8, ui.Button(None, "取消", self.reject, font=ui.f_zh(9, True), padx=10, pady=4, shadow=2)))

    def _paste(self):
        txt = QGuiApplication.clipboard().text() or ""
        if txt.strip():
            self.code_ed.setPlainText(txt.strip())

    def _on_text(self):
        raw = self.code_ed.toPlainText().strip()
        if not raw:
            self.parsed = None
            self.btn_ok.set_enabled(False)
            self.status_lab.config(text="等待输入分享码…", fg=ui.MUTED)
            self.preview_lab.config(text="粘贴有效分享码后，这里会显示完整改动明细与联机范围。", fg=ui.MUTED)
            return
        try:
            meta, payload = cm.decode_code(raw)
        except Exception as e:
            self.parsed = None
            self.btn_ok.set_enabled(False)
            self.status_lab.config(text=T("解析失败：{0}", e), fg=ui.BAD)
            self.preview_lab.config(text="请检查分享码是否完整。", fg=ui.MUTED)
            return
        if cm.payload_empty(payload):
            self.parsed = None
            self.btn_ok.set_enabled(False)
            self.status_lab.config(text="这份分享码里没有任何非原版改动。", fg=ui.WARN)
            return

        clean_code = "".join(raw.split()).replace("-", "")
        self.parsed = (meta, payload, clean_code)
        self.btn_ok.set_enabled(True)
        scope = cm.modifier_scope(payload)
        if scope == "team":
            scope_zh = tr("全队（房主定），队友无需装 HellBox")
        elif scope == "multi":
            scope_zh = tr("需 13 人房（单人可直接玩，含 Boss 召唤）")
        else:
            scope_zh = tr("客机也要装（全队装 HellBox 并用同一份分享码）")
        self.status_lab.config(text=T("校验通过 · {0}", scope_zh), fg=ui.GOOD)
        if self.mode == "play":
            self.v_name.set(tr((meta.get("name") or "").strip()) or cm.auto_name(payload))
        lines = cm.describe_modifier(payload)
        self.preview_lab.config(text="\n".join("· " + x for x in lines), fg=ui.INK)
        if self.isVisible():
            self._fit_to_screen(recenter=False)

    def _confirm(self):
        if not self.parsed:
            return
        meta, payload, clean_code = self.parsed
        if self.mode == "play":
            meta = dict(meta)
            meta["name"] = (self.v_name.get() or "").strip() or cm.auto_name(payload)
            self.result_item = cm.make_item(meta, payload, code=clean_code, enabled=True)
        else:
            self.result_data = (meta, payload)
        self.accept()


class RandomGameplayDialog(_BaseDialog):
    """随机玩法生成器弹窗（支持玩法页直接摇出开玩，也支持开发者版摇出后继续微调）。"""

    def __init__(self, parent, mode="play"):
        super().__init__(parent, "随机玩法与官方预设", fill=ui.YELLOW, min_w=580)
        self.mode = mode
        self.cur_meta = None
        self.cur_payload = None
        self.cur_code = ""
        self.cur_preset_code = ""

        from pages import random_gameplay as rg

        self.v_style = ui.Var("chaos")
        seg_style = ui.Segmented(
            None,
            [("chaos", "全维度大乱炖"), ("fun", "开黑整活"), ("hardcore", "高难受苦"), ("roguelike", "肉鸽爽局")],
            self.v_style, command=lambda _v: self._roll(),
            font=ui.f_zh(9, True), padx=8, pady=3, shadow=2,
        )
        btn_roll = ui.Button(None, "再摇一次", self._roll, kind="accent", font=ui.f_zh(10, True), padx=12, pady=3, shadow=3)
        self.box.lay.addWidget(ui.line(seg_style, "<>", btn_roll))
        self.box.lay.addSpacing(8)

        # 官方 20 套模式速选
        self.v_official = ui.Var(0)
        off_opts = [(0, tr("— 或直接挑选 20 套官方预设 —"))] + [(m["pid"], f"P1{m['pid']} · {tr(m['name'])}") for m in rg.OFFICIAL_MODES]
        dd_off = ui.Dropdown(None, off_opts, self.v_official, command=self._pick_official)
        self.box.lay.addWidget(ui.line(ui.Label("官方预设", font=ui.f_zh(9, True), fg=ui.MUTED), 8, dd_off))
        self.box.lay.addSpacing(10)

        # 结果预览卡（中间明细区可滚动，防止大乱炖词条过多撑出屏幕）
        avail_h = self._avail_geometry().height()
        det_h = max(104, min(176, avail_h - 365))
        self.res_box = ui.Box(None, fill=ui.PANEL, border=2, shadow=3, pad=(12, 10, 12, 10))
        self.title_lab = ui.Label("", font=ui.f_zh(12, True), fg=ui.INK)
        self.scope_tag = ui.Tag(None, "", fill=ui.MINT, font=ui.f_zh(8, True))
        self.res_box.lay.addWidget(ui.line(self.title_lab, "<>", self.scope_tag))
        self.res_box.lay.addSpacing(6)
        self.detail_lab = _DetailScrollText("", fg=ui.INK, height=det_h, framed=False)
        self.res_box.lay.addWidget(self.detail_lab)
        self.res_box.lay.addSpacing(8)
        self.code_lab = ui.Label("", font=ui.f_mono(9, True), fg=ui.MUTED, wrap=True)
        self.res_box.lay.addWidget(self.code_lab)
        self.box.lay.addWidget(self.res_box)
        self.box.lay.addSpacing(12)

        self.tip_lab = ui.Label("", font=ui.f_zh(9, True), fg=ui.GOOD)
        btn_copy = ui.Button(None, "复制分享码", self._copy, font=ui.f_zh(9, True), padx=10, pady=4, shadow=2)
        ok_txt = "采用并加入玩法卡片" if mode == "play" else "载入到数据工坊继续微调"
        btn_ok = ui.Button(None, ok_txt, self._confirm, kind="primary", font=ui.f_zh(10, True), padx=14, pady=4, shadow=3)
        self.box.lay.addWidget(ui.line(self.tip_lab, "<>", btn_copy, 8, btn_ok, 8,
                                       ui.Button(None, "取消", self.reject, font=ui.f_zh(9, True), padx=10, pady=4, shadow=2)))

        self._roll()

    def _show_result(self, meta, payload, preset_code=""):
        self.cur_meta = meta
        self.cur_payload = payload
        self.cur_preset_code = preset_code
        self.cur_code = preset_code or cm.encode_code(payload, meta, fmt="short", include_meta=False)
        self.title_lab.config(text=tr(meta.get("name")) or cm.auto_name(payload))
        scope = cm.modifier_scope(payload)
        if scope == "team":
            self.scope_tag.set_text("全队（房主定）", ui.MINT)
        elif scope == "multi":
            self.scope_tag.set_text("需 13 人房", ui.YELLOW)
        else:
            self.scope_tag.set_text("客机也要装", ui.SKY)
        lines = cm.describe_modifier(payload)
        self.detail_lab.config(text="\n".join("· " + x for x in lines))
        if self.isVisible():
            self._fit_to_screen(recenter=False)
        d_code = cm.encode_code(payload, meta, fmt="digits", include_meta=False)
        if preset_code:
            self.code_lab.config(text=T("预设分享码：{0}（仅 {1} 位）", preset_code, len(preset_code)))
        else:
            self.code_lab.config(text=T("分享码（{0} 位）：{1}\n纯数字（{2} 位）：{3}",
                                        len(self.cur_code), self.cur_code, len(d_code),
                                        d_code[:56] + ("…" if len(d_code) > 56 else "")))
        self.tip_lab.config(text="")

    def _roll(self):
        from pages import random_gameplay as rg
        self.v_official.set(0)
        meta, payload, _picked = rg.generate_random_gameplay(style=self.v_style.get())
        self._show_result(meta, payload, preset_code="")

    def _pick_official(self, pid):
        if not pid:
            return
        from pages import random_gameplay as rg
        m = rg.OFFICIAL_BY_PID.get(int(pid))
        if not m:
            return
        meta = {"name": tr(m["name"]), "desc": tr(m["desc"]), "color_idx": m["color_idx"]}
        self._show_result(meta, cm.normalize_payload(m["payload"]), preset_code=f"P1{m['pid']}")

    def _copy(self):
        QGuiApplication.clipboard().setText(self.cur_code)
        self.tip_lab.config(text="已复制分享码！", fg=ui.GOOD)

    def _confirm(self):
        if not self.cur_payload:
            return
        if self.mode == "play":
            self.result_item = cm.make_item(self.cur_meta, self.cur_payload, code=self.cur_code, enabled=True)
        else:
            self.result_data = (self.cur_meta, self.cur_payload)
        self.accept()


class HostModifierDetailDialog(_BaseDialog):
    """客机查看房主房间或单张修正参数卡的完整详细参数弹窗（可滚动、分组清晰、支持复制与保存）。"""

    def __init__(self, parent, title, sections, subtitle="", scope="", rating=None,
                 cards=None, share_code="", on_save=None, extra_note=""):
        super().__init__(parent, title, fill=ui.SKY, min_w=620)
        self.box.setMaximumWidth(ui.px(760))
        self._title = title
        self._sections = list(sections or [])
        self._subtitle = subtitle or ""
        self._cards = list(cards or [])
        self._share_code = (share_code or "").strip()
        self._on_save = on_save

        # 顶部标签栏：作用域 + 难度/混乱度 + 改动项总数
        meta_parts = []
        self._scope_text = ""
        if scope == "team":
            self._scope_text = tr("全队（房主定）")
            meta_parts.append(ui.Tag(None, "全队（房主定）", fill=ui.MINT, font=ui.f_zh(8, True)))
        elif scope == "multi":
            self._scope_text = tr("需 13 人房")
            meta_parts.append(ui.Tag(None, "需 13 人房", fill=ui.YELLOW, font=ui.f_zh(8, True)))
        elif scope == "self":
            self._scope_text = tr("客机也要装")
            meta_parts.append(ui.Tag(None, "客机也要装", fill=ui.SKY, font=ui.f_zh(8, True)))

        self._rating_text = ""
        if isinstance(rating, (tuple, list)) and len(rating) == 2 and (rating[0] or rating[1]):
            self._rating_text = T("难度 {0}/5 · 混乱度 {1}/5", rating[0], rating[1])
            if meta_parts:
                meta_parts.append(6)
            meta_parts.append(ui.Tag(None, self._rating_text, fill=ui.PANEL, font=ui.f_zh(8, True)))

        total_n = cm.count_section_items(self._sections)
        if meta_parts:
            meta_parts.append(6)
        meta_parts.append(ui.Tag(None, T("共 {0} 项修改", total_n), fill=ui.YELLOW, font=ui.f_zh(8, True)))
        self.box.lay.addWidget(ui.line(*meta_parts))

        if self._subtitle:
            self.box.lay.addSpacing(6)
            self.box.lay.addWidget(ui.Label(self._subtitle, font=ui.f_zh(9), fg=ui.MUTED, wrap=True))

        if self._cards:
            cnames = [tr(c.get("name") or "") for c in self._cards if c.get("name")]
            if cnames:
                self.box.lay.addSpacing(6)
                self.box.lay.addWidget(ui.Label(
                    T("已启用卡片（{0}）：{1}", len(cnames), tr("、").join(cnames)),
                    font=ui.f_zh(9, True), fg=ui.INK, wrap=True,
                ))

        if extra_note:
            self.box.lay.addSpacing(6)
            self.box.lay.addWidget(ui.Label(extra_note, font=ui.f_zh(9), fg=ui.MUTED, wrap=True))

        self.box.lay.addSpacing(8)

        # 可滚动分组参数清单
        avail_h = self._avail_geometry().height()
        sec_max_h = max(180, min(440, avail_h - 230))
        scroll = QScrollArea()
        scroll.setWidgetResizable(True)
        scroll.setFrameShape(QFrame.Shape.NoFrame)
        scroll.setHorizontalScrollBarPolicy(Qt.ScrollBarPolicy.ScrollBarAlwaysOff)
        scroll.setMinimumHeight(ui.px(min(180, sec_max_h)))
        scroll.setMaximumHeight(ui.px(sec_max_h))
        scroll.setStyleSheet("QScrollArea { background: transparent; border: none; }" + _SCROLLBAR_CSS)

        content = QWidget()
        content.setStyleSheet("background: transparent;")
        clay = QVBoxLayout(content)
        clay.setContentsMargins(0, 0, 6, 0)
        clay.setSpacing(8)

        if not self._sections:
            empty_box = ui.Box(None, fill=ui.PANEL, border=2, shadow=2, pad=(12, 10, 12, 10))
            empty_box.lay.addWidget(ui.Label(
                "未解析到具体参数条目（可能因房主卡片分享码超长被省略，可点「查看详细参数」查看房间总生效配置）。",
                font=ui.f_zh(9), fg=ui.MUTED, wrap=True,
            ))
            clay.addWidget(empty_box)
        else:
            for sec in self._sections:
                items = sec.get("items") or []
                if not items:
                    continue
                sbox = ui.Box(None, fill=ui.PANEL, border=2, shadow=2, pad=(10, 8, 10, 8))
                sbox.lay.addWidget(ui.line(
                    ui.Tag(None, sec["title"], fill=sec.get("color") or ui.SKY, font=ui.f_zh(9, True)),
                    8,
                    ui.Label(T("{0} 项", len(items)), font=ui.f_zh(8, True), fg=ui.MUTED),
                ))
                sbox.lay.addSpacing(4)

                last_grp = None
                for it in items:
                    grp = (it.get("group") or "").strip()
                    if grp and grp != last_grp:
                        if last_grp is not None:
                            sbox.lay.addSpacing(4)
                        sbox.lay.addWidget(ui.Label(grp, font=ui.f_zh(9, True), fg=ui.INK, wrap=True))
                        last_grp = grp

                    nm = (it.get("name") or "").strip()
                    val = (it.get("value") or "").strip()
                    dflt = (it.get("default") or "").strip()
                    row_w, row_lay = ui.hbox(spacing=8, margins=(10 if grp else 2, 1, 0, 1))
                    if nm:
                        left_lab = ui.Label("· " + nm, font=ui.f_zh(9), fg=ui.INK, wrap=True)
                        row_lay.addWidget(left_lab, 2, VC)
                        val_txt = val
                        if dflt:
                            val_txt = T("{0}（原版：{1}）", val, dflt)
                        right_lab = ui.Label(val_txt, font=ui.f_zh(9, True), fg=ui.INK, wrap=True)
                        right_lab.setAlignment(Qt.AlignmentFlag.AlignRight | VC)
                        row_lay.addWidget(right_lab, 3, VC)
                    else:
                        row_lay.addWidget(ui.Label("· " + val, font=ui.f_zh(9), fg=ui.INK, wrap=True), 1, VC)
                    sbox.lay.addWidget(row_w)

                    if it.get("detail"):
                        det_w, det_lay = ui.hbox(margins=(18 if grp else 12, 0, 0, 2))
                        det_lay.addWidget(ui.Label(it["detail"], font=ui.f_zh(8), fg=ui.MUTED, wrap=True), 1)
                        sbox.lay.addWidget(det_w)

                clay.addWidget(sbox)

        clay.addStretch(1)
        scroll.setWidget(content)
        self.box.lay.addWidget(scroll)
        self.box.lay.addSpacing(10)

        # 底部操作栏
        self.tip_lab = ui.Label("", font=ui.f_zh(9, True), fg=ui.GOOD)
        btn_copy_det = ui.Button(None, "复制参数明细", self._copy_detail, font=ui.f_zh(9, True), padx=10, pady=4, shadow=2)
        btns = [self.tip_lab, "<>", btn_copy_det]
        if self._share_code:
            btns += [8, ui.Button(None, "复制分享码", self._copy_code, font=ui.f_zh(9, True), padx=10, pady=4, shadow=2)]
        if self._on_save is not None:
            self.btn_save = ui.Button(None, "存到我的卡片库", self._save_card, kind="primary",
                                      font=ui.f_zh(9, True), padx=10, pady=4, shadow=2)
            btns += [8, self.btn_save]
        btns += [8, ui.Button(None, "关闭", self.accept, kind="accent", font=ui.f_zh(9, True), padx=12, pady=4, shadow=2)]
        self.box.lay.addWidget(ui.line(*btns))

    def _copy_detail(self):
        txt = cm.format_sections_text(
            self._title, self._sections, subtitle=self._subtitle,
            scope_text=self._scope_text, rating_text=self._rating_text, cards=self._cards,
        )
        QGuiApplication.clipboard().setText(txt)
        self.tip_lab.config(text="已复制参数明细！", fg=ui.GOOD)

    def _copy_code(self):
        QGuiApplication.clipboard().setText(self._share_code)
        self.tip_lab.config(text="已复制分享码！", fg=ui.GOOD)

    def _save_card(self):
        if self._on_save is None:
            return
        self._on_save()
        if hasattr(self, "btn_save"):
            self.btn_save.set_enabled(False)
        self.tip_lab.config(text="已存到我的卡片库！", fg=ui.GOOD)


class DropStratPickerDialog(_BaseDialog):
    """超级地球支援自选战备弹窗（供开发者工坊与玩法页共用）。
    - restrict_unlocked=True（平台/玩法页）：按房主 strat-unlocks.txt 锁住未解锁战备；
    - restrict_unlocked=False（开发者工坊）：允许选择全部战备制作分享码，对局中按房主等级与解锁过滤。
    """

    DROP_ALL = {"red": "全部红色", "blue": "全部蓝色", "green": "全部绿色", "yellow": "全部黄色"}
    DROP_GROUP = {
        "red": "红色 · 进攻",
        "blue": "蓝色 · 补给（含载具）",
        "green": "绿色 · 防御",
        "yellow": "黄色 · 特殊",
    }

    def __init__(self, parent, selected=None, *, restrict_unlocked=False):
        super().__init__(parent, "选择超级地球支援战备", fill=ui.MINT, min_w=640)
        from pages import play_modes as pm

        self._restrict = bool(restrict_unlocked)
        self._unlocked = pm.read_unlocks()
        self._pool = pm.drop_pool()
        self._drop_ban = pm.DROP_BAN
        self.result_strats = None

        hint = (
            "勾选后会从所选战备里随机空投；仅可勾选当前房主已解锁的战备，局内升级等级自动按房主存档生效。"
            if self._restrict else
            "勾选后将作为「自选战备」池写入分享码与当前对局；游戏运行时仍会严格按房主已解锁状态与升级等级生效。"
        )
        self.box.lay.addWidget(ui.Label(hint, font=ui.f_zh(9), fg=ui.MUTED, wrap=True))
        self.box.lay.addSpacing(8)

        seg = dict(font=ui.f_zh(9, True), padx=8, pady=2, shadow=2)
        btns = []
        for color, _n, _t in pm.DROP_COLORS:
            btns += [ui.Button(None, self.DROP_ALL[color], lambda c=color: self._pick_color(c), **seg), 6]
        if not self._restrict and self._unlocked is not None:
            btns += [ui.Button(None, "仅选已解锁", self._pick_unlocked, **seg), 6]
        btns.append(ui.Button(None, "全不选", self._pick_none, **seg))
        self.count_lab = ui.Label("", font=ui.f_zh(9, True), fg=ui.GOOD)
        self.box.lay.addWidget(ui.line(*btns, "<>", self.count_lab))
        self.box.lay.addSpacing(8)

        avail_h = self._avail_geometry().height()
        pick_max_h = max(180, min(440, avail_h - 220))
        scroll = QScrollArea()
        scroll.setWidgetResizable(True)
        scroll.setFrameShape(QFrame.Shape.NoFrame)
        scroll.setMinimumHeight(ui.px(min(260, pick_max_h)))
        scroll.setMaximumHeight(ui.px(pick_max_h))
        scroll.setStyleSheet(f"QScrollArea {{ background: {ui.PANEL}; border: 2px solid {ui.INK}; }}" + _SCROLLBAR_CSS)

        content = QWidget()
        ui.filled(content, ui.PANEL)
        clay = QVBoxLayout(content)
        clay.setContentsMargins(12, 10, 12, 10)
        clay.setSpacing(6)

        try:
            from i18n import is_en
            en = is_en()
        except ImportError:
            en = False

        chosen = set(cm.clean_drop_strats(selected or []))
        self._vars = {}
        self._order = []
        for color, rows in self._pool:
            clay.addWidget(ui.Label(self.DROP_GROUP.get(color, color), font=ui.f_zh(9, True), fg=ui.MUTED))
            grid_w = QWidget()
            grid_l = QGridLayout(grid_w)
            grid_l.setContentsMargins(0, 0, 0, 6)
            grid_l.setHorizontalSpacing(10)
            grid_l.setVerticalSpacing(6)
            for idx, (key, zh, en_name, _veh) in enumerate(rows):
                name = en_name if en else zh
                locked = self._is_locked(key)
                if locked and not self._restrict:
                    name = name + tr("（未解锁）")
                is_ban = key in self._drop_ban
                v = ui.Var((key in chosen) and (not is_ban) and (not (self._restrict and locked)))
                cb = ui.CheckBox(None, name, v, command=self._refresh_count, font=ui.f_zh(9, True))
                if is_ban:
                    cb.set_enabled(False)
                    ui.hover_help(cb, name, self._drop_ban[key])
                elif self._restrict and locked:
                    cb.set_enabled(False)
                    ui.hover_help(cb, name, "当前存档尚未解锁该战备（按房主等级 / DLC 解锁）。")
                elif locked:
                    ui.hover_help(cb, name, "当前本机尚未解锁：可写入分享码，但仅当房主已解锁时才会在局内掉落。")
                self._vars[key] = v
                self._order.append((color, key))
                grid_l.addWidget(cb, idx // 3, idx % 3, alignment=Qt.AlignmentFlag.AlignLeft)
            for col in range(3):
                grid_l.setColumnStretch(col, 1)
            clay.addWidget(grid_w)
        clay.addStretch(1)
        scroll.setWidget(content)
        self.box.lay.addWidget(scroll)
        self.box.lay.addSpacing(10)

        self.tip_lab = ui.Label("", font=ui.f_zh(9, True), fg=ui.WARN)
        btn_cancel = ui.Button(None, "取消", self.reject, font=ui.f_zh(9, True), padx=12, pady=4, shadow=2)
        btn_ok = ui.Button(None, "确定保存", self._ok, kind="primary", font=ui.f_zh(9, True), padx=14, pady=4, shadow=2)
        self.box.lay.addWidget(ui.line(self.tip_lab, "<>", btn_cancel, 8, btn_ok))
        self._refresh_count()

    def _is_locked(self, key):
        return self._unlocked is not None and key not in self._unlocked

    def _selected_keys(self):
        return [k for _c, k in self._order if k in self._vars and bool(self._vars[k].get())]

    def _refresh_count(self):
        n = len(self._selected_keys())
        self.count_lab.config(text=T("已选 {0} 个", n), fg=ui.GOOD if n > 0 else ui.MUTED)
        self.tip_lab.config(text="")

    def _pick_color(self, color):
        for c, k in self._order:
            if c == color and k not in self._drop_ban and not (self._restrict and self._is_locked(k)):
                self._vars[k].set(True)
        self._refresh_count()

    def _pick_unlocked(self):
        for _c, k in self._order:
            if k not in self._drop_ban:
                self._vars[k].set(not self._is_locked(k))
        self._refresh_count()

    def _pick_none(self):
        for _c, k in self._order:
            self._vars[k].set(False)
        self._refresh_count()

    def _ok(self):
        self.result_strats = cm.clean_drop_strats(self._selected_keys())
        self.accept()
