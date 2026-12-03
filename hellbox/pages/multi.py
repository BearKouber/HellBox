"""
联机页：收进 13 人房间、分头行动、状态栏（简化 HUD / 显示延迟 / 网络冲突显示）、好友（给好友点赞 / 自动刷新）、快捷语音。
"""
import build
import hellbox_options as options
import ui
from pages import play_modes as pm
from pages import profile_feed
from pages import room_desc
from pages.base import Page
from pages.hop_rows import HopRows
from pages.options_widgets import apply
from PySide6.QtCore import Qt
from PySide6.QtWidgets import QGridLayout, QWidget

try:
    from i18n import T, tr
except ImportError:
    def tr(s):
        return s

    def T(template, *args, **kw):
        return template.format(*args, **kw)

POLL_MS = 2000
OCT = "来自 Oct0pu5"
DH_YIELD = "此项已由 DH 提供"
VOICE_OPTIONS = list(options.VOICE.items())
VOICE_KEYS = (("voice5", "F5", "↑"), ("voice6", "F6", "↓"), ("voice7", "F7", "←"), ("voice8", "F8", "→"))

SPLIT_ASK = (
    "13 人房间要打开了。要不要同时打开「分头行动」？\n\n"
    "开了以后镜头只跟着自己、能走出队伍画面，人多时不用挤在同一个画面里，玩起来更舒服。"
    "队友照你这个房主的设置一起开。以后也可以在本页的「对局规则」里开关。"
)

RULES = [
    "默认只让开了多人拓展的 HellBox 玩家进你的房间（原版无 MOD 玩家进不来）；房里有老版 8 人玩家限 8 人，全员新版 13 人可进满 13 人。",
    "任务里默认常驻显示全部队友的完整状态栏（4×4 共 16 格板型，自己固定在左下第 1 格，兼容无 MOD 原版房）；按 Tab 时地图半透明居中显示；可在下面「状态栏」开启「简化 HUD」改为平时只显示自己与右上角阵亡队友、按 Tab 展开全部。",
    "出发舱按人数自适应：1～4 人每舱 1 人，5～8 人每舱 2 人，9～12 人每舱 3 人，13 人每舱 4 人；全员进舱后倒计时 3 秒出发。",
    "第 5～8 人颜色为红、白、青、粉，第 9～13 人为紫、莱姆绿、琥珀、靛蓝、珊瑚；遭遇战刷怪按原版规律随人数递增。",
    "救援一次最多复活 4 人，先救死得早的，没复活的等下一次救援。",
    "装备界面只有 4 栏：有人坐 5～13 号时，先显示你自己那一栏，其余队友显示为小卡片。",
    "开着也能进别人的普通或老版 8 人房间，届时自动按房主上限运行。",
    "关闭 HellBox 后多人拓展自动暂停（按原版 4 人运行，不再拦截无 MOD 玩家），重新打开 HellBox 后恢复。",
]


class MultiPage(Page):
    key = "multi"
    tab = "联机"
    when = "立即生效"
    when_note = "房间和对局规则跟随房主；状态栏、好友、语音只影响自己"
    needs_core = True

    def build(self):
        cfg = options.load()
        self.reading_cf = False
        seg_btn = dict(font=ui.f_zh(9, True), padx=7, pady=2, shadow=2)

        # ---- 客机提示条
        self.guest_banner = ui.banner("", ui.SKY)
        self.guest_row = self.view.row(self.guest_banner)
        self.guest_row.setVisible(False)

        # ---- 第 1 行：房间 + 对局规则
        room = ui.Card(self.view, "ROOM", "房间", fill=ui.SKY)
        self.eight = ui.Var(build.get_eight_players())
        self.toggle = ui.Toggle(None, self.eight, command=self.apply_eight)
        self.toggle.blocked = self._blocked
        self.eight_follow = ui.Follow("房主：关")
        self.eight_follow.setVisible(False)
        room.row("13 人房间", self.toggle, self.eight_follow, sub=ui.tags("host"),
                 help="房间最多 13 人；只有开了 HellBox 的玩家能进。")
        room.add(ui.text(room.body, "· 只让开了 HellBox 的玩家进；房里有老版 8 人玩家时限 8 人。\n· 状态栏照下面「状态栏」的设置摆。",
                         muted=True, size=9), top=6)
        self.hint = room.add(ui.text(room.body, "", muted=True, size=9), top=4)
        self.hint.setVisible(False)
        room.add(ui.line(ui.Button(None, "全部规则（8 条）…", self._show_rules, **seg_btn)), top=8)

        rule = ui.Card(self.view, "RULE", "对局规则", fill=ui.YELLOW)
        self.split_var = ui.Var(self._read_split())
        self.split_toggle = ui.Toggle(None, self.split_var, command=self._toggle_split)
        self.split_follow = ui.Follow("房主：关")
        self.split_follow.setVisible(False)
        rule.row("分头行动", self.split_toggle, self.split_follow, sub=ui.tags("host"),
                 help="镜头只跟着自己，全队能各自走开。死后按 W / A 看上一位、S / D 看下一位。画面比例跟游戏设置走。")
        rule.add(ui.text(rule.body, "「玩法」「难度」两页也是跟随房主。你当房主时全队照你的来。",
                         muted=True, size=9), top=6)
        self.view.row(room, rule)

        # ---- 第 2 行：屏蔽（拉黑）
        blk = ui.Card(self.view, "BLOCK", "屏蔽（拉黑）", fill=ui.SALMON, note="按 Steam 屏蔽名单生效")
        self.block_join_var = ui.Var(cfg["block_join"])
        self.block_join_toggle = ui.Toggle(
            None, self.block_join_var,
            command=lambda: apply(self.app, {"block_join": bool(self.block_join_var.get())}),
        )
        blk.row(
            "屏蔽的人进不了房", self.block_join_toggle, sub=ui.tags("whenhost"),
            help="你当房主时，在 Steam 上被你屏蔽（屏蔽所有通信）的人申请加入会被拒绝。其他人照原版。",
        )
        self.block_hide_var = ui.Var(cfg["block_hide_rooms"])
        self.block_hide_toggle = ui.Toggle(
            None, self.block_hide_var,
            command=lambda: apply(self.app, {"block_hide_rooms": bool(self.block_hide_var.get())}),
        )
        blk.row(
            "选房藏起屏蔽的人的房间", self.block_hide_toggle, sub=ui.tags("self"),
            help="公开房间列表里，Steam 能查到你屏蔽的人所在的房间就不显示。查不到（对方隐私设置）的照常显示。",
        )
        blk.add(ui.text(
            blk.body,
            "在 Steam 玩家资料里选「屏蔽所有通信」即可拉黑；这里控制拦不拦他进你的房、找房时藏不藏他的房。",
            muted=True, size=9,
        ), top=6)
        self.view.row(blk)

        # ---- 第 2 行：状态栏 + 好友
        h = self.hop = HopRows(self)
        hud = ui.Card(self.view, "HUD", "状态栏", fill=ui.MINT, note="只影响自己")
        h.toggle(hud, "simple_hud", "简化 HUD",
                 "平时只显示自己和阵亡队友，按住 Tab 再展开全部队友的完整状态栏。")
        self.ping_var = ui.Var(cfg["dh_ping"])
        self.ping_toggle = ui.Toggle(None, self.ping_var, command=lambda: apply(self.app, {"dh_ping": bool(self.ping_var.get())}))
        self.ping_note = ui.Label("", font=ui.f_zh(9), fg=ui.MUTED)
        self.ping_note.setVisible(False)
        hud.row("显示延迟", self.ping_toggle, sub=self.ping_note, credit=OCT,
                help="在队友状态卡下面标出延迟（最近 5 次平均）。")
        h.toggle(hud, "net_conflict_show", "网络冲突显示",
                 "掉线、进房冲突时直接写出是和哪位玩家断开连接的。")

        fr = ui.Card(self.view, "FRIEND", "好友", fill=ui.TAN, note="只影响自己")
        self.cf_on = ui.Var(build.get_commend_friends())
        self.cf_toggle = ui.Toggle(None, self.cf_on, command=self.apply_commend)
        self.cf_left = ui.Label("", font=ui.f_zh(9), fg=ui.MUTED)
        fr.row("给好友点赞", self.cf_toggle, sub=self.cf_left,
               help="游戏里右键 Steam 好友也能点赞。每周 10 次。")
        self.friends_var = ui.Var(cfg["dh_friends"])
        self.friends_toggle = ui.Toggle(None, self.friends_var,
                                        command=lambda: apply(self.app, {"dh_friends": bool(self.friends_var.get())}))
        self.friends_note = ui.Label("", font=ui.f_zh(9), fg=ui.MUTED)
        self.friends_note.setVisible(False)
        fr.row("好友列表自动刷新", self.friends_toggle, sub=self.friends_note, credit=OCT,
               help="多人界面切到「好友」马上刷新一次。")
        self.view.row(hud, fr)

        # ---- 第 3 行：快捷语音
        v = ui.Card(self.view, "VOICE", "快捷语音", fill=ui.SALMON, note="只影响自己")
        self.voice_on = ui.Var(cfg["voice"])
        self.voice_toggle = ui.Toggle(None, self.voice_on, command=lambda: apply(self.app, {"voice": bool(self.voice_on.get())}))
        v.row("快捷语音", self.voice_toggle, sub="键鼠 F5～F8，手柄长按十字键",
              help="键鼠按 F5～F8、手柄按住十字键半秒，播放下面设置好的语音。F1～F4 和十字键单击仍是原版。")
        self.voice_vars, self.voice_boxes = {}, {}
        keys_w = QWidget()
        gl = QGridLayout(keys_w)
        gl.setContentsMargins(8, 6, 8, 0)
        gl.setHorizontalSpacing(14)
        gl.setVerticalSpacing(8)
        for i, (key, klabel, pad) in enumerate(VOICE_KEYS):
            var = ui.Var(cfg[key])
            box = ui.Dropdown(None, VOICE_OPTIONS, var, width=9, font=ui.f_zh(9, True), shadow=2,
                              command=lambda value, k=key: apply(self.app, {k: value}))
            ui.hover_help(box, f"{klabel} / {pad}", T("键鼠按 {0}，或手柄按住十字键 {1} 半秒，喊这一句。", klabel, pad))
            self.voice_vars[key], self.voice_boxes[key] = var, box
            gl.addWidget(ui.Label(f"{klabel} / {pad}", font=ui.f_mono(10, True)), i // 2, (i % 2) * 2)
            gl.addWidget(box, i // 2, (i % 2) * 2 + 1)
        gl.setColumnStretch(1, 1)
        gl.setColumnStretch(3, 1)
        v.add(keys_w)
        self.view.row(v)

        self.app.after(400, self._tick)

    def _show_rules(self):
        ui.message(self.app, "\n\n".join("· " + tr(r) for r in RULES), kind="info", ok="确定")

    def _read_split(self):
        play = next((p for p in getattr(self.app, "pages", ()) if p.key == "play"), None)
        cfg = play.cfg if (play is not None and isinstance(getattr(play, "cfg", None), dict)) else pm.load()
        return "split" in pm.split_list(cfg.get("event"))

    def _set_split_value(self, on):
        play = next((p for p in getattr(self.app, "pages", ()) if p.key == "play"), None)
        cfg = pm.load()
        evs = pm.split_list(cfg.get("event"))
        if on and "split" not in evs:
            evs.append("split")
        elif not on and "split" in evs:
            evs = [e for e in evs if e != "split"]
        new_event = ",".join(e for e in pm.CUSTOM_KEYS if e in evs)
        pm.update_keys({"event": new_event})
        if play is not None and isinstance(getattr(play, "cfg", None), dict):
            play.cfg["event"] = new_event
            play.sync()
        room_desc.refresh()

    def _toggle_split(self):
        on = bool(self.split_var.get())
        try:
            self._set_split_value(on)
        except OSError as e:
            self.app.say(T("「分头行动」保存失败：{0}", e), "err")
            self.sync()
            return
        self.app.say(tr("「分头行动」已打开。") if on else tr("「分头行动」已关闭。"), "ok")
        self.sync()

    def _reason(self):
        if self.app.busy:
            return self.app._busy_hint()
        if self.app.mod_on() and not build.eight_capable_now():
            return "当前游戏脚本被其他 MOD（如 QoL / Dive Harder）改过，13 人拓展不可用。"
        return ""

    def _blocked(self):
        reason = self._reason()
        if reason:
            self.app.say(reason, "warn")

    def apply_eight(self):
        on = bool(self.eight.get())
        opened_split = False
        if on and build.camera_enabled() and not self._read_split() and self.app.ask(SPLIT_ASK):
            try:
                self._set_split_value(True)
                self.split_var.set(True)
                opened_split = True
            except OSError as e:
                self.app.say(T("「分头行动」保存失败：{0}", e), "err")

        def _clear_boss_invasion():
            from pages import custom_modifiers as cm
            from pages import data_blocks as db
            cleared = False
            cfg = pm.load()
            evs = pm.split_list(cfg.get("event"))
            if "boss_invasion" in evs:
                new_event = ",".join(e for e in pm.CUSTOM_KEYS if e in evs and e != "boss_invasion")
                try:
                    pm.update_keys({"event": new_event})
                    cleared = True
                except OSError:
                    pass
                play = next((p for p in getattr(self.app, "pages", ()) if p.key == "play"), None)
                if play is not None and isinstance(getattr(play, "cfg", None), dict):
                    play.cfg["event"] = new_event
            items = cm.load_library()
            cm_changed = False
            for it in items:
                if it.get("enabled") and cm.needs_boss_multi(it["payload"]):
                    it["enabled"] = False
                    cm_changed = True
            if cm_changed:
                try:
                    cm.save_library(items)
                    db.sync_live_from_disk()
                    cleared = True
                except OSError:
                    pass
                play = next((p for p in getattr(self.app, "pages", ()) if p.key == "play"), None)
                if play is not None and hasattr(play, "reload_custom_modifiers"):
                    self.app.after(0, play.reload_custom_modifiers)
            if cleared:
                room_desc.refresh()
            return cleared

        def action():
            build.set_eight_players(on)
            cleared_boss = (not on) and _clear_boss_invasion()
            build.write_live_options()
            room_desc.refresh()
            word = tr("已开启") if on else tr("已关闭")
            boss_note = tr("（已同时取消「Boss 入侵」）") if cleared_boss else ""
            if build.game_running():
                if opened_split:
                    return tr("13 人房间已开启，游戏内立即生效；「分头行动」已打开，下一关生效。")
                return T("13 人房间{0}，游戏内立即生效。", word) + boss_note
            if opened_split:
                return tr("13 人房间已开启、「分头行动」已打开，下次开游戏生效。")
            return T("13 人房间{0}，下次开游戏生效。", word) + boss_note

        self.app.run(action)

    def apply_commend(self):
        on = bool(self.cf_on.get())

        def action():
            build.set_commend_friends(on)
            build.write_live_options()
            word = tr("打开") if on else tr("关闭")
            if build.game_running():
                return T('好友点赞已{0}，下次打开右键菜单生效。', word)
            return T('好友点赞已{0}，下次开游戏生效。', word)

        self.app.run(action)

    def _tick(self):
        running = self.app.state["running"]
        if self.app.current is self:
            if running and not self.reading_cf:
                self.reading_cf = True
                self.app.bg(profile_feed.read, self._got_cf)
            self.sync()
        if not running:
            self._show_cf(None)
        self.app.after(POLL_MS, self._tick)

    def on_show(self):
        if self.app.state["running"] and not self.reading_cf:
            self.reading_cf = True
            self.app.bg(profile_feed.read, self._got_cf)
        self.sync()

    def _got_cf(self, ok, st):
        self.reading_cf = False
        self._show_cf(st if ok else None)

    def _show_cf(self, st):
        if st and st["ok"]:
            self.cf_left.config(text=T('本周还剩 {0} 次。', st['cl']), fg=ui.MUTED if st["cl"] > 0 else ui.BAD)
        else:
            self.cf_left.config(text="", fg=ui.MUTED)

    def sync(self):
        live = not self.app.busy
        self.sync_core()
        self.hop.sync(live)

        ginfo = pm.guest_info(running=bool(self.app.state.get("running")))
        guest = ginfo["guest"]
        self.guest_row.setVisible(guest)
        if guest:
            hname = ginfo["host_name"]
            if ginfo["host_hb"]:
                if hname:
                    txt = T("你在「{0}」的房间（房主装了 HellBox）：标着「跟随房主」的照房主的来，这里只能看。房主没装 HellBox 时，这些都按原版。", hname)
                else:
                    txt = tr("你在别人的房间（房主装了 HellBox）：标着「跟随房主」的照房主的来，这里只能看。房主没装 HellBox 时，这些都按原版。")
                fl = ginfo["follow"]
                hp = ginfo.get("host_play") or {}
                on_8p = bool(fl.get("eight_players"))
                on_sp = bool(fl["split"]) if "split" in fl else ("split" in (hp.get("events") or ()))
                self.eight_follow.set_text(tr("房主：开") if on_8p else tr("房主：关"))
                self.split_follow.set_text(tr("房主：开") if on_sp else tr("房主：关"))
            else:
                if hname:
                    txt = T("你在「{0}」的房间（房主没装 HellBox）：标着「跟随房主」的项按原版运行。", hname)
                else:
                    txt = tr("你在别人的房间（房主没装 HellBox）：标着「跟随房主」的项按原版运行。")
                self.eight_follow.set_text(tr("原版（关）"))
                self.split_follow.set_text(tr("原版（关）"))
            self.guest_banner.lab.config(text=txt)

        self.toggle.setVisible(not guest)
        self.eight_follow.setVisible(guest)
        self.split_toggle.setVisible(not guest)
        self.split_follow.setVisible(guest)

        reason = self._reason()
        self.toggle.set_enabled(not reason)
        self.split_toggle.set_enabled(live and build.camera_enabled())
        if not self.app.busy:
            on = build.get_eight_players()
            if self.eight.get() != on:
                self.eight.set(on)
            sp = self._read_split()
            if self.split_var.get() != sp:
                self.split_var.set(sp)
            cf = build.get_commend_friends()
            if self.cf_on.get() != cf:
                self.cf_on.set(cf)
            cfg = options.load()
            for var, val in ((self.ping_var, cfg["dh_ping"]), (self.friends_var, cfg["dh_friends"]),
                             (self.voice_on, cfg["voice"]),
                             (self.block_join_var, cfg["block_join"]),
                             (self.block_hide_var, cfg["block_hide_rooms"])):
                if var.get() != val:
                    var.set(val)
            for key, box in self.voice_boxes.items():
                if self.voice_vars[key].get() != cfg[key]:
                    self.voice_vars[key].set(cfg[key])
                box.set_enabled(live and cfg["voice"])
            dh = build.dive_harder_on()
            self.ping_toggle.set_enabled(live and not dh)
            self.friends_toggle.set_enabled(live and not dh)
            dh_txt = tr(DH_YIELD) if dh else ""
            for lbl in (self.ping_note, self.friends_note):
                if lbl.text() != dh_txt:
                    lbl.config(text=dh_txt)
                    lbl.setVisible(bool(dh_txt))
        self.cf_toggle.set_enabled(live)
        self.voice_toggle.set_enabled(live)
        self.block_join_toggle.set_enabled(live)
        self.block_hide_toggle.set_enabled(live)
        if self.app.mod_on() and not build.eight_capable_now():
            self.hint.config(text=tr("当前游戏脚本被其他 MOD（如 QoL / Dive Harder）改过，13 人拓展不可用。"))
            self.hint.setVisible(True)
        else:
            self.hint.setVisible(False)
