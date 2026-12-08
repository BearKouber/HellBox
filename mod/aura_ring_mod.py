"""敌人光环 / 冠军怪地面光圈颜色 mod：自定义粒子与材质着色，画风与原版电塔光圈保持一致。

只改独立的 effects/hb_enemy_ring_* 粒子与配套材质（打包进 68e5a323f59aa64c.patch_N），
不动原版电塔的 effects/hb_tesla_ring_* 蓝圈。
"""
import json
import os

HERE = os.path.dirname(os.path.abspath(__file__))
CONFIG = os.path.join(HERE, "aura_ring_settings.json")

PRESETS = {
    "亮红": (255, 55, 45),
    "品红": (255, 50, 210),
    "青色": (0, 225, 255),
    "亮黄": (255, 230, 30),
    "亮橙": (255, 145, 20),
    "荧光绿": (60, 255, 85),
}

VANILLA_COLOR = (95, 185, 255)

DEFAULTS = {
    "on": False,
    "color": [255, 55, 45],
}


def load():
    cfg = {"on": DEFAULTS["on"], "color": list(DEFAULTS["color"])}
    try:
        with open(CONFIG, encoding="utf-8") as f:
            saved = json.load(f)
        if isinstance(saved, dict):
            if "on" in saved:
                cfg["on"] = bool(saved["on"])
            if isinstance(saved.get("color"), (list, tuple)) and len(saved["color"]) >= 3:
                cfg["color"] = [max(0, min(255, int(x))) for x in saved["color"][:3]]
    except (OSError, ValueError, TypeError):
        pass
    return cfg


def save(cfg):
    data = {
        "on": bool(cfg.get("on", False)),
        "color": [max(0, min(255, int(x))) for x in (cfg.get("color") or DEFAULTS["color"])][:3],
    }
    with open(CONFIG, "w", encoding="utf-8", newline="\n") as f:
        json.dump(data, f, ensure_ascii=False, indent=2)


def version_tag(cfg=None):
    c = load() if cfg is None else cfg
    if not c.get("on"):
        return "default"
    r, g, b = c["color"][:3]
    return f"rgb_{r}_{g}_{b}"


def _contents_dir():
    import build
    return os.path.join(build.game_dir(), "contents")


def status():
    """'on' 已应用当前颜色 / 'old' 补丁未更新 / 'off' 原版蓝 / 'unknown' 找不到游戏文件。"""
    import better_icons
    import patch_files
    try:
        cdir = _contents_dir()
    except Exception:
        return "unknown"
    if not os.path.exists(os.path.join(cdir, better_icons.TESLA_BUNDLE)):
        return "unknown"
    cfg = load()
    rec = patch_files.record_of(cdir, better_icons.TESLA_BUNDLE)
    if not rec:
        return "off" if not cfg["on"] else "old"
    want_ver = better_icons.tesla_ring_ver(cfg)
    if rec.get("ver") == want_ver:
        return "on" if cfg["on"] else "off"
    return "old"


def installed_color():
    """返回当前实际已装进游戏的敌人光圈 RGB 元组；原版蓝、未安装或补丁版本过旧时返回 None。"""
    import better_icons
    import patch_files
    try:
        cdir = _contents_dir()
    except Exception:
        return None
    if not os.path.exists(os.path.join(cdir, better_icons.TESLA_BUNDLE)):
        return None
    if not patch_files.installed(cdir, better_icons.TESLA_BUNDLE):
        return None
    rec = patch_files.record_of(cdir, better_icons.TESLA_BUNDLE)
    if not rec:
        return None
    ver = str(rec.get("ver") or "")
    prefix = f"{better_icons.TESLA_RING_VER}_rgb_"
    if not ver.startswith(prefix):
        return None
    parts = ver[len(prefix):].split("_")
    if len(parts) != 3:
        return None
    try:
        rgb = tuple(max(0, min(255, int(x))) for x in parts)
    except ValueError:
        return None
    return rgb


def _sync_boot_manifest(build_mod) -> str:
    """若主 Mod 启动包已装但版本过期（缺少新光圈清单），同步刷新启动包补丁；未装主 Mod 返回提示状态。"""
    try:
        st = build_mod.status()
    except Exception:
        return "unknown"
    if st == "old":
        build_mod.install()
        return "synced"
    return st


def install(color=None):
    """保存所选颜色并重打光圈粒子补丁，同时确保主 Mod 启动包清单已包含敌人光圈资源。"""
    import better_icons
    import build
    if build.game_running():
        raise RuntimeError("游戏正在运行，请先关闭游戏。")
    cfg = load()
    if color is not None:
        cfg["color"] = [max(0, min(255, int(x))) for x in color][:3]
    cfg["on"] = True
    save(cfg)
    cdir = _contents_dir()
    res = better_icons.install_tesla_rings(cdir, still_ok=lambda: not build.game_running())
    if not res:
        raise RuntimeError("没找到游戏的光圈资源文件，请确认游戏目录正确。")
    boot_st = _sync_boot_manifest(build)
    if boot_st in ("off", "unknown"):
        return "敌人光圈颜色已应用；若尚未安装主 Mod 请在首页点一次安装，重新打开游戏生效。"
    return "敌人光圈颜色已应用，重新打开游戏生效。"


def restore():
    """恢复敌人光圈为原版柔蓝色并重打补丁。"""
    import better_icons
    import build
    if build.game_running():
        raise RuntimeError("游戏正在运行，请先关闭游戏。")
    cfg = load()
    cfg["on"] = False
    save(cfg)
    cdir = _contents_dir()
    res = better_icons.install_tesla_rings(cdir, still_ok=lambda: not build.game_running())
    if not res:
        raise RuntimeError("没找到游戏的光圈资源文件，请确认游戏目录正确。")
    _sync_boot_manifest(build)
    return "敌人光圈已恢复原版蓝色。"
