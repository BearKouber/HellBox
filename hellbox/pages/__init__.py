import build
import private_overlay

# 开发者版：私有的战备编辑器（全数据）先于公开的导入，见 mod/private_overlay.py
private_overlay.extend_pages(__path__)
from pages.about import AboutPage
from pages.character import CharacterPage
from pages.cursor import CursorPage
from pages.data_page import DataPage
from pages.display import DisplayPage
from pages.logs import LogsPage
from pages.mod import ModPage
from pages.multi import MultiPage
from pages.names import NamesPage
from pages.perf import PerfPage
from pages.play import PlayPage
from pages.quick import QuickPage
from pages.record import RecordPage
from pages.results import ResultsPage
from pages.voice import VoicePage

PAGES = [ModPage, DisplayPage, PerfPage, VoicePage, QuickPage, PlayPage, MultiPage, DataPage, NamesPage, CharacterPage, CursorPage, ResultsPage, RecordPage, LogsPage]
NAV = [("游戏里", ["mod", "display", "perf", "voice", "quick", "play", "multi"]),
       ("改数据", ["data"]),
       ("我的", ["names", "character", "cursor", "results", "record", "logs"])]
NAV_BOTTOM = ["about"]
# V1.20.0 双版本拆分：
# - 发行版：取消开发者模式开关，全部玩家功能直接放表面（含玩法/自定义修正参数导入、选图、多人、分屏、昵称、潜兵等），仅隐藏底层「数据」编辑器与「日志」
# - 开发者版：自留全数据版，默认开放完整「数据（修正参数工坊）」与「日志」
DEV_ONLY = {"data", "logs"}
KON_PAGES = {"mod", "play", "data", "cursor", "record", "about"}

# 2026-12-02 用户定：「分屏」页删掉，改成「玩法」页修正参数里的「分头行动」（跟随房主）
if not build.is_public():
    from pages.arena import ArenaPage
    from pages.overlay import OverlayPage

    PAGES.extend([ArenaPage, OverlayPage])
    NAV.append(("陪玩", ["arena", "overlay"]))

PAGES.append(AboutPage)
