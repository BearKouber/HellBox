"""
控件卡片渲染器（control_cards_widget.py）：
- 开发者工坊中，将 mod_controls.CONTROLS 渲染为带「预设档一键切换 + 三维分值 + 动态 show_if 控件」的卡片
- 收起态仍保留第一行、说明、分数行与预设一排，不展开即可一键套用预设
- 改过的默认展开，未改过的默认收起
"""
from PySide6.QtCore import Qt
from PySide6.QtWidgets import QWidget

import ui
from i18n import T, tr
from pages import mod_controls as mc
from pages import mod_registry as mr
from pages.edit_util import ParamList, parse_num_input, small_button

VC = Qt.AlignmentFlag.AlignVCenter


def _fmt_num(v, signed=False):
    fv = float(v)
    if abs(fv) < 1e-9:
        return "0"
    if abs(fv - round(fv)) < 1e-6 and not signed:
        s = f"{fv:.1f}" if isinstance(v, float) else str(int(round(fv)))
    else:
        s = f"{fv:.1f}" if abs(fv * 10 - round(fv * 10)) < 1e-6 else f"{fv:g}"
    if signed and fv > 0:
        return "+" + s
    return s


def _fmt_score_val(val, signed=False):
    if isinstance(val, (tuple, list)) and len(val) == 2:
        lo, hi = val
        if abs(float(lo) - float(hi)) < 1e-9:
            return _fmt_num(lo, signed=signed)
        return f"{_fmt_num(lo, signed=signed)}～{_fmt_num(hi, signed=signed)}"
    return _fmt_num(val, signed=signed)


def _fmt_perf_val(val):
    if isinstance(val, (tuple, list)) and len(val) == 2:
        lo, hi = val
        if int(round(lo)) == int(round(hi)):
            return str(int(round(lo)))
        return f"{int(round(lo))}～{int(round(hi))}"
    return str(int(round(val)))


def _score_line_text(ctl, matched):
    if isinstance(matched, dict):
        d = matched["diff"]
        c = matched["chaos"]
        p = matched.get("perf", 0)
    else:
        sc = ctl["score"]
        d = sc["diff"]
        c = sc["chaos"]
        p = sc.get("perf", 0)
    return T(
        "难度 {0} · 混乱 {1} · 性能 {2}",
        _fmt_score_val(d, signed=True),
        _fmt_score_val(c, signed=False),
        _fmt_perf_val(p),
    )


def _preset_help_text(ctl):
    lines = []
    presets = ctl.get("presets") or ()
    if presets:
        src_parts = [f"{p['src']} {tr(p['name'])}" if p.get("src") else tr(p["name"]) for p in presets]
        lines.append(
            T(
                "点预设会把这张卡全部数值换成预设那一套，之后可以继续拉；预设来源：{0}。",
                tr("、").join(src_parts),
            )
        )
    else:
        lines.append(tr("点预设会把这张卡全部数值换成预设那一套，之后可以继续拉。"))

    mutex_slots = list(ctl.get("mutex") or ())
    for p in presets:
        for s in p.get("mutex") or ():
            if s not in mutex_slots:
                mutex_slots.append(s)
    if mutex_slots:
        slot_names = [tr(mc.MUTEX_NAMES.get(s, s)) for s in mutex_slots]
        lines.append(T("随机组合时和同属「{0}」的控件只抽一个。", tr("、").join(slot_names)))

    # 收集控件自身及各预设关联的红线桶，翻译为中文名，绝不暴露英文键
    bucket_presets = {}
    for b in ctl.get("buckets") or ():
        bucket_presets.setdefault(b, []).append(tr(ctl["title"]))
    for p in presets:
        for b in p.get("buckets") or ():
            bucket_presets.setdefault(b, []).append(tr(p["name"]))
    for b, names in bucket_presets.items():
        b_zh = tr(mc.BUCKET_NAMES.get(b, b))
        uniq = list(dict.fromkeys(names))
        lines.append(T("{0}算「{1}」，随机时整局最多一个。", tr("、").join(uniq), b_zh))

    return "\n".join(lines)


def _control_matches_query(ctl, q):
    hay_parts = [
        ctl["id"],
        ctl["key"],
        ctl["title"],
        ctl["desc"],
        ctl.get("tags", ""),
    ]
    for f in ctl["fields"]:
        hay_parts.append(f["label"])
        hay_parts.append(f["key"])
    for p in ctl.get("presets") or ():
        hay_parts.append(p["name"])
        if p.get("src"):
            hay_parts.append(p["src"])
    return q in " ".join(hay_parts).lower()


class ControlCardList:
    """将一组控件卡片渲染到给定 QVBoxLayout 中，改动后回调 on_change(label, rebuild=...)。"""

    def __init__(self, layout, state_getter, on_change, *, drop_strats_getter=None, on_pick_drop_strats=None):
        self.layout = layout
        self.state_getter = state_getter
        self.on_change = on_change
        self.drop_strats_getter = drop_strats_getter
        self.on_pick_drop_strats = on_pick_drop_strats
        self.expanded = set()
        self.collapsed = set()

    def _set_val(self, key, val, cid, label_txt, rebuild=True):
        st = self.state_getter()
        st[key] = val
        self.collapsed.discard(cid)
        self.expanded.add(cid)
        self.on_change(label_txt, rebuild=rebuild)

    def _apply_preset(self, ctl, preset):
        cid = ctl["id"]
        st = self.state_getter()
        mc.apply_preset(ctl, preset, st)
        self.collapsed.discard(cid)
        self.expanded.add(cid)
        self.on_change(T("{0}：{1}", tr(ctl["title"]), tr(preset["name"])), rebuild=True)

    def _reset_control(self, ctl):
        st = self.state_getter()
        for f in ctl["fields"]:
            st[f["key"]] = f["default"]
        self.on_change(T("还原「{0}」", tr(ctl["title"])), rebuild=True)

    def _toggle_expand(self, cid, is_open_now, rerender_fn):
        if is_open_now:
            self.expanded.discard(cid)
            self.collapsed.add(cid)
        else:
            self.collapsed.discard(cid)
            self.expanded.add(cid)
        rerender_fn()

    def render(self, cat=None, query="", only_modified=False, rerender_fn=None):
        """在 self.layout 中追加当前过滤条件命中的控件卡片，返回渲染张数。"""
        state = self.state_getter()
        diff = mr.mods_diff(state)
        q = (query or "").strip().lower()

        controls = []
        for ctl in mr.CONTROLS:
            if not q and cat and ctl["cat"] != cat:
                continue
            if only_modified and not mc.control_active(ctl, state):
                continue
            if q and not _control_matches_query(ctl, q):
                continue
            controls.append(ctl)

        if not controls:
            return 0

        if rerender_fn is None:
            def rerender_fn():
                self.on_change("", rebuild=True)

        for ctl in controls:
            cid = ctl["id"]
            cur_view = {f["key"]: mc.snap(f, state.get(f["key"], f["default"])) for f in ctl["fields"]}
            changed_keys = [
                f["key"] for f in ctl["fields"]
                if mc.field_visible(f, cur_view) and f["key"] in diff
            ]
            is_mod = bool(changed_keys)
            matched = mc.match_preset(ctl, cur_view)
            is_open = (cid not in self.collapsed) and ((cid in self.expanded) or is_mod)

            fill = ui.WHITE if is_mod else ui.PANEL
            box = ui.Box(None, fill=fill, border=2, shadow=3 if is_mod else 2, pad=(10, 8, 10, 8))

            # 第一行：[K01] [联机徽章] 标题  ...  [预设名/自定义] [已改 N 项] [还原] [收起/展开]
            id_tag = ui.Tag(None, cid, fill=ui.CARD, font=ui.f_zh(8, True))
            scope = ctl["scope"]
            if scope == "team":
                scope_zh, scope_col = "全队（房主定）", ui.MINT
            elif scope == "multi":
                scope_zh, scope_col = "需 13 人房", ui.YELLOW
            else:
                scope_zh, scope_col = "客机也要装", ui.SKY
            badge = ui.Tag(None, scope_zh, fill=scope_col, font=ui.f_zh(8, True))
            title_lbl = ui.ElideLabel(ctl["title"], font=ui.f_zh(10, True), fg=ui.INK)

            hw, hl = ui.hbox()
            hl.addWidget(id_tag, 0, VC)
            hl.addSpacing(6)
            hl.addWidget(badge, 0, VC)
            hl.addSpacing(8)
            hl.addWidget(title_lbl, 1, VC)

            if q:
                hl.addSpacing(6)
                hl.addWidget(ui.Tag(None, mr.CAT_NAME.get(ctl["cat"], ""), fill=ui.CARD, font=ui.f_zh(8)), 0, VC)
            if isinstance(matched, dict):
                hl.addSpacing(8)
                hl.addWidget(ui.Tag(None, matched["name"], fill=ui.MINT, font=ui.f_zh(8, True)), 0, VC)
            elif is_mod:
                hl.addSpacing(8)
                hl.addWidget(ui.Tag(None, "自定义", fill=ui.YELLOW, font=ui.f_zh(8, True)), 0, VC)
            if is_mod:
                hl.addSpacing(6)
                hl.addWidget(ui.Tag(None, T("已改 {0} 项", len(changed_keys)), fill=ui.YELLOW, font=ui.f_zh(8, True)), 0, VC)
                hl.addSpacing(6)
                hl.addWidget(small_button("还原", lambda c=ctl: self._reset_control(c)), 0, VC)
            hl.addSpacing(6)
            hl.addWidget(
                small_button("收起" if is_open else "展开", lambda c=cid, op=is_open: self._toggle_expand(c, op, rerender_fn)),
                0,
                VC,
            )
            box.lay.addWidget(hw)

            # 第二行：灰色说明
            desc_lbl = ui.Label(ctl["desc"], font=ui.f_zh(8), fg=ui.MUTED, wrap=True)
            box.lay.addWidget(desc_lbl)

            # 第三行：三维分数行
            score_lbl = ui.Label(_score_line_text(ctl, matched), font=ui.f_zh(8), fg=ui.MUTED)
            box.lay.addWidget(score_lbl)

            # 第四行：预设一排（收起态也显示；超过 4 个预设自动每行 4 个折行防溢出）
            presets = ctl.get("presets") or ()
            if presets:
                box.lay.addSpacing(4)
                hit_id = matched["id"] if isinstance(matched, dict) else None
                per_row = 4
                for r_idx in range(0, len(presets), per_row):
                    chunk = presets[r_idx:r_idx + per_row]
                    pw, pl = ui.hbox(spacing=6)
                    if r_idx == 0:
                        pl.addWidget(ui.Label("预设：", font=ui.f_zh(9, True), fg=ui.MUTED), 0, VC)
                    else:
                        pl.addSpacing(42)
                    for pr in chunk:
                        is_hit = (hit_id == pr["id"])
                        btn = small_button(
                            pr["name"],
                            lambda c=ctl, p=pr: self._apply_preset(c, p),
                            kind="accent" if is_hit else "plain",
                        )
                        pl.addWidget(btn, 0, VC)
                    pl.addStretch(1)
                    if r_idx == 0:
                        pl.addWidget(ui.Help(_preset_help_text(ctl)), 0, VC)
                    box.lay.addWidget(pw)
                    if r_idx + per_row < len(presets):
                        box.lay.addSpacing(4)

            # 展开区：分隔线 + 字段列表
            if is_open:
                box.lay.addSpacing(6)
                sep = QWidget()
                sep.setFixedHeight(1)
                ui.filled(sep, ui.DISABLED)
                box.lay.addWidget(sep)
                box.lay.addSpacing(4)

                plist = ParamList(box.lay, mr.CAT_COLOR.get(ctl["cat"], ui.SKY))
                last_group = None
                for f in ctl["fields"]:
                    if not mc.field_visible(f, cur_view):
                        continue
                    grp = f.get("group")
                    if grp and grp != last_group:
                        if last_group is not None:
                            box.lay.addSpacing(6)
                        glab = ui.Label(grp, font=ui.f_zh(8, True), fg=ui.MUTED)
                        glab.setContentsMargins(6, 4, 6, 2)
                        box.lay.addWidget(glab)
                        plist.n = 0
                        last_group = grp
                    key = f["key"]
                    typ = f["type"]
                    default = f["default"]
                    label = f["label"]
                    help_txt = f.get("help", "")
                    cur = cur_view[key]
                    meta = mr.PARAM_BY_KEY[key]
                    row_label = label

                    if typ == "bool":
                        var = ui.Var(bool(cur))
                        w = ui.Toggle(
                            None,
                            var,
                            command=lambda v=var, k=key, c=cid, lb=label: self._set_val(
                                k, bool(v.get()), c, f"{tr(lb)}：{tr('开') if v.get() else tr('关')}", rebuild=True
                            ),
                        )
                        plist.row(row_label, w, help=help_txt)
                    elif typ == "enum":
                        opts = f["opts"]
                        var = ui.Var(cur)
                        if len(opts) <= 3 and sum(len(tr(o[1])) for o in opts) <= 36:
                            w = ui.Segmented(
                                None,
                                opts,
                                var,
                                command=lambda val, k=key, c=cid, lb=label, o=opts: self._set_val(
                                    k, val, c, f"{tr(lb)}：{tr(dict(o).get(val, val))}", rebuild=True
                                ),
                                padx=9,
                                pady=2,
                                shadow=2,
                                font=ui.f_zh(9, True),
                            )
                        else:
                            w = ui.Dropdown(
                                None,
                                opts,
                                var,
                                command=lambda val, k=key, c=cid, lb=label, o=opts: self._set_val(
                                    k, val, c, f"{tr(lb)}：{tr(dict(o).get(val, val))}", rebuild=True
                                ),
                            )
                        plist.row(row_label, w, help=help_txt)
                        if key == "drop_pool" and callable(self.on_pick_drop_strats):
                            from pages import custom_modifiers as _cm_ds
                            ds_cur = self.drop_strats_getter() if callable(self.drop_strats_getter) else []
                            ds_sum = _cm_ds.drop_strats_summary(ds_cur)
                            ds_lab = ui.ElideLabel(ds_sum, font=ui.f_zh(9, True), fg=ui.GOOD if ds_cur else ui.MUTED)
                            ds_btn = small_button("自选战备…", lambda c=cid: self.on_pick_drop_strats(c), kind="accent" if cur == "custom" else "plain")
                            plist.row(
                                "自选支援战备",
                                ui.line(ds_lab, 8, ds_btn),
                                help="自由勾选随机空投的战略配备（红/蓝/绿/黄全分类）；对局时自动按房主等级与已解锁状态过滤，且沿用房主战备升级等级。",
                            )
                    elif typ in ("int", "f100"):
                        vals = mc.field_options(f)
                        if not any(mc._val_equal(f, x, cur) for x in vals):
                            vals = sorted(set(vals + [cur]))
                        var = ui.Var(cur)
                        s_opts = [(v, mr.format_slider_option(meta, v)) for v in vals]

                        def parse_ctl(text, f_spec=f):
                            fv = parse_num_input(text)
                            if fv is None:
                                return None
                            return mc.snap(f_spec, fv)

                        sl = ui.StepSlider(
                            None, s_opts, var, width=230, text_width=104,
                            on_type=parse_ctl,
                            format_val=lambda v, m_spec=meta: mr.format_slider_option(m_spec, v),
                        )
                        sl.changed = not mc._val_equal(f, cur, default)

                        def on_sl(v, k=key, c=cid, lb=label, f_spec=f, m_spec=meta, s=sl):
                            s.changed = not mc._val_equal(f_spec, v, f_spec["default"])
                            s.update()
                            self._set_val(k, v, c, f"{tr(lb)}：{mr.format_slider_option(m_spec, v)}", rebuild=True)

                        sl.command = on_sl
                        plist.row(row_label, sl, help=help_txt)

            self.layout.addWidget(box)

        return len(controls)
