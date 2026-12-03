"""HellBox 在这台电脑上放东西的位置（2026-12-03 整理：以前每个模块自己拼一遍 APPDATA 路径）。只算路径，不读不写。

    %APPDATA%\\Arrowhead\\Helldivers\\            游戏自己的用户目录（存档、崩溃报告、别的 MOD 的设置）
    %APPDATA%\\Arrowhead\\Helldivers\\hellbox\\    HellBox 的信箱文件（options.txt / hop.txt / play.txt …，游戏里的脚本每秒读）、
                                                日志、原版备份、录像默认位置

例外：hellbox/alive.py、i18n.py、logbook.py 和 app.py 的 kon.txt 在找到 mod 文件夹之前就要用，自己算同样的路径。
"""
import os

APPDATA = os.environ.get("APPDATA") or os.path.expanduser("~")
GAME_DATA = os.path.join(APPDATA, "Arrowhead", "Helldivers")
HB_DIR = os.path.join(GAME_DATA, "hellbox")


def hb(*parts):
    """hellbox 文件夹里的一个文件 / 子文件夹。"""
    return os.path.join(HB_DIR, *parts)
