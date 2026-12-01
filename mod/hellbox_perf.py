"""HellBox「性能」页设置（纯客户端视觉/渲染优化，不影响战斗与平衡，联机房主与客机均热生效）。

设置存在 mod/hellbox_perf.json；改了就写 %APPDATA%/Arrowhead/Helldivers/hellbox/perf.txt（HBPERF1，一行一个 键=值），
游戏内 mod/src/hellbox_perf.lua 每 0.5 秒轮询热生效；装核心时也把默认值编进脚本。

设计原则：
  - 游戏自带画质菜单里能关的（景深 DOF、抗锯齿 FXAA、阴影质量 512/1024/2048、亮度等）不放进这里，避免重复和互盖。
  - 与「功能」「显示」页保持完全一致的页眉右上角「总开关」交互：全部子开关默认关闭（原版），打开总开关即一键全部打开，
    之后可按需单独关闭任意单项；再次关闭总开关即一键全关恢复原版。
"""
import json
import os
from pathlib import Path

import safe_write

FILE = Path(__file__).with_name("hellbox_perf.json")
LIVE = Path(os.environ.get("APPDATA", "")) / "Arrowhead" / "Helldivers" / "hellbox" / "perf.txt"

# (键, 默认值) — 默认全关（原版），页眉总开关一键全开 / 全关
SPEC = [
    # ── 镜头与视野 ──
    ("no_shake", False),          # 去除镜头晃动
    ("no_fog", False),            # 去雾（fog_depth_range 推远）
    ("no_weather_fx", False),     # 去天气与镜头粒子（雪、雨、风沙、火星、落叶）
    ("no_post_overlay", False),   # 去扬尘滤镜与暗角（dust_opacity / vignette_opacity）
    # ── 战场特效与贴花 ──
    ("no_scorches", False),       # 去爆炸焦痕与弹坑（crater_01）
    ("no_decals", False),         # 去弹孔与脚印贴花
    ("no_explosion_fx", False),   # 去爆炸粒子特效（保留伤害、冲击波、音效与预警）
    ("no_hit_fx", False),         # 去命中溅射与移动扬尘（保留虫子钻地预警、火焰与主弹道）
    ("no_scatter", False),        # 去地表散射草丛装饰（ScatterSystem）
    # ── 显卡渲染减负（游戏画质菜单未暴露、原版默认开启的渲染项）──
    ("light_particles", False),   # 关闭粒子光照、接收阴影与粒子曲面细分
    ("no_local_shadows", False),  # 关闭局部光源实时阴影
    ("no_tessellation", False),   # 关闭地形曲面细分（g_tessellation = 0）
    ("light_shading", False),     # 关闭云层阴影与色彩分级 3D LUT Pass
]

DEFAULT = {key: default for key, default in SPEC}
SUB_KEYS = [key for key, _ in SPEC]


def _clean(key, value):
    return value if isinstance(value, bool) else DEFAULT[key]


def load():
    try:
        data = json.loads(FILE.read_text(encoding="utf-8"))
    except (FileNotFoundError, ValueError):
        data = {}
    if not isinstance(data, dict):
        data = {}
    return {key: _clean(key, data.get(key, DEFAULT[key])) for key in DEFAULT}


def save(changes):
    data = load()
    for key, value in changes.items():
        if key in DEFAULT:
            data[key] = _clean(key, value)
    FILE.parent.mkdir(parents=True, exist_ok=True)
    safe_write.write_text(FILE, json.dumps(data, ensure_ascii=False, indent=2) + "\n", crlf=True)
    return data


def values():
    data = load()
    return {key: ("1" if data[key] else "0") for key in DEFAULT}


def live_text():
    lines = ["HBPERF1"]
    for key, val in values().items():
        lines.append(f"{key}={val}")
    return "\n".join(lines) + "\n"


def write_live():
    LIVE.parent.mkdir(parents=True, exist_ok=True)
    safe_write.write_text(LIVE, live_text(), crlf=True)
    return LIVE


def lua_defaults(quote):
    return "{" + ",".join(f"{key}={quote(val)}" for key, val in values().items()) + "}"
