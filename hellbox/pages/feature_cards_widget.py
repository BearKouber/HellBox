"""
三层折叠特性卡片渲染器（V1.20.0）：
- 第 1 层（关闭态）：仅占一行，显示标题 + 联机徽章（共享 / 需全队）+ 简述 + 改动数
- 第 2 层（展开态）：展示常用核心旋钮（开关 / 滑条 / 下拉）
- 第 3 层（专家态）：点击「更多专家参数」展开精细专家参数
- 支持跨分类中文/拼音模糊搜索与「只看已修改」过滤
"""
from PySide6.QtCore import Qt

import ui
from i18n import T, tr
from pages import mod_registry as mr
from pages.edit_util import ParamList, small_button

VC = Qt.AlignmentFlag.AlignVCenter

# 多项合并卡片内的父开关 → 子参数映射：父开关关闭且子参数保持默认时自动折叠隐藏
SUB_OF = {
    "lives_pool": "lives_pool_on",
    "hit_ammo_mode": "hit_ammo_on",
    "hit_ammo_mag": "hit_ammo_on",
    "marksman_crit": "marksman_on",
    "marksman_body": "marksman_on",
    "drop_interval": "drop_on",
    "drop_pool": "drop_on",
    "emp_interval": "emp_on",
    "jugg_scale": "juggernaut_mode",
    "jugg_hp_mult": "juggernaut_mode",
    "jugg_vampire_pct": "juggernaut_mode",
    "boots_dmg_taken": "boots_on",
    "ghost_drone_pct": "ghost_drone_light",
    "ghost_beacon_pct": "ghost_beacon_light",
    "ghost_veh_pct": "ghost_veh_light",
}


class FeatureCardList:
    """将一组特性卡片渲染到给定 QVBoxLayout 中，改动后回调 on_change(label)。"""

    def __init__(self, layout, state_getter, on_change, bindings_getter=None):
        self.layout = layout
        self.state_getter = state_getter
        self.bindings_getter = bindings_getter
        self.on_change = on_change
        self.expanded = set()
        self.collapsed = set()
        self.expert_open = set()

    def _set_val(self, key, val, card_id, label_txt, rebuild=False):
        if mr.is_param_unavailable(key) or mr.is_enum_val_unavailable(key, val):
            self.on_change(T("{0}（当前版本暂不可用）", tr(label_txt)), rebuild=True)
            return
        st = self.state_getter()
        st[key] = val
        self.collapsed.discard(card_id)
        self.expanded.add(card_id)
        self.on_change(label_txt, rebuild=rebuild)

    def _reset_card(self, card):
        st = self.state_getter()
        for p in card["params"]:
            st[p[1]] = p[3]
        self.on_change(T("还原「{0}」", tr(card["title"])), rebuild=True)

    def _toggle_expand(self, cid, is_open_now, render_fn):
        if is_open_now:
            self.expanded.discard(cid)
            self.collapsed.add(cid)
        else:
            self.collapsed.discard(cid)
            self.expanded.add(cid)
        render_fn()

    def _toggle_expert(self, cid, render_fn):
        if cid in self.expert_open:
            self.expert_open.remove(cid)
        else:
            self.expert_open.add(cid)
        render_fn()

    def render(self, cat=None, query="", only_modified=False):
        ui.clear_layout(self.layout)
        state = self.state_getter()
        diff = mr.mods_diff(state)
        q = (query or "").strip().lower()

        # 过滤出要显示的卡片
        cards = []
        for card in mr.FEATURE_CARDS:
            if not q and cat and card["cat"] != cat:
                continue
            if only_modified and not mr.card_active(card, state):
                continue
            if q:
                hay = (card["title"] + " " + card["desc"] + " " + card["sub"] + " " + card.get("tags", "") + " " +
                       " ".join(p[4] + " " + p[1] for p in card["params"])).lower()
                if q not in hay:
                    continue
            cards.append(card)

        # 三级冲突与平衡提示条（红=逻辑冲突 / 黄=极难提醒 / 蓝=联动提示）
        bs = self.bindings_getter() if self.bindings_getter else None
        typed = mr.detect_conflicts_typed(state, bs)
        for lvl, w in typed:
            fill = ui.SALMON if lvl == "error" else (ui.YELLOW if lvl == "warn" else ui.SKY)
            wbox = ui.Box(None, fill=fill, border=2, shadow=2, pad=(10, 6, 10, 6))
            wbox.lay.addWidget(ui.Label(w, font=ui.f_zh(9, True), wrap=True))
            self.layout.addWidget(wbox)

        if not cards:
            msg = "没有匹配到符合条件的特性卡片。" if (q or only_modified) else "这一分类下暂无额外特性卡片。"
            self.layout.addWidget(ui.text(None, msg, muted=True, size=9))
            return

        def rerender():
            self.render(cat=cat, query=query, only_modified=only_modified)

        for card in cards:
            cid = card["id"]
            master_key = card.get("master")
            master_p = next((p for p in card["params"] if p[1] == master_key), None) if master_key else None
            master_on = bool(state.get(master_key, master_p[3])) if master_p else False
            changed_keys = [p[1] for p in card["params"] if p[1] in diff]
            is_mod = bool(changed_keys)
            if master_p is not None:
                is_open = master_on and (cid not in self.collapsed)
            else:
                is_open = (cid not in self.collapsed) and ((cid in self.expanded) or is_mod or bool(q))

            fill = ui.PANEL if not is_mod else ui.WHITE
            box = ui.Box(None, fill=fill, border=2, shadow=3 if is_mod else 2, pad=(10, 8, 10, 8))

            # 顶部折叠标题栏
            scope = card["scope"]
            if scope == "team":
                scope_zh, scope_col = "全队（房主定）", ui.MINT
            elif scope == "multi":
                scope_zh, scope_col = "需 13 人房", ui.YELLOW
            else:
                scope_zh, scope_col = "客机也要装", ui.SKY
            badge = ui.Tag(None, scope_zh, fill=scope_col, font=ui.f_zh(8, True))
            title_lbl = ui.ElideLabel(card["title"], font=ui.f_zh(10, True), fg=ui.INK)
            head_items = [badge, 8, title_lbl]
            if q:
                head_items += [6, ui.Tag(None, mr.CAT_NAME.get(card["cat"], ""), fill=ui.CARD, font=ui.f_zh(8))]
            if is_mod:
                head_items += [8, ui.Tag(None, T("已改 {0} 项", len(changed_keys)), fill=ui.YELLOW, font=ui.f_zh(8, True))]
            head_items += ["<>"]
            if is_mod:
                head_items += [small_button("还原", lambda c=card: self._reset_card(c)), 6]
            if master_p is not None:
                m_var = ui.Var(master_on)
                m_lbl = master_p[4]

                def _on_master(v=m_var, k=master_key, c=cid, lb=m_lbl):
                    on = bool(v.get())
                    if on:
                        self.collapsed.discard(c)
                        self.expanded.add(c)
                    else:
                        self.expanded.discard(c)
                        self.collapsed.add(c)
                    self._set_val(k, on, c, f"{tr(lb)}：{tr('开') if on else tr('关')}", rebuild=True)

                m_tog = ui.Toggle(None, m_var, command=_on_master)
                if mr.is_param_unavailable(master_key):
                    m_tog.set_enabled(False)
                if master_on:
                    head_items += [small_button("收起" if is_open else "展开", lambda c=cid, op=is_open: self._toggle_expand(c, op, rerender)), 6]
                head_items.append(m_tog)
            else:
                head_items.append(small_button("收起" if is_open else "展开", lambda c=cid, op=is_open: self._toggle_expand(c, op, rerender)))
            hw, hl = ui.hbox()
            hl.addWidget(badge, 0, VC)
            hl.addSpacing(8)
            hl.addWidget(title_lbl, 1, VC)
            for item in head_items[3:]:
                if item == "<>":
                    continue
                elif isinstance(item, int):
                    hl.addSpacing(item)
                else:
                    hl.addWidget(item, 0, VC)
            box.lay.addWidget(hw)

            desc_lbl = ui.Label(card["desc"], font=ui.f_zh(8), fg=ui.MUTED, wrap=True)
            box.lay.addWidget(desc_lbl)

            if is_open:
                box.lay.addSpacing(4)
                plist = ParamList(box.lay, mr.CAT_COLOR.get(card["cat"], ui.SKY))
                body_params = [p for p in card["params"] if p[1] != master_key]
                has_expert = any(len(p) > 7 and p[7] for p in body_params)
                show_exp = cid in self.expert_open

                for p in body_params:
                    pid, key, typ, default, label, opts, help_txt = p[:7]
                    parent_key = SUB_OF.get(key)
                    if parent_key and not bool(state.get(parent_key, mr.DEFAULT_MODS.get(parent_key))) and key not in diff:
                        continue
                    expert = p[7] if len(p) > 7 else False
                    if expert and not show_exp and key not in diff:
                        continue
                    cur = state.get(key, default)
                    unavail = mr.is_param_unavailable(key)
                    row_label = T("{0} [暂不可用]", tr(label)) if unavail else label
                    if typ == "bool":
                        var = ui.Var(bool(cur))
                        w = ui.Toggle(None, var, command=lambda v=var, k=key, c=cid, lb=label:
                                      self._set_val(k, bool(v.get()), c, f"{tr(lb)}：{tr('开') if v.get() else tr('关')}", rebuild=True))
                        if unavail:
                            w.set_enabled(False)
                        plist.row(row_label, w, help=help_txt)
                    elif typ == "enum":
                        var = ui.Var(cur)
                        if len(opts) <= 3:
                            w = ui.Segmented(None, opts, var,
                                             command=lambda val, k=key, c=cid, lb=label, o=opts:
                                             self._set_val(k, val, c, f"{tr(lb)}：{tr(dict(o).get(val, val))}", rebuild=True),
                                             padx=9, pady=2, shadow=2, font=ui.f_zh(9, True))
                        else:
                            w = ui.Dropdown(None, opts, var,
                                            command=lambda val, k=key, c=cid, lb=label, o=opts:
                                            self._set_val(k, val, c, f"{tr(lb)}：{tr(dict(o).get(val, val))}", rebuild=True))
                        if unavail:
                            w.set_enabled(False)
                        plist.row(row_label, w, help=help_txt)
                    elif typ in ("int", "f100"):
                        vals = list(opts)
                        if cur not in vals:
                            vals = sorted(set(vals + [cur]))
                        var = ui.Var(cur)
                        if typ == "f100":
                            s_opts = [(v, f"×{v:g}" + ((" " + tr("原版")) if abs(v - default) < 1e-6 else "")) for v in vals]
                        else:
                            def _int_txt(v, k=key, d=default):
                                if v == 0:
                                    if k == "lives_pool":
                                        base = tr("0(零复活)")
                                    elif k == "dive_boom_cd":
                                        base = tr("0秒(无CD)")
                                    elif d == 0:
                                        base = tr("关")
                                    else:
                                        base = "0"
                                else:
                                    base = f"{v}"
                                return base + ((" " + tr("原版")) if v == d else "")
                            s_opts = [(v, _int_txt(v)) for v in vals]
                        sl = ui.StepSlider(None, s_opts, var, width=230, text_width=86)
                        sl.changed = (abs(float(cur) - float(default)) > 1e-6) if typ == "f100" else (cur != default)
                        if unavail:
                            sl.set_enabled(False)

                        def on_sl(v, k=key, c=cid, lb=label, t=typ, d=default, s=sl):
                            s.changed = (abs(float(v) - float(d)) > 1e-6) if t == "f100" else (v != d)
                            s.update()
                            txt = f"×{v:g}" if t == "f100" else str(v)
                            self._set_val(k, v, c, f"{tr(lb)}：{txt}", rebuild=True)

                        sl.command = on_sl
                        plist.row(row_label, sl, help=help_txt)

                if has_expert:
                    box.lay.addSpacing(4)
                    eb = small_button("收起专家参数" if show_exp else "更多专家参数",
                                      lambda c=cid: self._toggle_expert(c, rerender))
                    box.lay.addWidget(ui.line("<>", eb))

            self.layout.addWidget(box)
