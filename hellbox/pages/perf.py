"""
性能页：纯客户端画面性能优化（去晃动、去雾、去焦痕、去爆炸粒子、显卡渲染减负等）。
全部热生效、不影响战斗判定与平衡、联机房主与客机均有效；游戏自带画质设置里能关的项（景深、FXAA、常规阴影）不重复列出。
"""
import build
import hellbox_perf as perf
import ui
from pages.base import Page


def _apply(app, changes, msg_on=None, msg_off=None, want=None):
    def action():
        perf.save(changes)
        build.write_live_options()
        if want is not None:
            if build.game_running():
                return msg_on if want else msg_off
            if build.status() in ("on", "old"):
                return "已全部打开，下次进游戏生效。" if want else "已全部关闭，下次进游戏生效。"
            return "已保存，打开「核心」开关时一起装。"
        if build.game_running():
            return "已生效（游戏内立即按新设置运行）。"
        if build.status() in ("on", "old"):
            return "已保存，下次进游戏生效。"
        return "已保存，打开「核心」开关时一起装。"

    app.run(action)


class PerfPage(Page):
    key = "perf"
    tab = "性能"
    when = "立即生效 · 只影响你自己的画面"

    def build(self):
        self.vars = {}
        self.sub_toggles = {}

        VC = ui.Qt.AlignmentFlag.AlignVCenter
        self._master_inited = False
        self.master_on = ui.Var(False)
        self.master_toggle = ui.Toggle(None, self.master_on, command=self._toggle_all)
        self.head_lay.addWidget(ui.Label("总开关", font=ui.f_zh(10, True)), 0, VC)
        self.head_lay.addSpacing(4)
        self.head_lay.addWidget(
            ui.Help("一键开启或关闭本页所有开关（不锁定，开启后仍可单独关闭某项；可再次关闭/打开以全关或全开）。"),
            0,
            VC,
        )
        self.head_lay.addSpacing(8)
        self.head_lay.addWidget(self.master_toggle, 0, VC)

        self.off_card = ui.Box(None, fill=ui.SALMON, border=2, shadow=4, pad=(14, 10, 14, 10), vertical=False)
        self.off_card.lay.addWidget(ui.Label("「核心」未开启，本页功能不可用。", font=ui.f_zh(10, True)), 0, VC)
        self.off_card.lay.addStretch(1)
        self.off_card.lay.addWidget(
            ui.Button(None, "去「关于」打开", lambda: self.app.show_page("about"), font=ui.f_zh(9, True), padx=9, pady=2, shadow=2),
            0,
            VC,
        )
        self.off_row = self.view.row(self.off_card)

        # ---- 镜头与视野
        camera = ui.Card(self.view, "CAMERA", "镜头与视野", fill=ui.SKY)
        self._sub_row(
            camera,
            "no_shake",
            "去除镜头晃动",
            "消除爆炸、炮击、重武器开火、空投舱和重型敌人引起的屏幕抖动，减轻晕动并保持瞄准稳定（不影响手柄震动）。",
        )
        self._sub_row(
            camera,
            "no_fog",
            "去雾",
            "去掉远处的场景雾，看得更清楚，也略微减轻显卡负担。",
        )
        self._sub_row(
            camera,
            "no_weather_fx",
            "去镜头前的风雪雨沙",
            "关掉贴在镜头前的暴风雪、雨滴、沙漠风沙、火山火星和落叶，能明显减轻集显和老显卡压力，不影响雪地减速等玩法。",
        )
        self._sub_row(
            camera,
            "no_post_overlay",
            "去灰尘滤镜和暗角",
            "去掉画面上叠加的浮尘层和屏幕四周压暗效果，让画面更通透、略省显卡。",
        )
        self.view.row(camera)

        # ---- 战场特效与贴花
        effects = ui.Card(self.view, "EFFECTS", "战场特效与贴花", fill=ui.MINT)
        self._sub_row(
            effects,
            "no_scorches",
            "去焦痕和弹坑",
            "不再在地面留下空袭、炮击、手雷和炸药包的焦痕和弹坑，越打到后面越不容易掉帧。",
        )
        self._sub_row(
            effects,
            "no_decals",
            "去弹孔和脚印",
            "不再在地面和墙上留下子弹弹孔、弹片痕迹和脚印，减少后期画面卡顿。",
        )
        self._sub_row(
            effects,
            "no_explosion_fx",
            "去爆炸火球粒子",
            "去掉爆炸时的火球、尘土、雪花和水花碎片，爆炸伤害、冲击波、音效和空投预警完全保留。",
        )
        self._sub_row(
            effects,
            "no_hit_fx",
            "去命中火花和扬尘",
            "去掉子弹和激光打中时的火花碎石以及奔跑飞扑扬尘，保留虫子钻地预警、火焰和主弹道。",
        )
        self._sub_row(
            effects,
            "no_scatter",
            "去地上的小草碎石",
            "不显示地面装饰用的小草和小碎石，减轻画面绘制压力；关掉后马上恢复。",
        )
        self.view.row(effects)

        # ---- 显卡渲染减负
        render = ui.Card(self.view, "RENDER", "显卡渲染减负", fill=ui.SALMON)
        self._sub_row(
            render,
            "light_particles",
            "烟火不再发光投影",
            "关掉烟火粒子的光照和投影效果，大幅缓解满屏爆炸烟火时的掉帧，不会改动你的游戏配置文件。",
        )
        self._sub_row(
            render,
            "no_local_shadows",
            "爆炸和车灯不投影",
            "爆炸火光、火焰喷射器和车灯不再投射实时阴影（光照本身和太阳阴影保留），明显减轻团战显卡压力。",
        )
        self._sub_row(
            render,
            "no_tessellation",
            "地形不细分",
            "关掉地形和雪地的额外细节细分，降低老显卡和核显的画面压力，不影响地形碰撞。",
        )
        self._sub_row(
            render,
            "light_shading",
            "去云影和调色",
            "跳过全屏云层投影和画面后期调色，减少每帧显卡负担。",
        )
        render.add(
            ui.text(
                render.body,
                "提示：游戏自带「图形」设置中已可直接关闭景深、FXAA 抗锯齿和调低阴影质量，本页不再重复提供。",
                muted=True,
                size=9,
            ),
            top=8,
        )
        self.view.row(render)

    def _sub_row(self, card, key, title, help_text):
        var = ui.Var(perf.load()[key])
        t = ui.Toggle(None, var, command=lambda k=key, v=var: _apply(self.app, {k: bool(v.get())}))
        self.vars[key] = var
        self.sub_toggles[key] = t
        card.row(title, t, help=help_text)

    def _toggle_all(self):
        want = bool(self.master_on.get())
        changes = {k: want for k in perf.SUB_KEYS}
        _apply(
            self.app,
            changes,
            msg_on="已全部打开（游戏内立即生效）。",
            msg_off="已全部关闭（游戏内立即生效）。",
            want=want,
        )

    def sync(self):
        on = self.app.mod_on()
        live = on and not self.app.busy
        self.off_row.setVisible(self.app.state["script"] is not None and not on)
        self.master_toggle.set_enabled(live)
        if self.app.busy:
            return
        cfg = perf.load()
        states = []
        for key, var in self.vars.items():
            val = bool(cfg[key])
            if var.get() != val:
                var.set(val)
            self.sub_toggles[key].set_enabled(live)
            states.append(val)
        if states:
            if not self._master_inited:
                self._master_inited = True
                self.master_on.set(all(states))
            elif all(states):
                if not self.master_on.get():
                    self.master_on.set(True)
            elif not any(states):
                if self.master_on.get():
                    self.master_on.set(False)
