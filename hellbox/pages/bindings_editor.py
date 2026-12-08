"""
「自由合体矩阵（目标 × 词条）」编辑器（V1.20.0）：
- 支持把任意目标（全体潜兵 / 仅VIP / 仅护卫 / 房主 / 持山芋者 / 玩家大魔王 / 残血潜兵 / 全体敌军 / 重甲精英）
  与任意兼容词条（体型缩放 / 血量倍率 / 伤害 / 减伤 / 移速 / 回血 / 流血 / 吸血 / 鱼跃核爆 / 阵亡自爆 /
  荆棘反伤 / 战备CD / 禁战备 / 越杀越大 / 越挨打越大 / 残血狂暴 / 隐身 / 受击闪现）自由叠加（最多 16 条）！
- 顶部提供 6 套一键合体灵感套餐（含「泰坦VIP + 迷你护卫」「宝宝VIP + 巨人保镖」等）。
"""
import copy

from PySide6.QtCore import Qt

import ui
from i18n import T, tr
from pages import mod_registry as mr
from pages.edit_util import parse_num_input, small_button

VC = Qt.AlignmentFlag.AlignVCenter


class BindingsEditor:
    """将「目标 × 词条」自由合体编辑器渲染到给定 QVBoxLayout 中。"""

    def __init__(self, layout, bindings_getter, mods_getter, on_change):
        self.layout = layout
        self.bindings_getter = bindings_getter
        self.mods_getter = mods_getter
        self.on_change = on_change

    def _add_binding(self):
        bs = self.bindings_getter()
        if len(bs) >= mr.MAX_BINDINGS:
            self.on_change(T("最多添加 {0} 条自由合体词条", mr.MAX_BINDINGS), rebuild=False)
            return
        used = {(b["target"], b["effect"]) for b in bs}
        cand = None
        for _tid, tk, _tl, tkind in mr.BIND_TARGETS:
            for _eid, ek, _el, _typ, edef, _opts, akind, _suf in mr.BIND_EFFECTS:
                if mr.is_bind_combo_forbidden(tk, ek):
                    continue
                if akind in ("both", tkind) and (tk, ek) not in used:
                    cand = {"target": tk, "effect": ek, "val": edef}
                    break
            if cand:
                break
        if cand:
            bs.append(cand)
            self.on_change("新增自由合体词条", rebuild=True)

    def _del_binding(self, idx):
        bs = self.bindings_getter()
        if 0 <= idx < len(bs):
            bs.pop(idx)
            self.on_change("删除自由合体词条", rebuild=True)

    def _clear(self):
        bs = self.bindings_getter()
        if bs:
            bs.clear()
            self.on_change("清空自由合体矩阵", rebuild=True)

    def _apply_preset(self, title, mods_patch, bind_list):
        m = self.mods_getter()
        for k, v in (mods_patch or {}).items():
            m[k] = v
        bs = self.bindings_getter()
        existing = {(b["target"], b["effect"]): i for i, b in enumerate(bs)}
        for b in bind_list:
            key = (b["target"], b["effect"])
            if key in existing:
                bs[existing[key]] = copy.deepcopy(b)
            elif len(bs) < mr.MAX_BINDINGS:
                bs.append(copy.deepcopy(b))
        self.on_change(T("套用合体套餐「{0}」", tr(title)), rebuild=True)

    def _update(self, idx, field, val, rebuild=False):
        bs = self.bindings_getter()
        if not (0 <= idx < len(bs)):
            return
        others = {(b["target"], b["effect"]) for j, b in enumerate(bs) if j != idx}
        if field == "target":
            tkind = mr.BIND_TARGET_BY_KEY[val][3]
            cur_eff = bs[idx]["effect"]
            espec = mr.BIND_EFFECT_BY_KEY.get(cur_eff)
            need_pick = (
                (espec and espec[6] not in ("both", tkind))
                or mr.is_bind_combo_forbidden(val, cur_eff)
                or (val, cur_eff) in others
            )
            if need_pick:
                picked = None
                for row in mr.BIND_EFFECTS:
                    if mr.is_bind_combo_forbidden(val, row[1]):
                        continue
                    if row[6] in ("both", tkind) and (val, row[1]) not in others:
                        picked = row
                        break
                if not picked:
                    self.on_change("该目标已用完所有兼容词条，无法切换", rebuild=True)
                    return
                bs[idx]["target"] = val
                bs[idx]["effect"] = picked[1]
                bs[idx]["val"] = picked[4]
            else:
                bs[idx]["target"] = val
            rebuild = True
        elif field == "effect":
            cur_tgt = bs[idx]["target"]
            if mr.is_bind_combo_forbidden(cur_tgt, val):
                tkind = mr.BIND_TARGET_BY_KEY[cur_tgt][3]
                picked = None
                for row in mr.BIND_EFFECTS:
                    if mr.is_bind_combo_forbidden(cur_tgt, row[1]):
                        continue
                    if row[6] in ("both", tkind) and (cur_tgt, row[1]) not in others:
                        picked = row
                        break
                if picked:
                    bs[idx]["effect"] = picked[1]
                    bs[idx]["val"] = picked[4]
                    self.on_change(mr.binding_text(bs[idx]), rebuild=True)
                elif cur_tgt == "all_enemies":
                    self.on_change("全体敌军的血量在「敌军生态」K16 调，体型和受击闪现在 K17 调", rebuild=True)
                else:
                    self.on_change("全体潜兵的血量、伤害、受伤、移速请在「潜兵身体」K01 调，残血狂暴在 K03 调，战备冷却在「战备呼叫」K12 调", rebuild=True)
                return
            if (cur_tgt, val) in others:
                self.on_change("该目标已有相同词条，无法重复添加（已保留原词条）", rebuild=True)
                return
            bs[idx]["effect"] = val
            espec = mr.BIND_EFFECT_BY_KEY.get(val)
            if espec:
                bs[idx]["val"] = espec[4]
            rebuild = True
        else:
            bs[idx][field] = val
        self.on_change(mr.binding_text(bs[idx]), rebuild=rebuild)

    def render(self):
        ui.clear_layout(self.layout)
        bs = self.bindings_getter()
        mods = self.mods_getter()

        # 冲突与平衡提示条（三级颜色）
        typed = mr.detect_conflicts_typed(mods, bs)
        for lvl, msg in typed:
            fill = ui.SALMON if lvl == "error" else (ui.YELLOW if lvl == "warn" else ui.SKY)
            wbox = ui.Box(None, fill=fill, border=2, shadow=2, pad=(10, 6, 10, 6))
            wbox.lay.addWidget(ui.Label(msg, font=ui.f_zh(9, True), wrap=True))
            self.layout.addWidget(wbox)

        # 1. 一键合体灵感套餐
        pbox = ui.Box(None, fill=ui.SKY, border=2, shadow=3, pad=(10, 8, 10, 8))
        pbox.lay.addWidget(ui.Label("一键合体灵感套餐（自动开启对应角色并叠入词条，支持继续微调）", font=ui.f_zh(10, True)))
        pbox.lay.addSpacing(4)
        for start in range(0, len(mr.BIND_PRESETS), 3):
            rw, rl = ui.hbox(spacing=6)
            for title, mpatch, blist in mr.BIND_PRESETS[start:start + 3]:
                btn = small_button(title, lambda t=title, mp=mpatch, bl=blist: self._apply_preset(t, mp, bl))
                rl.addWidget(btn, 0, VC)
            rl.addStretch(1)
            pbox.lay.addWidget(rw)
        self.layout.addWidget(pbox)

        # 2. 顶部操作栏
        top_box = ui.Box(None, fill=ui.PANEL, border=2, shadow=2, pad=(10, 8, 10, 8))
        btn_add = small_button("添加 [目标 × 词条]", self._add_binding, kind="primary")
        btn_add.set_enabled(len(bs) < mr.MAX_BINDINGS)
        btn_clr = small_button("清空", self._clear)
        btn_clr.set_enabled(bool(bs))
        top_box.lay.addWidget(ui.line(
            ui.Label(T("当前自由合体词条（{0} / {1}）", len(bs), mr.MAX_BINDINGS), font=ui.f_zh(10, True)),
            "<>", btn_add, 6, btn_clr,
        ))
        top_box.lay.addWidget(ui.Label(
            "规则：相同目标可叠加任意多种词条；倍率类会与基础设定相乘并自动夹取在安全防崩上限内。",
            font=ui.f_zh(8), fg=ui.MUTED, wrap=True,
        ))
        top_box.lay.addWidget(ui.Label(
            "全体潜兵的血量、伤害、受伤、移速请在「潜兵身体」K01 调，残血狂暴在 K03 调，战备冷却在「战备呼叫」K12 调。",
            font=ui.f_zh(8), fg=ui.MUTED, wrap=True,
        ))
        top_box.lay.addWidget(ui.Label(
            "全体敌军的血量在「敌军生态」K16 调，体型和受击闪现在 K17 调。",
            font=ui.f_zh(8), fg=ui.MUTED, wrap=True,
        ))
        self.layout.addWidget(top_box)

        if not bs:
            self.layout.addWidget(ui.text(
                None,
                "还没有添加自由合体词条。可以点上方「一键合体灵感套餐」体验「泰坦VIP + 迷你护卫」「宝宝VIP + 巨人保镖」，或点「添加 [目标 × 词条]」自由混搭。",
                muted=True, size=9,
            ))
            return

        tgt_opts = [(k, lab) for _tid, k, lab, _kind in mr.BIND_TARGETS]

        for idx, b in enumerate(bs):
            box = ui.Box(None, fill=ui.WHITE, border=2, shadow=3, pad=(10, 8, 10, 8))
            tkind = mr.BIND_TARGET_BY_KEY[b["target"]][3]
            eff_opts = [
                (k, lab)
                for _eid, k, lab, _t, _d, _o, ak, _s in mr.BIND_EFFECTS
                if ak in ("both", tkind)
                and not mr.is_bind_combo_forbidden(b["target"], k)
            ]
            espec = mr.BIND_EFFECT_BY_KEY[b["effect"]]
            _eid, _ek, _elab, typ, default, opts, _ak, suf = espec

            head_lbl = ui.Label(f"#{idx + 1}  {mr.binding_text(b)}", font=ui.f_zh(10, True), fg=ui.INK)
            del_btn = small_button("删除", lambda i=idx: self._del_binding(i), kind="danger")
            box.lay.addWidget(ui.line(head_lbl, "<>", del_btn))
            box.lay.addSpacing(6)

            v_tgt = ui.Var(b["target"])
            dd_tgt = ui.Dropdown(None, tgt_opts, v_tgt, command=lambda v, i=idx: self._update(i, "target", v, rebuild=True))
            v_eff = ui.Var(b["effect"])
            dd_eff = ui.Dropdown(None, eff_opts, v_eff, command=lambda v, i=idx: self._update(i, "effect", v, rebuild=True))

            row_items = [
                ui.Label("目标", font=ui.f_zh(9, True), fg=ui.MUTED), 6, dd_tgt,
                10, ui.Label("赋予词条", font=ui.f_zh(9, True), fg=ui.MUTED), 6, dd_eff,
            ]
            box.lay.addWidget(ui.line(*row_items))

            if len(opts) > 1:
                box.lay.addSpacing(6)
                vals = list(opts)
                cur = b["val"]
                if cur not in vals:
                    vals = sorted(set(vals + [cur]))
                v_val = ui.Var(cur)
                if typ == "f100":
                    s_opts = [(v, f"{float(v):g}{suf}") for v in vals]
                    fmt_b = lambda v, sf=suf: f"{float(v):g}{sf}"
                else:
                    s_opts = [(v, f"{int(v)}{suf}") for v in vals]
                    fmt_b = lambda v, sf=suf: f"{int(v)}{sf}"

                def parse_bind(text, t=typ):
                    fv = parse_num_input(text)
                    if fv is None:
                        return None
                    if t == "f100":
                        return round(max(0.0, min(15.0, fv)), 2)
                    return max(0, min(3000, int(round(fv))))

                sl = ui.StepSlider(None, s_opts, v_val, width=250, text_width=80, on_type=parse_bind, format_val=fmt_b)
                sl.changed = True

                def on_sl(v, i=idx, lbl=head_lbl):
                    bs2 = self.bindings_getter()
                    if 0 <= i < len(bs2):
                        bs2[i]["val"] = v
                        lbl.config(text=f"#{i + 1}  {mr.binding_text(bs2[i])}")
                        self.on_change(mr.binding_text(bs2[i]), rebuild=False)

                sl.command = on_sl
                box.lay.addWidget(ui.line(ui.Label("强度数值", font=ui.f_zh(9), fg=ui.MUTED), 8, sl))

            self.layout.addWidget(box)
