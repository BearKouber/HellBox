"""
多人页（HD1-039，2026-11-26 用户定：单独一页、只在开发者模式显示；2026-11-29 删掉「只看自己」和「左右两列」、新增「省略显示」；
同日新增「只让 HellBox 玩家进」开关以及打开 8 人房间时弹窗询问是否同时开启分屏）：
8 人房间开关 + 只让 HellBox 玩家进开关 + 状态栏摆法。
开关分别存在 mod/eight_players.txt、mod/eight_players_only.txt，状态栏存在 mod/eight_players_hud.txt
（摆法 rows / small 二选一 + 省略显示 compact 开关，如 small / compact / small+compact，空 = 两排 + 完整显示），
装核心时一起装（mod/eight_players.py 改原版脚本 + mod/src/hellbox_8p.lua 管规则），所以要在游戏关着时切换。
"""
import build
import ui
from pages import split as split_page
from pages.base import Page
try:
    from i18n import T, tr
except ImportError:
    def tr(s):
        return s

    def T(template, *args, **kw):
        return template.format(*args, **kw)

# 状态栏（用户 2026-11-29）：摆法二选一（两排 / 小一号一排），「省略显示」单独开关，两种摆法都能配
HUD_OPTIONS = [("rows", "两排"), ("small", "小一号一排")]
HUD_HINTS = {
    "rows": "1～4 号照原版，第 5～8 人在原来那排的正上方；打开地图时上面那排会让到地图上方。",
    "small": "所有人的状态栏都缩小，按在场人数在屏幕下方居中排成一排（地图、呼叫支援也跟着变小）。",
}
ONLY_HINT = "你当房主时生效。关着时：房里有原版玩家就最多 4 人、每个出发舱 1 人，和原版一样。"
SPLIT_ASK = (
    "8 人房间要打开了。要不要同时打开分屏？\n\n"
    "分屏后镜头只跟着你自己、能走出队伍画面，人多时不用挤在同一个画面里，玩起来更舒服。以后也可以在「分屏」页开关。"
)
COMPACT_HINT = "按住呼叫支援、打开地图（Tab）时照常展开；两排时上面那排跟着往下靠。"
SELF_BRIGHT_HINT = "你自己（本机玩家）那一栏的名字是白字、底色更亮，一眼就能找到自己。"

RULES = [
    "房间里有没开 8 人房间的玩家时，最多 4 人（他们的游戏只有 4 个位置）；他们走了，再放开到 8 人。",
    "出发舱每个最多进 2 人，8 个人都能进去；所有人都进去后照原版倒计时 3 秒出发。房里有原版玩家时每个舱 1 人，和原版一样。",
    "第 5～8 人的颜色是红、白、青、粉。",
    "救援一次最多复活 4 人，先救死得早的，没复活的等下一次救援。",
    "装备界面只有 4 栏：有人坐 5～8 号时，先显示你自己的那一栏。",
    "开着也能进别人的普通房间，那时和原版一样最多 4 人。",
]


class MultiPage(Page):
    key = "multi"
    tab = "多人"
    when = "游戏关着时切换"

    def build(self):
        room = ui.Card(self.view, "ROOM", "8 人房间", fill=ui.SKY)
        self.eight = ui.Var(build.get_eight_players())
        self.toggle = ui.Toggle(None, self.eight, command=self.apply)
        self.toggle.blocked = self._blocked
        w, lay = ui.hbox()
        lay.addWidget(self.toggle, 0, ui.Qt.AlignmentFlag.AlignVCenter)
        lay.addSpacing(14)
        lay.addWidget(ui.text(None, "房间最多 8 人\n同样开了的玩家才能当第 5～8 人", bold=True), 1)
        room.add(w)
        self.hint = room.add(ui.text(room.body, "", muted=True, size=9), top=12)

        self.only = ui.Var(build.get_eight_only())
        self.only_toggle = ui.Toggle(None, self.only, command=self.apply_only)
        self.only_toggle.blocked = self._blocked
        w_only, lay_only = ui.hbox()
        lay_only.addWidget(self.only_toggle, 0, ui.Qt.AlignmentFlag.AlignVCenter)
        lay_only.addSpacing(14)
        lay_only.addWidget(ui.text(None, "只让 HellBox 玩家进\n没开 8 人房间的玩家（包括原版）进不了你的房间", bold=True), 1)
        room.add(w_only, top=14)
        self.only_hint = room.add(ui.text(room.body, tr(ONLY_HINT), muted=True, size=9), top=6)

        layout, compact = build.get_eight_hud()
        room.add(ui.text(room.body, "状态栏", bold=True), top=16)
        self.hud = ui.Var(layout)
        self.seg = ui.Segmented(None, HUD_OPTIONS, self.hud, command=lambda _v: self.apply_hud(), padx=10)
        room.add(self.seg, align=ui.LEFT, top=6)
        self.hud_hint = room.add(ui.text(room.body, "", muted=True, size=9), top=6)
        self.compact = ui.Var(compact)
        self.compact_toggle = ui.Toggle(None, self.compact, command=self.apply_hud)
        self.compact_toggle.blocked = self._blocked
        w2, lay2 = ui.hbox()
        lay2.addWidget(self.compact_toggle, 0, ui.Qt.AlignmentFlag.AlignVCenter)
        lay2.addSpacing(14)
        lay2.addWidget(ui.text(None, "省略显示\n只留名字那一排，不显示武器和弹药", bold=True), 1)
        room.add(w2, top=12)
        self.compact_hint = room.add(ui.text(room.body, tr(COMPACT_HINT), muted=True, size=9), top=6)
        self.self_bright_hint = room.add(ui.text(room.body, tr(SELF_BRIGHT_HINT), muted=True, size=9), top=6)

        rules = ui.Card(self.view, "RULES", "怎么算", fill=ui.YELLOW)
        for i, line in enumerate(RULES):
            rules.add(ui.text(rules.body, "· " + tr(line), size=9), top=0 if i == 0 else 6)

        self.view.row(room, rules)

    def _reason(self):
        if self.app.busy:
            return self.app._busy_hint()
        if self.app.state["running"]:
            return "请先关闭游戏再切换。"
        if self.app.state["running"] is None:
            return "正在读取游戏状态…"
        return ""

    def _blocked(self):
        reason = self._reason()
        if reason:
            self.app.say(reason, "warn")

    def apply(self):
        on = bool(self.eight.get())
        core = self.app.mod_on()
        opened_split = False
        if on and build.camera_enabled():
            mask, _enc, _pat, ratio = split_page.load_settings()
            if mask & 1 == 0 and self.app.ask(SPLIT_ASK):
                try:
                    split_page.save_settings(7, split_page.SPAWN_MULT, split_page.SPAWN_MULT, ratio)
                    opened_split = True
                    sp = next((p for p in self.app.pages if p.key == "split"), None)
                    if sp is not None:
                        sp.v_on.set(True)
                        sp.sync()
                except OSError as e:
                    self.app.say(T("分屏设置保存失败：{0}", e), "err")

        def action():
            build.set_eight_players(on)
            word = tr("已开启") if on else tr("已关闭")
            if not core:
                if opened_split:
                    return tr("8 人房间已开启、分屏已打开，打开核心时一起装。")
                return T("8 人房间{0}，打开核心时一起装。", word)
            try:
                build.install()
            except Exception:
                build.set_eight_players(not on)
                raise
            if opened_split:
                return tr("8 人房间已开启、分屏已打开，下次开游戏生效。")
            return T("8 人房间{0}，下次开游戏生效。", word)

        self.app.run(action)

    def apply_only(self):
        old = build.get_eight_only()
        if self._reason():
            self._blocked()
            self.only.set(old)
            return
        on = bool(self.only.get())
        core = self.app.mod_on() and build.get_eight_players()

        def action():
            build.set_eight_only(on)
            word = tr("已开启") if on else tr("已关闭")
            if not core:
                return T("只让 HellBox 玩家进：{0}，开 8 人房间、打开核心时一起装。", word)
            try:
                build.install()
            except Exception:
                build.set_eight_only(old)
                raise
            return T("只让 HellBox 玩家进：{0}，下次开游戏生效。", word)

        self.app.run(action)

    def apply_hud(self, *_):
        old = build.get_eight_hud()
        if self._reason():
            self._blocked()
            self.hud.set(old[0])
            self.compact.set(old[1])
            return
        layout, compact = self.hud.get(), bool(self.compact.get())
        core = self.app.mod_on() and build.get_eight_players()

        def action():
            build.set_eight_hud(layout, compact)
            name = tr(dict(HUD_OPTIONS)[layout]) + (tr(" + 省略显示") if compact else "")
            if not core:
                return T("状态栏改成「{0}」，开 8 人房间、打开核心时一起装。", name)
            try:
                build.install()
            except Exception:
                build.set_eight_hud(*old)
                raise
            return T("状态栏改成「{0}」，下次开游戏生效。", name)

        self.app.run(action)

    def sync(self):
        reason = self._reason()
        self.toggle.set_enabled(not reason)
        self.only_toggle.set_enabled(not reason)
        self.seg.set_enabled(not reason)
        self.compact_toggle.set_enabled(not reason)
        if not self.app.busy:
            on = build.get_eight_players()
            if self.eight.get() != on:
                self.eight.set(on)
            only = build.get_eight_only()
            if bool(self.only.get()) != only:
                self.only.set(only)
            layout, compact = build.get_eight_hud()
            if self.hud.get() != layout:
                self.hud.set(layout)
            if bool(self.compact.get()) != compact:
                self.compact.set(compact)
        self.hud_hint.config(text=tr(HUD_HINTS.get(self.hud.get(), "")))
        if self.app.state["running"] is None or self.app.state["script"] is None:
            text = "正在读取游戏状态…"
        elif self.app.state["running"]:
            text = "游戏运行中：现在的设置在这次游戏里有效，要切换请先关闭游戏。"
        elif not self.app.mod_on():
            text = "核心没开：开关会记住，打开核心时一起装。"
        else:
            text = "切换后会马上重装 MOD，下次开游戏生效。关闭 = 和原版一样最多 4 人。"
        self.hint.config(text=tr(text))
