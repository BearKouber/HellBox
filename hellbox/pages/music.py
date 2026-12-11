"""
音乐页：
1. 独存音乐（HellBox/music/solo/）：任务中场上仅剩 1 名潜兵存活时自动播放，默认自带《雨爱》，
   可自行替换或添加多首，支持勾选参与列表、指定默认曲目，以及只播默认 / 顺序轮换 / 随机播放。
2. 车载音乐（HellBox/music/car/）：驾驶机动车（运兵车 APC / 浩劫 HAV / 堡垒坦克 / 铁锤摩托车，
   可选含机甲 / 副驾）时播放，默认为空，可自行添加音频、勾选列表、指定默认曲目并选择随机 / 轮换 / 只播默认。
"""
import os
import sys

from PySide6.QtCore import Qt, QTimer
from PySide6.QtWidgets import QFileDialog, QWidget

import music_engine
import ui
from pages.base import Page

try:
    from i18n import T, tr
except ImportError:
    def tr(s):
        return s

    def T(template, *args, **kw):
        return template.format(*args, **kw)


VC = Qt.AlignmentFlag.AlignVCenter

PRIORITY_OPTIONS = [("car", "车载优先"), ("solo", "独存优先")]
SOLO_WHO_OPTIONS = [("self", "仅自己"), ("any", "任何人"), ("other", "仅队友")]
SOLO_MODE_OPTIONS = [("default", "只播默认"), ("sequence", "顺序轮换"), ("shuffle", "随机播放")]
CAR_MODE_OPTIONS = [("shuffle", "随机播放"), ("sequence", "顺序轮换"), ("default", "只播默认")]
VEHICLE_ZH = {
    "apc": "运兵车 APC",
    "hav": "浩劫 HAV",
    "tank": "堡垒坦克",
    "bike": "铁锤摩托车",
    "exo": "机甲 EXO",
}


class MusicPage(Page):
    key = "music"
    tab = "音乐"
    when = "立即生效"
    when_note = "纯本地播放 · 需保持 HellBox 开启"
    needs_core = True

    def build(self):
        self.ctrl = music_engine.controller()
        self.ctrl.sync_all(save_if_changed=True)
        cfg = self.ctrl.get_config()
        self._syncing = False
        self._rendered_sig = {"solo": None, "car": None}
        self._last_shown_err = ""

        # ---------------- 卡片 1：音乐总控 & 实时状态 ----------------
        ctrl_card = ui.Card(self.view, "MUSIC", "音乐总控", fill=ui.MINT)
        self.status_sq = ui.Square(None, ui.DISABLED, 10)
        self.status_lab = ui.ElideLabel("待机（未在任务中）", font=ui.f_zh(10, True), fg=ui.MUTED)
        self.btn_stop = ui.Button(None, "停止播放", self._stop_play, padx=10, pady=3, font=ui.f_zh(9, True))
        status_bar, sbl = ui.hbox(spacing=8)
        sbl.addWidget(self.status_sq, 0, VC)
        sbl.addWidget(self.status_lab, 1, VC)
        sbl.addWidget(self.btn_stop, 0, VC)
        ctrl_card.add(status_bar, top=2)

        self.var_enabled = ui.Var(cfg["enabled"])
        self.tog_enabled = ui.Toggle(None, self.var_enabled, command=self._save_toggles)
        ctrl_card.row(
            "启用游戏音乐",
            self.tog_enabled,
            sub="只在本机播放，不影响联机同步；曲库位于 HellBox/music/",
            help="总开关。关闭后，独存音乐与车载音乐都会暂停响应游戏状态。",
        )

        self.var_master_vol = ui.Var(cfg["master_volume"])
        self.lab_master_vol = ui.Label(f"{cfg['master_volume']}%", font=ui.f_mono(10, True))
        self.lab_master_vol.setFixedWidth(44)
        self.sld_master_vol = ui.Slider(
            None,
            self.var_master_vol,
            0,
            100,
            command=self._on_volume_change,
            width=210,
            fill=ui.MINT,
        )
        ctrl_card.row(
            "总音量",
            self.sld_master_vol,
            8,
            self.lab_master_vol,
            help="控制所有 HellBox 音乐的全局输出音量，拖动实时生效。",
        )

        self.var_priority = ui.Var(cfg["priority"])
        self.seg_priority = ui.Segmented(
            None,
            PRIORITY_OPTIONS,
            self.var_priority,
            command=lambda _v: self._save_toggles(),
            color=ui.MINT,
        )
        ctrl_card.row(
            "同时触发时优先",
            self.seg_priority,
            sub="多人仅剩最后 1 人且正在开车时选哪个",
            help="当多人对局场上只剩最后 1 名存活潜兵、同时你又坐在机动车驾驶位时，决定优先播放车载音乐还是独存音乐。",
        )
        self.view.row(ctrl_card)

        # ---------------- 卡片 2：独存音乐（HellBox/music/solo/） ----------------
        solo_card = ui.Card(
            self.view,
            "LAST MAN",
            "独存音乐 · 多人仅剩 1 人",
            fill=ui.SKY,
            note="目录：music/solo",
        )
        self.var_solo_on = ui.Var(cfg["solo_enabled"])
        self.tog_solo_on = ui.Toggle(None, self.var_solo_on, command=self._save_toggles)
        solo_card.row(
            "启用独存音乐",
            self.tog_solo_on,
            sub="多人局有队友阵亡、仅剩最后 1 人 3 秒且未有效增援时播放（默认仅自己）",
            help="仅在多人对局生效（单人任务、队友退房/选装备、已有人撤离登机或任务结束均不触发）：队友阵亡且场上仅剩最后 1 名存活潜兵满 3 秒、且 3 秒内未在有效地面激活增援球时在本机播放；队友复活落地、登机或任务结束后平滑淡出 2 秒。",
        )

        self.var_solo_who = ui.Var(cfg["solo_who"])
        self.seg_solo_who = ui.Segmented(
            None,
            SOLO_WHO_OPTIONS,
            self.var_solo_who,
            command=lambda _v: self._save_toggles(),
            color=ui.SKY,
        )
        solo_card.row(
            "触发对象",
            self.seg_solo_who,
            sub="选择最后 1 名存活者是谁时才响",
            help="任何人：场上最后 1 名存活潜兵是自己或队友都响；仅自己：只有你自己作为最后 1 人存活时才响；仅队友：只有队友是最后 1 人、自己阵亡观战时才响。",
        )

        self.var_solo_mode = ui.Var(cfg["solo_mode"])
        self.seg_solo_mode = ui.Segmented(
            None,
            SOLO_MODE_OPTIONS,
            self.var_solo_mode,
            command=lambda _v: self._save_toggles(),
            color=ui.SKY,
        )
        solo_card.row(
            "播放方式",
            self.seg_solo_mode,
            sub="只播默认曲目，或在已勾选曲目中轮换 / 随机",
            help="只播默认：始终只播放标为「默认」的那一首；顺序轮换：在已勾选曲目间依次轮换；随机播放：在已勾选曲目间随机挑选。",
        )

        self.var_solo_loop = ui.Var(cfg["solo_loop"])
        self.tog_solo_loop = ui.Toggle(None, self.var_solo_loop, command=self._save_toggles)
        solo_card.row(
            "循环播放",
            self.tog_solo_loop,
            sub="只要仍处于多人仅剩 1 人状态就持续循环或续播下一首",
            help="开启后曲目播完会自动循环（或按模式切下一首）；关闭则每次触发只播完一首。",
        )

        # 独存曲库操作栏
        sbar, sbl2 = ui.hbox(spacing=8)
        self.solo_count_lab = ui.Label("", font=ui.f_zh(10, True))
        self.btn_solo_import = ui.Button(None, "导入音乐", lambda: self._import_tracks("solo"), kind="primary", padx=10, pady=4, font=ui.f_zh(9, True))
        self.btn_solo_replace = ui.Button(None, "替换默认", self._replace_solo_default, padx=10, pady=4, font=ui.f_zh(9, True))
        self.btn_solo_next = ui.Button(None, "切下一首", lambda: self._next_track("solo"), padx=10, pady=4, font=ui.f_zh(9, True))
        self.btn_solo_scan = ui.Button(None, "扫描目录", lambda: self._scan_dir("solo"), padx=10, pady=4, font=ui.f_zh(9, True))
        self.btn_solo_open = ui.Button(None, "打开目录", lambda: self._open_dir("solo"), padx=10, pady=4, font=ui.f_zh(9, True))
        sbl2.addWidget(self.solo_count_lab, 0, VC)
        sbl2.addStretch(1)
        sbl2.addWidget(self.btn_solo_import, 0, VC)
        sbl2.addWidget(self.btn_solo_replace, 0, VC)
        sbl2.addWidget(self.btn_solo_next, 0, VC)
        sbl2.addWidget(self.btn_solo_scan, 0, VC)
        sbl2.addWidget(self.btn_solo_open, 0, VC)
        solo_card.add(sbar, top=12)

        self.solo_list_box = ui.Box(None, fill=ui.INSET, border=2, shadow=0, pad=(10, 8, 10, 8), vertical=True)
        solo_card.add(self.solo_list_box, top=8)
        self.view.row(solo_card)

        # ---------------- 卡片 3：车载音乐（HellBox/music/car/） ----------------
        car_card = ui.Card(
            self.view,
            "CAR RADIO",
            "车载音乐",
            fill=ui.YELLOW,
            note="目录：music/car · 默认为空",
        )
        self.var_car_on = ui.Var(cfg["car_enabled"])
        self.tog_car_on = ui.Toggle(None, self.var_car_on, command=self._save_toggles)
        car_card.row(
            "启用车载音乐",
            self.tog_car_on,
            sub="驾驶运兵车 / 浩劫 / 堡垒坦克 / 摩托车时播放，下车暂停、上车续播",
            help="坐在机动车驾驶位时自动播放下方曲库；下车后记住进度暂停，同一局内再次上车会接着播放。",
        )

        self.var_car_mode = ui.Var(cfg["car_mode"])
        self.seg_car_mode = ui.Segmented(
            None,
            CAR_MODE_OPTIONS,
            self.var_car_mode,
            command=lambda _v: self._save_toggles(),
            color=ui.YELLOW,
        )
        car_card.row(
            "播放方式",
            self.seg_car_mode,
            sub="在已勾选曲目中随机 / 顺序轮换，或只播默认曲目",
            help="随机播放：在下方已勾选的车载曲目中随机抽取；顺序轮换：按列表顺序播放已勾选曲目；只播默认：始终只播放标为「默认」的那一首。",
        )

        self.var_car_exo = ui.Var(cfg["car_include_exo"])
        self.tog_car_exo = ui.Toggle(None, self.var_car_exo, command=self._save_toggles)
        car_card.row(
            "驾驶机甲（EXO）时也播放",
            self.tog_car_exo,
            sub="默认仅限轮式/履带机动车",
            help="关闭时仅运兵车 APC、浩劫 HAV、堡垒坦克、铁锤摩托车触发；开启后驾驶 EXO-44/48/51 机甲也会播放车载音乐。",
        )

        self.var_car_pass = ui.Var(cfg["car_passenger"])
        self.tog_car_pass = ui.Toggle(None, self.var_car_pass, command=self._save_toggles)
        car_card.row(
            "副驾 / 炮手位也播放",
            self.tog_car_pass,
            sub="默认仅驾驶位触发",
            help="关闭时只有坐在驾驶位才播车载音乐；开启后坐在机动车的炮手位或乘客位也会播放。",
        )

        # 车载曲库操作栏
        bar, bl = ui.hbox(spacing=8)
        self.car_count_lab = ui.Label("", font=ui.f_zh(10, True))
        self.btn_car_import = ui.Button(None, "导入音乐", lambda: self._import_tracks("car"), kind="accent", padx=12, pady=4, font=ui.f_zh(9, True))
        self.btn_car_next = ui.Button(None, "切下一首", lambda: self._next_track("car"), padx=10, pady=4, font=ui.f_zh(9, True))
        self.btn_car_scan = ui.Button(None, "扫描目录", lambda: self._scan_dir("car"), padx=10, pady=4, font=ui.f_zh(9, True))
        self.btn_car_open = ui.Button(None, "打开目录", lambda: self._open_dir("car"), padx=10, pady=4, font=ui.f_zh(9, True))
        self.btn_car_clear = ui.Button(None, "清空列表", lambda: self._clear_tracks("car"), padx=10, pady=4, font=ui.f_zh(9, True))
        bl.addWidget(self.car_count_lab, 0, VC)
        bl.addStretch(1)
        bl.addWidget(self.btn_car_import, 0, VC)
        bl.addWidget(self.btn_car_next, 0, VC)
        bl.addWidget(self.btn_car_scan, 0, VC)
        bl.addWidget(self.btn_car_open, 0, VC)
        bl.addWidget(self.btn_car_clear, 0, VC)
        car_card.add(bar, top=12)

        self.car_list_box = ui.Box(None, fill=ui.INSET, border=2, shadow=0, pad=(10, 8, 10, 8), vertical=True)
        car_card.add(self.car_list_box, top=8)
        self.view.row(car_card)

        self._refresh_all()

        self._poll_timer = None
        if "--check-ui" not in sys.argv:
            self._poll_timer = QTimer(self.view)
            self._poll_timer.setInterval(500)
            self._poll_timer.timeout.connect(self._refresh_live)
            self._poll_timer.start()

    # ------------------------------------------------------------ 配置读写与联动

    def _sync_music_flag(self):
        """总开关变了：重写 hop.txt 的 music= 键（游戏每秒读），关着时游戏不再写 music-state.txt。"""
        try:
            import build  # 晚导入：mod/ 由 paths.setup() 加进 sys.path
            build.write_live_options()
        except Exception:
            pass

    def _save_toggles(self):
        if self._syncing:
            return
        was_enabled = bool(self.ctrl.get_config().get("enabled", True))
        self.ctrl.update_config(
            enabled=bool(self.var_enabled.get()),
            priority=str(self.var_priority.get() or "car"),
            solo_enabled=bool(self.var_solo_on.get()),
            solo_who=str(self.var_solo_who.get() or "self"),
            solo_mode=str(self.var_solo_mode.get() or "default"),
            solo_loop=bool(self.var_solo_loop.get()),
            car_enabled=bool(self.var_car_on.get()),
            car_mode=str(self.var_car_mode.get() or "shuffle"),
            car_include_exo=bool(self.var_car_exo.get()),
            car_passenger=bool(self.var_car_pass.get()),
        )
        if bool(self.var_enabled.get()) != was_enabled:
            self._sync_music_flag()
        self._rendered_sig["solo"] = None
        self._rendered_sig["car"] = None
        self._refresh_live()

    def _on_volume_change(self, final=False):
        if self._syncing:
            return
        mv = int(self.var_master_vol.get())
        self.lab_master_vol.setText(f"{mv}%")
        self.ctrl.set_master_volume(mv, save=bool(final))

    # ------------------------------------------------------------ 曲库操作（独存 & 车载共用）

    def _import_tracks(self, ch):
        title = tr("导入独存音乐（可多选）") if ch == "solo" else tr("导入车载音乐（可多选）")
        chosen, _flt = QFileDialog.getOpenFileNames(
            self.view,
            title,
            "",
            tr(music_engine.AUDIO_FILTER),
        )
        if not chosen:
            return
        try:
            added = self.ctrl.import_tracks(ch, chosen)
            if added:
                msg = T("已导入 {0} 首独存音乐", len(added)) if ch == "solo" else T("已导入 {0} 首车载音乐", len(added))
                self.app.say(msg, "ok")
            else:
                self.app.say("所选文件已在播放列表中或格式不支持", "warn")
        except Exception as e:
            self.app.say(T("导入音频失败：{0}", e), "err")
        self._refresh_all()

    def _replace_solo_default(self):
        chosen, _flt = QFileDialog.getOpenFileName(
            self.view,
            tr("选择替换的默认独存音乐"),
            "",
            tr(music_engine.AUDIO_FILTER),
        )
        if not chosen:
            return
        try:
            dst = self.ctrl.replace_default_track("solo", chosen)
            self.app.say(T("已将默认独存音乐设为：{0}", music_engine.display_name(dst)), "ok")
        except Exception as e:
            self.app.say(T("导入音频失败：{0}", e), "err")
        self._refresh_all()

    def _scan_dir(self, ch):
        try:
            n = self.ctrl.sync_channel(ch, save_if_changed=True)
            if ch == "solo":
                msg = T("从独存音乐目录同步了 {0} 首新曲目", n) if n > 0 else "独存音乐目录已同步，没有新增曲目"
            else:
                msg = T("从车载音乐目录同步了 {0} 首新曲目", n) if n > 0 else "车载音乐目录已同步，没有新增曲目"
            self.app.say(msg, "ok")
        except Exception as e:
            self.app.say(T("扫描目录失败：{0}", e), "err")
        self._refresh_all()

    def _open_dir(self, ch):
        try:
            folder = music_engine.channel_dir(ch)
            os.makedirs(folder, exist_ok=True)
            os.startfile(folder)
        except OSError as e:
            self.app.say(T("打开目录失败：{0}", e), "err")

    def _clear_tracks(self, ch):
        cfg = self.ctrl.get_config()
        if not cfg.get(f"{ch}_tracks"):
            return
        prompt = "确定清空全部独存音乐吗？" if ch == "solo" else "确定清空全部已导入的车载音乐吗？"
        if not self.app.ask(prompt):
            return
        self.ctrl.clear_tracks(ch)
        self.app.say("已清空独存音乐列表" if ch == "solo" else "已清空车载音乐列表", "ok")
        self._refresh_all()

    def _next_track(self, ch):
        pool = self.ctrl.active_pool(ch)
        if not pool:
            self.app.say("当前没有可播放的已选曲目", "warn")
            return
        self.ctrl.next_track(ch)
        self._refresh_live()

    def _stop_play(self):
        self.ctrl.stop_playback()
        self._refresh_live()

    def _preview_track(self, ch, path):
        self._last_shown_err = ""
        st = self.ctrl.get_status()
        if st["mode"] == "preview" and music_engine._norm(st["track_path"]) == music_engine._norm(path):
            self.ctrl.stop_playback()
        else:
            self.ctrl.preview(path, channel=ch)
        self._refresh_live()

    def _toggle_track(self, ch, path, var):
        self.ctrl.set_track_enabled(ch, path, bool(var.get()))
        self._rendered_sig[ch] = None
        self._refresh_live()

    def _set_default(self, ch, path):
        if self.ctrl.set_default_track(ch, path):
            self.app.say(T("已设为默认曲目：{0}", music_engine.display_name(path)), "ok")
            self._rendered_sig[ch] = None
            self._refresh_live()

    def _move_track(self, ch, idx, delta):
        self.ctrl.move_track(ch, idx, delta)
        self._rendered_sig[ch] = None
        self._refresh_live()

    def _remove_track(self, ch, idx):
        self.ctrl.remove_track(ch, idx)
        self._rendered_sig[ch] = None
        self._refresh_live()

    # ------------------------------------------------------------ 视图刷新

    def _rebuild_channel_list(self, ch, cfg, playing_path):
        box = self.solo_list_box if ch == "solo" else self.car_list_box
        count_lab = self.solo_count_lab if ch == "solo" else self.car_count_lab
        btn_next = self.btn_solo_next if ch == "solo" else self.btn_car_next
        accent = ui.SKY if ch == "solo" else ui.YELLOW

        lay = box.lay
        while lay.count():
            item = lay.takeAt(0)
            w = item.widget()
            if w is not None:
                w.deleteLater()

        tracks = list(cfg.get(f"{ch}_tracks") or [])
        disabled = {music_engine._norm(p) for p in (cfg.get(f"{ch}_disabled") or [])}
        default_path = self.ctrl.effective_default_track(ch, cfg)
        default_norm = music_engine._norm(default_path) if default_path else ""
        selected_cnt = sum(1 for p in tracks if music_engine.is_audio_file(p) and music_engine._norm(p) not in disabled)

        if ch == "solo":
            count_lab.setText(T("独存曲库（已选 {0}/{1} 首）", selected_cnt, len(tracks)))
        else:
            count_lab.setText(T("车载曲库（已选 {0}/{1} 首）", selected_cnt, len(tracks)))
            self.btn_car_clear.set_enabled(bool(tracks))
        btn_next.set_enabled(len(self.ctrl.active_pool(ch, cfg)) > 0)

        if not tracks:
            empty_text = (
                "独存音乐目录（music/solo）暂无音频。点击「导入音乐」或「打开目录」拖入音频后自动同步。"
                if ch == "solo"
                else "车载音乐默认为空。点击「导入音乐」添加本地音频，或点击「打开目录」将音频放入 music/car 后自动同步。"
            )
            empty = ui.Label(empty_text, font=ui.f_zh(9), fg=ui.MUTED, wrap=True)
            lay.addWidget(empty)
            return

        norm_play = music_engine._norm(playing_path) if playing_path else ""
        for idx, path in enumerate(tracks):
            if idx > 0:
                sep = QWidget()
                sep.setFixedHeight(1)
                ui.filled(sep, ui.DISABLED)
                lay.addWidget(sep)
            row, rl = ui.hbox(spacing=6, margins=(2, 5, 2, 5))
            pnorm = music_engine._norm(path)
            is_playing = bool(norm_play and pnorm == norm_play)
            is_default = bool(default_norm and pnorm == default_norm)
            is_checked = pnorm not in disabled
            missing = not music_engine.is_audio_file(path)

            cb_var = ui.Var(is_checked)
            cb = ui.CheckBox(
                row,
                "",
                cb_var,
                command=lambda c=ch, p=path, v=cb_var: self._toggle_track(c, p, v),
            )
            cb.setToolTip(tr("勾选后参与随机 / 顺序轮换播放列表"))
            cb.set_enabled(not missing)

            idx_text = "▶" if is_playing else f"{idx + 1:02d}"
            idx_lab = ui.Label(idx_text, font=ui.f_mono(10, True), fg=ui.GOOD if is_playing else ui.MUTED)
            idx_lab.setFixedWidth(22)

            ext = os.path.splitext(path)[1].lstrip(".").upper() or "AUDIO"
            name_str = music_engine.display_name(path)
            if missing:
                name_str = T("{0}（文件已丢失）", name_str)
            name_fg = ui.BAD if missing else (ui.GOOD if is_playing else (ui.INK if is_checked or is_default else ui.MUTED))
            name_lab = ui.ElideLabel(name_str, font=ui.f_zh(10, is_playing or is_default), fg=name_fg)

            ext_tag = ui.Tag(row, ext, fill=ui.MINT if is_playing else ui.CARD, font=ui.f_pixel(7, False))

            rl.addWidget(cb, 0, VC)
            rl.addWidget(idx_lab, 0, VC)
            rl.addWidget(name_lab, 1, VC)
            if is_default:
                def_tag = ui.Tag(row, "默认", fill=accent, font=ui.f_zh(8, True))
                rl.addWidget(def_tag, 0, VC)
            rl.addWidget(ext_tag, 0, VC)

            if not is_default and not missing:
                btn_def = ui.Button(
                    None,
                    "设为默认",
                    lambda c=ch, p=path: self._set_default(c, p),
                    padx=7,
                    pady=2,
                    font=ui.f_zh(8, True),
                )
                rl.addWidget(btn_def, 0, VC)

            btn_play = ui.Button(
                None,
                "停止" if is_playing else "试听",
                lambda c=ch, p=path: self._preview_track(c, p),
                padx=8,
                pady=2,
                font=ui.f_zh(8, True),
            )
            btn_play.set_enabled(not missing)
            btn_up = ui.Button(None, "↑", lambda c=ch, i=idx: self._move_track(c, i, -1), padx=6, pady=2, font=ui.f_mono(9, True))
            btn_up.set_enabled(idx > 0)
            btn_dn = ui.Button(None, "↓", lambda c=ch, i=idx: self._move_track(c, i, 1), padx=6, pady=2, font=ui.f_mono(9, True))
            btn_dn.set_enabled(idx < len(tracks) - 1)
            tip_del = "移出独存曲库" if ch == "solo" else "移出车载曲库"
            btn_del = ui.TrashButton(None, lambda c=ch, i=idx: self._remove_track(c, i), size=24, tip=tip_del)

            rl.addWidget(btn_play, 0, VC)
            rl.addWidget(btn_up, 0, VC)
            rl.addWidget(btn_dn, 0, VC)
            rl.addWidget(btn_del, 0, VC)
            lay.addWidget(row)

    def _refresh_live(self):
        if self.app.current is not self and "--check-ui" not in sys.argv:
            return
        st = self.ctrl.get_status()
        cfg = self.ctrl.get_config()

        mode = st["mode"]
        err_msg = st["last_error"] or ""
        if err_msg:
            self.status_sq.set_color(ui.SALMON)
            self.status_lab.config(text=T("播放异常：{0}", err_msg), fg=ui.BAD)
            if err_msg != self._last_shown_err:
                self._last_shown_err = err_msg
                self.app.say(err_msg, "err")
        elif mode == "preview":
            self._last_shown_err = ""
            self.status_sq.set_color(ui.SKY)
            self.status_lab.config(text=T("试听中：{0}", st["track_name"]), fg=ui.INK)
        elif mode == "solo":
            self.status_sq.set_color(ui.SKY)
            self.status_lab.config(text=T("正在播放独存音乐：{0}", st["track_name"]), fg=ui.GOOD)
        elif mode == "car":
            if st["paused"]:
                self.status_sq.set_color(ui.YELLOW)
                self.status_lab.config(text=T("车载音乐已暂停（上车继续）：{0}", st["track_name"]), fg=ui.WARN)
            else:
                veh = VEHICLE_ZH.get(st["vehicle"], st["vehicle"])
                self.status_sq.set_color(ui.MINT)
                self.status_lab.config(text=T("车载电台播放中（{0}）：{1}", veh, st["track_name"]), fg=ui.GOOD)
        elif not cfg["enabled"]:
            # 总开关关着时游戏不再写 music-state.txt（hop.txt music=0），状态文件会过期，直接显示关闭
            self.status_sq.set_color(ui.DISABLED)
            self.status_lab.config(text="音乐总开关已关闭", fg=ui.MUTED)
        elif st["in_game"] and st["game_fresh"]:
            self.status_sq.set_color(ui.MINT)
            self.status_lab.config(
                text=T("任务中（存活 {0}/{1}）· 等待触发条件", st["alive"], st["total"]),
                fg=ui.INK,
            )
        else:
            self.status_sq.set_color(ui.DISABLED)
            self.status_lab.config(text="待机（未在任务中）", fg=ui.MUTED)

        self.btn_stop.set_enabled(mode != "idle")

        for ch in ("solo", "car"):
            is_ch_playing = (
                (mode == ch and not st["paused"])
                or (mode == "preview" and st.get("preview_channel") == ch)
            )
            playing_path = st["track_path"] if is_ch_playing else ""
            sig = (
                tuple(cfg.get(f"{ch}_tracks") or ()),
                tuple(cfg.get(f"{ch}_disabled") or ()),
                cfg.get(f"{ch}_default") or "",
                cfg.get(f"{ch}_mode") or "",
                playing_path,
            )
            if sig != self._rendered_sig[ch]:
                self._rendered_sig[ch] = sig
                self._rebuild_channel_list(ch, cfg, playing_path)

    def _refresh_all(self):
        cfg = self.ctrl.get_config()
        self._syncing = True
        try:
            self.var_enabled.set(cfg["enabled"])
            self.var_master_vol.set(cfg["master_volume"])
            self.lab_master_vol.setText(f"{cfg['master_volume']}%")
            self.var_priority.set(cfg["priority"])
            self.var_solo_on.set(cfg["solo_enabled"])
            self.var_solo_who.set(cfg["solo_who"])
            self.var_solo_mode.set(cfg["solo_mode"])
            self.var_solo_loop.set(cfg["solo_loop"])
            self.var_car_on.set(cfg["car_enabled"])
            self.var_car_mode.set(cfg["car_mode"])
            self.var_car_exo.set(cfg["car_include_exo"])
            self.var_car_pass.set(cfg["car_passenger"])
        finally:
            self._syncing = False
        self._rendered_sig["solo"] = None
        self._rendered_sig["car"] = None
        self._refresh_live()

    def on_show(self):
        self.ctrl.sync_all(save_if_changed=True)
        self._refresh_all()

    def sync(self):
        self.sync_core()
        self.ctrl.sync_all(save_if_changed=True)
        self._refresh_all()
