"""
「ECA 脚本工坊」编辑器（V1.20.0 升级版）：
- 升级为「当 [事件] 且 [条件] 对 [目标] 执行 [动作]（数值 / 持续 / 概率 / 冷却）」
- 支持 11 种事件 × 7 种条件（血量/变量/标签/距离/昼夜）× 5 种目标 × 21 种动作（含变量/标签/安全圈收缩/随机奖池/位置互换/鱼跃冲击波/子弹时间）
- 顶部提供「14 套官方整合创意模式一键载入」与「12 条快捷规则模板」
"""
import copy

from PySide6.QtCore import Qt

import ui
from pages import custom_modifiers as cm
from pages.edit_util import small_button

try:
    from i18n import T, tr
except ImportError:
    def tr(s):
        return s

    def T(template, *args, **kw):
        return template.format(*args, **kw)

VC = Qt.AlignmentFlag.AlignVCenter


class RulesEditor:
    def __init__(self, app, view, on_apply_official=None):
        self.app, self.view = app, view
        self.on_apply_official = on_apply_official
        self.rules = []
        self.dirty = False

        # 20 套官方创意模式一键载入（需要 on_apply_official 回调来一并灌入 mods+bindings+rules）
        self.official_card = ui.Card(view, "MODES", "20 套官方整合创意模式（一键整套载入，支持继续微调与导出）", fill=ui.SKY)
        self.official_card.add(ui.text(None, "点一下直接套用整套「特性卡片 + 自由合体矩阵 + ECA 脚本」（也支持用极短预设码 P11 ~ P120 分享给发行版玩家）。", muted=True, size=9))
        from pages import random_gameplay as rg
        for start in range(0, len(rg.OFFICIAL_MODES), 5):
            rw, rl = ui.hbox(spacing=6)
            for m in rg.OFFICIAL_MODES[start:start + 5]:
                btn = small_button(f"P1{m['pid']} {tr(m['name'])}", lambda mode=m: self._apply_official(mode))
                ui.hover_help(btn, T("{0}（分享码 P1{1}）", tr(m["name"]), m["pid"]), m["desc"])
                rl.addWidget(btn, 0, VC)
            rl.addStretch(1)
            self.official_card.add(rw, top=6)

        # 快捷单条规则模板卡片
        tpl_card = ui.Card(view, "PRESET", "一键添加单条 ECA 脑洞规则", fill=ui.YELLOW)
        for start in range(0, len(cm.RULE_TEMPLATES), 4):
            row_w, row_l = ui.hbox(spacing=6)
            for name, rdata in cm.RULE_TEMPLATES[start:start + 4]:
                row_l.addWidget(small_button(name, lambda rd=rdata: self._add_rule(copy.deepcopy(rd))), 0, VC)
            row_l.addStretch(1)
            tpl_card.add(row_w, top=6)

        # 规则列表卡片
        self.card = ui.Card(view, "ECA", "ECA 脚本规则（当 [事件] 且 [条件] → 对 [目标] 执行 [动作]）", fill=ui.MINT)
        self.btn_add = small_button("空白规则", lambda: self._add_rule({
            "event": "kill", "cond": "always", "cond_val": 0, "target": "self",
            "action": "heal_pct", "val": 15, "dur": 0, "chance": 100, "cd": 1,
        }), kind="primary")
        self.btn_clear = small_button("清空", self._clear)
        self.card.head_lay.addSpacing(10)
        self.card.head_lay.addWidget(self.btn_add, 0, VC)
        self.card.head_lay.addSpacing(6)
        self.card.head_lay.addWidget(self.btn_clear, 0, VC)
        self.body_w, self.body_lay = ui.vbox(spacing=8)
        self.card.add(self.body_w, top=6)

        self.rows = [view.row(self.official_card), view.row(tpl_card), view.row(self.card)]
        self._refresh()

    def _apply_official(self, mode):
        if self.on_apply_official is not None:
            self.on_apply_official(mode)
        else:
            self.rules = cm.clean_rules(mode["payload"].get("rules") or [])
            self.dirty = True
            self._refresh()

    def load(self, data, race=None):
        self.rules = cm.clean_rules(data)
        self.dirty = False
        self._refresh()

    def dump(self):
        return {"rules": cm.clean_rules(self.rules)}

    def set_visible(self, on):
        for r in self.rows:
            r.setVisible(on)

    def _add_rule(self, rule):
        if len(self.rules) >= cm.MAX_RULES:
            self.app.say(T("最多添加 {0} 条触发规则。", cm.MAX_RULES), "warn")
            return
        cleaned = cm.clean_rule(rule)
        if not cleaned:
            return
        self.rules.append(cleaned)
        self.dirty = True
        self._refresh()

    def _del_rule(self, idx):
        if 0 <= idx < len(self.rules):
            self.rules.pop(idx)
            self.dirty = True
            self._refresh()

    def _clear(self):
        if not self.rules:
            return
        self.rules = []
        self.dirty = True
        self._refresh()

    def _update(self, idx, key, val, rebuild=False):
        if 0 <= idx < len(self.rules):
            self.rules[idx][key] = val
            if key == "action":
                self.rules[idx]["val"] = cm.RULE_ACTION_DEFAULT.get(val, 1)
                rebuild = True
            if key == "cond" and val in ("hp_below", "vip_hp_below", "var_ge", "has_tag", "dist_teammate_gt", "dist_extract_gt") and self.rules[idx]["cond_val"] == 0:
                self.rules[idx]["cond_val"] = {"hp_below": 30, "vip_hp_below": 40, "var_ge": 5, "has_tag": 1, "dist_teammate_gt": 15, "dist_extract_gt": 40}[val]
                rebuild = True
            self.dirty = True
            if rebuild:
                self._refresh()
            else:
                self._refresh_header(idx)

    def _refresh_header(self, idx):
        lbl = self._summary_labels.get(idx)
        if lbl is not None and 0 <= idx < len(self.rules):
            lbl.config(text=f"#{idx + 1}  {cm.rule_text(self.rules[idx])}")

    def _refresh(self):
        ui.clear_layout(self.body_lay)
        self._summary_labels = {}
        self.btn_add.set_enabled(len(self.rules) < cm.MAX_RULES)
        self.btn_clear.set_enabled(bool(self.rules))

        if not self.rules:
            self.body_lay.addWidget(ui.text(
                None, "当前还没有触发规则。可以点上方「20 套官方预设」或「单条脑洞模板」快速试用，或点「空白规则」自由组合。",
                muted=True, size=9))
            return

        ev_opts = [(k, lab) for _id, k, lab in cm.RULE_EVENTS]
        cond_opts = [(k, lab) for _id, k, lab in cm.RULE_CONDS]
        tgt_opts = [(k, lab) for _id, k, lab in cm.RULE_TARGETS]
        act_opts = [(k, lab) for _id, k, lab, _pl, _def in cm.RULE_ACTIONS]
        drop_opts = [(i, lab) for i, _k, lab in cm.RULE_DROP_STRATS]

        for idx, r in enumerate(self.rules):
            box = ui.Box(None, fill=ui.PANEL, border=2, shadow=3, pad=(10, 8, 10, 8))
            sum_lbl = ui.Label(f"#{idx + 1}  {cm.rule_text(r)}", font=ui.f_zh(10, True), fg=ui.INK, wrap=True)
            self._summary_labels[idx] = sum_lbl
            del_btn = small_button("删除", lambda i=idx: self._del_rule(i), kind="danger")
            box.lay.addWidget(ui.line(sum_lbl, "<>", del_btn))
            box.lay.addSpacing(6)

            # 第一行：当 [事件] 且 [条件] [条件值]
            v_ev = ui.Var(r["event"])
            dd_ev = ui.Dropdown(None, ev_opts, v_ev, command=lambda v, i=idx: self._update(i, "event", v, rebuild=True))
            v_cond = ui.Var(r.get("cond", "always"))
            dd_cond = ui.Dropdown(None, cond_opts, v_cond, command=lambda v, i=idx: self._update(i, "cond", v, rebuild=True))
            row1_items = [ui.Label("当", font=ui.f_zh(9, True), fg=ui.MUTED), 6, dd_ev,
                          10, ui.Label("且", font=ui.f_zh(9, True), fg=ui.MUTED), 6, dd_cond]
            if r.get("cond", "always") not in ("always", "night_only", "is_vip"):
                cmin, cmax = (1, 9) if r.get("cond") == "has_tag" else (0, 1000)
                cur_cv = max(cmin, min(cmax, int(r.get("cond_val", cmin))))
                if cur_cv != r.get("cond_val"):
                    r["cond_val"] = cur_cv
                v_cv = ui.Var(str(cur_cv))
                st_cv = ui.Stepper(None, v_cv, cmin, cmax, width=3,
                                   command=lambda *_a, i=idx, vv=v_cv, lo=cmin: self._update(i, "cond_val", int(vv.get() or lo)))
                row1_items += [6, st_cv]
            box.lay.addWidget(ui.line(*row1_items))
            box.lay.addSpacing(6)

            # 第二行：→ 对 [目标] 执行 [动作]
            act = r["action"]
            v_tgt = ui.Var(r.get("target", "self"))
            dd_tgt = ui.Dropdown(None, tgt_opts, v_tgt, command=lambda v, i=idx: self._update(i, "target", v))
            v_act = ui.Var(act)
            dd_act = ui.Dropdown(None, act_opts, v_act, command=lambda v, i=idx: self._update(i, "action", v, rebuild=True))
            if act in cm.RULE_FIXED_TARGET_ACTIONS:
                row2_items = [
                    ui.Label("→ 执行", font=ui.f_zh(9, True), fg=ui.INK), 6, dd_act,
                    10, ui.Label("（固定目标 / 全局生效）", font=ui.f_zh(8), fg=ui.MUTED),
                ]
            else:
                row2_items = [
                    ui.Label("→ 对", font=ui.f_zh(9, True), fg=ui.INK), 6, dd_tgt,
                    10, ui.Label("执行", font=ui.f_zh(9, True), fg=ui.MUTED), 6, dd_act,
                ]
                if act in cm.RULE_GLOBAL_NOTE_ACTIONS:
                    row2_items += [8, ui.Label("（当前按全局/本机生效）", font=ui.f_zh(8), fg=ui.MUTED)]
            box.lay.addWidget(ui.line(*row2_items))
            box.lay.addSpacing(6)

            # 第三行：参数值 / 持续 / 概率 / 冷却
            items = []
            if act == "drop_strat":
                v_drop = ui.Var(r["val"])
                dd_drop = ui.Dropdown(None, drop_opts, v_drop, command=lambda v, i=idx: self._update(i, "val", int(v)))
                items += [ui.Label("呼叫战备", font=ui.f_zh(9), fg=ui.MUTED), 6, dd_drop, 12]
            elif act not in cm.RULE_NO_VAL_ACTIONS:
                plab = next((p for _id, k, _l, p, _d in cm.RULE_ACTIONS if k == act), "数值")
                v_val = ui.Var(str(r["val"]))
                st_val = ui.Stepper(None, v_val, 1, 5000, width=4,
                                    command=lambda *_a, i=idx, vv=v_val: self._update(i, "val", int(vv.get() or 1)))
                items += [ui.Label(plab, font=ui.f_zh(9), fg=ui.MUTED), 6, st_val, 12]

            if act in ("dmg_buff", "speed_buff", "set_tag"):
                v_dur = ui.Var(str(r["dur"]))
                st_dur = ui.Stepper(None, v_dur, 0, 600, width=3,
                                    command=lambda *_a, i=idx, vv=v_dur: self._update(i, "dur", int(vv.get() or 0)))
                items += [ui.Label("持续秒(0=永久)", font=ui.f_zh(9), fg=ui.MUTED), 6, st_dur, 12]

            v_ch = ui.Var(str(r["chance"]))
            st_ch = ui.Stepper(None, v_ch, 1, 100, width=3,
                               command=lambda *_a, i=idx, vv=v_ch: self._update(i, "chance", int(vv.get() or 100)))
            items += [ui.Label("概率%", font=ui.f_zh(9), fg=ui.MUTED), 6, st_ch, 12]

            cd_lab = "周期秒" if r["event"] == "timer" else "冷却秒"
            v_cd = ui.Var(str(r["cd"]))
            st_cd = ui.Stepper(None, v_cd, 0, 600, width=3,
                               command=lambda *_a, i=idx, vv=v_cd: self._update(i, "cd", int(vv.get() or 0)))
            items += [ui.Label(cd_lab, font=ui.f_zh(9), fg=ui.MUTED), 6, st_cd]

            box.lay.addWidget(ui.line(*items))
            self.body_lay.addWidget(box)
