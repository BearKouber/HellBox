#!/usr/bin/env python3
"""离屏渲染 HellBox 战绩页（模拟 6 人局）与 4 人模式拦截回放弹窗截图。

安全措施（严格遵守任务硬规矩）：
- 强制 QT_QPA_PLATFORM=offscreen，不弹桌面窗口
- 传入 --check-ui，避免启动期写 AppData、拉管理员或自动更新
- 在创建 App 之前把 App.run 替换成空函数，确保绝不往游戏目录安装 MOD
- 所有战绩、录像索引与游戏状态全部用内存假数据 + 指定的 sim_6p.nrec，不碰真实 AppData / LocalAppData / 游戏目录

用法：
  python tools/mp8_ui_screenshot.py <sim_6p.nrec> <out_dir>
"""

from __future__ import annotations

import os
import sys
from pathlib import Path

os.environ["QT_QPA_PLATFORM"] = "offscreen"

ROOT = Path(__file__).resolve().parent.parent
HELLBOX_DIR = ROOT / "hellbox"
MOD_DIR = ROOT / "mod"
for d in (str(HELLBOX_DIR), str(MOD_DIR)):
    if d not in sys.path:
        sys.path.insert(0, d)

if "--check-ui" not in sys.argv:
    sys.argv.append("--check-ui")


def main() -> int:
    args = [a for a in sys.argv[1:] if a != "--check-ui"]
    if len(args) != 2:
        print("Usage: python tools/mp8_ui_screenshot.py <sim_6p.nrec> <out_dir>", file=sys.stderr)
        return 2
    sim6_path = Path(args[0]).resolve()
    out_dir = Path(args[1]).resolve()
    out_dir.mkdir(parents=True, exist_ok=True)
    assert sim6_path.is_file(), f"Missing sim_6p.nrec: {sim6_path}"

    from PySide6.QtCore import Qt
    from PySide6.QtGui import QColor, QFontDatabase, QPainter
    from PySide6.QtWidgets import QApplication

    import alive
    import build
    import loadout_data
    import logbook
    import netrec_index
    import paths
    import ui
    import app as hb_app
    from pages import results as results_mod

    # 安全底线：禁止任何 MOD 安装、后台线程写磁盘/抢 stdout、心跳文件或 AppData 日志写入
    logbook.write = lambda *a, **kw: None
    alive.start = lambda *a, **kw: None
    alive.stop = lambda *a, **kw: None
    hb_app.App.run = lambda *a, **kw: None
    hb_app.App.bg = lambda *a, **kw: None
    hb_app.App.refresh_status = lambda self: None
    hb_app.App._poll_game = lambda self: None
    hb_app.load_dev = lambda: True
    hb_app.load_kon = lambda: False

    # 模拟 4 人模式（8 人房间关闭、核心已装好、游戏未运行）
    build.get_eight_players = lambda: False
    build.status = lambda: "on"
    build.game_running = lambda: False

    meta6 = netrec_index.read_nrec_meta(sim6_path)
    assert meta6 is not None, "Failed to parse sim_6p.nrec"
    assert meta6.required_slots == 6, f"Expected required_slots=6, got {meta6.required_slots}"

    # 预提取录像装备，离线验证 6 人装备都能对上
    rec_lo = loadout_data.extract_nrec_loadout(sim6_path)
    assert rec_lo and len(rec_lo.get("players", [])) == 6, f"Expected 6 players in loadout, got {rec_lo}"

    # 构造与 sim_6p.nrec 精确匹配的 6 人战绩行
    row6 = {
        "epoch": int(meta6.end_time) + 5,
        "seed": meta6.mission_seed,
        "race": 1,         # 生化人
        "difficulty": 12,
        "mode": 0,         # 普通任务
        "won": 1,
        "extracted": 1,
        "stars": 3,
        "seconds": int(round(meta6.duration_sec)),
        "done": 4,
        "total": 4,
        "kills": 312,
        "deaths": 5,
        "samples": 14,
        "teamkills": 1,
        "players": 6,
        "list": [
            {"name": "07", "kills": 78, "deaths": 0, "teamkills": 0, "shots": 420, "hits": 298, "samples": 4, "extracted": 1, "me": 1},
            {"name": "HalfSugar", "kills": 54, "deaths": 1, "teamkills": 0, "shots": 350, "hits": 221, "samples": 3, "extracted": 1, "me": 0},
            {"name": "明雨前茶(playing arknights)", "kills": 62, "deaths": 1, "teamkills": 0, "shots": 510, "hits": 340, "samples": 2, "extracted": 1, "me": 0},
            {"name": "Six", "kills": 45, "deaths": 1, "teamkills": 1, "shots": 290, "hits": 182, "samples": 2, "extracted": 1, "me": 0},
            {"name": "E. Eriksson", "kills": 41, "deaths": 1, "teamkills": 0, "shots": 315, "hits": 209, "samples": 2, "extracted": 1, "me": 0},
            {"name": "F. Moreau(测试六号潜兵)", "kills": 32, "deaths": 1, "teamkills": 0, "shots": 260, "hits": 164, "samples": 1, "extracted": 1, "me": 0},
        ],
    }

    # 隔离 ResultsPage，防止后台线程去读真实 results.json / AppData
    results_mod.ResultsPage._load_all = lambda self: ({"sim6": row6}, [meta6])
    results_mod.ResultsPage._tick = lambda self: None

    # 拦截 write_netplay_trigger / launch_game，保证即使出错也不写 AppData 也不开游戏
    trigger_called = []
    netrec_index.write_netplay_trigger = lambda *a, **kw: trigger_called.append((a, kw))
    netrec_index.launch_game = lambda *a, **kw: trigger_called.append(("launch", a, kw))

    qapp = QApplication([sys.argv[0]])
    ui.load_fonts(paths.FONTS)
    # Qt offscreen 插件默认不扫描 Windows 系统字体目录，主动注册系统中文字体防止中文显示成方块
    win_fonts = Path(os.environ.get("WINDIR", r"C:\Windows")) / "Fonts"
    zh_family = None
    for fname in ("msyh.ttc", "msyhbd.ttc", "simhei.ttf", "simsun.ttc"):
        fpath = win_fonts / fname
        if fpath.is_file():
            fid = QFontDatabase.addApplicationFont(str(fpath))
            if fid >= 0 and zh_family is None:
                fams = QFontDatabase.applicationFontFamilies(fid)
                if fams:
                    zh_family = "Microsoft YaHei UI" if "Microsoft YaHei UI" in fams else fams[0]
    for fname in ("consola.ttf", "consolab.ttf"):
        fpath = win_fonts / fname
        if fpath.is_file():
            QFontDatabase.addApplicationFont(str(fpath))
    if zh_family:
        ui.ZH = zh_family
        ui._FONTS.clear()
    qapp.setFont(ui.f_zh(10))
    qapp.setStyleSheet(ui.TIP_STYLE)

    app = hb_app.App()
    app.state.update({"running": False, "script": "on", "cursor": "off", "game_dir": ""})
    app.sync()
    app.resize(1020, 960)
    app.show()

    res_page = next(p for p in app.pages if p.key == "results")
    res_page.rows = {"sim6": row6}
    res_page.recs = [meta6]
    app.show_page("results")
    res_page.refresh()
    res_page.open_detail(row6)
    # 同步把预提取的录像装备注入并展开第 6 名玩家详情（验证 6 人列表 + 详情 + 装备不挤爆）
    res_page._rec_loadout = rec_lo
    res_page._rec_loading = False
    res_page._resolved_loadouts = loadout_data.match_players_to_rec(res_page._opened_players, rec_lo)
    res_page._refresh_player_loadout_views()
    res_page._on_player_click(5)  # 展开第 6 位玩家（索引 5）

    for _ in range(8):
        qapp.processEvents()

    # 截图 1：战绩页 6 人详情卡片（含展开的第 6 人详情装备与按钮旁红字提醒）
    shot1 = out_dir / "ui_results_6p.png"
    app.grab().save(str(shot1))
    print(f"[OK] 已保存战绩页 6 人截图: {shot1} ({shot1.stat().st_size} B, font={ui.ZH})")

    # 截图 2：点击「回放」触发 4 人模式拦截弹窗（绝不阻塞，也不写 netplay.txt）
    shot2 = out_dir / "ui_blocked_dialog.png"
    captured_dialog_text = []

    def fake_message(parent, text, kind="info", ok="确定", cancel=None):
        captured_dialog_text.append(text)
        d = ui.MessageDialog(parent, text, kind, ok, cancel)
        d.show()
        for _ in range(8):
            qapp.processEvents()
        # 把半透明阴影弹窗合成到主窗口中央，完整还原真实界面视觉效果
        bg = app.grab()
        dlg_pm = d.grab()
        painter = QPainter(bg)
        painter.fillRect(bg.rect(), QColor(0, 0, 0, 90))
        x = (bg.width() - dlg_pm.width()) // 2
        y = (bg.height() - dlg_pm.height()) // 2
        painter.drawPixmap(x, y, dlg_pm)
        painter.end()
        bg.save(str(shot2))
        d.close()
        return True

    ui.message = fake_message
    res_page._start_replay()
    assert not trigger_called, f"回放应被拦截，但触发了: {trigger_called}"
    assert captured_dialog_text and "6" in captured_dialog_text[0] and "8 人房间" in captured_dialog_text[0], \
        f"弹窗文案不符: {captured_dialog_text}"
    print(f"[OK] 已保存回放拦截弹窗截图: {shot2} ({shot2.stat().st_size} B)")
    print("[OK] 弹窗全文：\n" + captured_dialog_text[0])

    app.close()
    qapp.processEvents()
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
