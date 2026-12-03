"""
多人页（HD1-039，2026-11-26 用户定：单独一页、只在开发者模式显示；2026-11-29 删掉「只看自己」和「左右两列」、新增「省略显示」；
同日将「只让 HellBox 玩家进」默认合并进多人开关：开启后自动禁止无 MOD 玩家进房，并弹窗询问是否同时开启分屏；
2026-12-02 分屏页删掉，这里问的改成「玩法」页修正参数里的「分头行动」）：
多人房间开关 + 状态栏摆法。
开关存在 mod/eight_players.txt，状态栏存在 mod/eight_players_hud.txt
（摆法 rows / small 二选一 + 省略显示 compact 开关，如 small / compact / small+compact，空 = 两排 + 完整显示），
装核心时一起装（mod/eight_players.py 改原版脚本 + mod/src/hellbox_8p.lua 管规则），所以要在游戏关着时切换。
"""
import build
import ui
from pages import play_modes as pm
from pages import room_desc
from pages.base import Page
try:
    from i18n import T, tr
except ImportError:
    def tr(s):
        return s

    def T(template, *args, **kw):
        return template.format(*args, **kw)

SPLIT_ASK = (
    "13 人房间要打开了。要不要同时打开「分头行动」？\n\n"
    "开了以后镜头只跟着自己、能走出队伍画面，人多时不用挤在同一个画面里，玩起来更舒服。"
    "队友照你这个房主的设置一起开。以后也可以在「玩法」页的修正参数里开关。"
)

RULES = [
    "默认只让开了多人拓展的 HellBox 玩家进你的房间（原版无 MOD 玩家进不来）；房里有老版 8 人玩家限 8 人，全员新版 13 人可进满 13 人。",
    "任务里默认常驻显示全部队友的完整状态栏（4×4 共 16 格板型，自己固定在左下第 1 格，兼容无 MOD 原版房）；按 Tab 时地图半透明居中显示；可在「显示」页开启「简化 HUD」改为平时只显示自己与右上角阵亡队友、按 Tab 展开全部。",
    "出发舱按人数自适应：1～4 人每舱 1 人，5～8 人每舱 2 人，9～12 人每舱 3 人，13 人每舱 4 人；全员进舱后倒计时 3 秒出发。",
    "第 5～8 人颜色为红、白、青、粉，第 9～13 人为紫、莱姆绿、琥珀、靛蓝、珊瑚；遭遇战刷怪按原版规律随人数递增。",
    "救援一次最多复活 4 人，先救死得早的，没复活的等下一次救援。",
    "装备界面只有 4 栏：有人坐 5～13 号时，先显示你自己那一栏，其余队友显示为小卡片。",
    "开着也能进别人的普通或老版 8 人房间，届时自动按房主上限运行。",
    "关闭 HellBox 后多人拓展自动暂停（按原版 4 人运行，不再拦截无 MOD 玩家），重新打开 HellBox 后恢复。",
]


class MultiPage(Page):
    key = "multi"
    tab = "多人"
    when = "立即生效 · 游戏运行时也能修改"

    def build(self):
        room = ui.Card(self.view, "ROOM", "13 人房间", fill=ui.SKY)
        self.eight = ui.Var(build.get_eight_players())
        self.toggle = ui.Toggle(None, self.eight, command=self.apply)
        self.toggle.blocked = self._blocked
        w, lay = ui.hbox()
        lay.addWidget(self.toggle, 0, ui.Qt.AlignmentFlag.AlignVCenter)
        lay.addSpacing(14)
        lay.addWidget(ui.text(None, "房间最多 13 人\n开启后其他无 MOD 玩家不能进你的房间，同样开了新版的玩家可当第 9～13 人", bold=True), 1)
        room.add(w)
        self.hint = room.add(ui.text(room.body, "", muted=True, size=9), top=12)

        rules = ui.Card(self.view, "RULES", "怎么算", fill=ui.YELLOW)
        for i, line in enumerate(RULES):
            rules.add(ui.text(rules.body, "· " + tr(line), size=9), top=0 if i == 0 else 6)

        self.view.row(room, rules)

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

    def apply(self):
        on = bool(self.eight.get())
        opened_split = False
        if on and build.camera_enabled():
            # 改玩法页手里那份设置（它自己存盘时会整份写回，不能绕过它直接改文件）
            play = next((p for p in self.app.pages if p.key == "play"), None)
            cfg = play.cfg if play is not None else pm.load()
            evs = pm.split_list(cfg.get("event"))
            if "split" not in evs and self.app.ask(SPLIT_ASK):
                evs.append("split")
                cfg["event"] = ",".join(e for e in pm.CUSTOM_KEYS if e in evs)
                try:
                    pm.save(cfg)
                    opened_split = True
                    room_desc.refresh()
                    if play is not None:
                        play.sync()
                except OSError as e:
                    self.app.say(T("「分头行动」保存失败：{0}", e), "err")

        def _clear_boss_invasion():
            cfg = pm.load()
            evs = pm.split_list(cfg.get("event"))
            if "boss_invasion" not in evs:
                return False
            cfg["event"] = ",".join(e for e in pm.CUSTOM_KEYS if e in evs and e != "boss_invasion")
            try:
                pm.save(cfg)
            except OSError:
                return False
            room_desc.refresh()
            return True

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

    def sync(self):
        reason = self._reason()
        self.toggle.set_enabled(not reason)
        if not self.app.busy:
            on = build.get_eight_players()
            if self.eight.get() != on:
                self.eight.set(on)
        if not self.app.mod_on():
            text = "核心没开：开关会记住，打开核心后生效。"
        elif not build.eight_capable_now():
            text = "当前游戏脚本被其他 MOD（如 QoL / Dive Harder）改过，13 人拓展不可用。"
        else:
            text = "支持热切换：游戏运行时也能随时开关（已在 5～13 人局里关闭不会踢出已有队友）。"
        self.hint.config(text=tr(text))
