import build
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
from pages.split import SplitPage
from pages.voice import VoicePage

PAGES = [ModPage, DisplayPage, PerfPage, VoicePage, QuickPage, PlayPage, MultiPage, DataPage, NamesPage, CharacterPage, CursorPage, ResultsPage, RecordPage, LogsPage]
NAV = [("游戏里", ["mod", "display", "perf", "voice", "quick", "play", "multi"]),
       ("改数据", ["data"]),
       ("我的", ["names", "character", "cursor", "results", "record", "logs"])]
NAV_BOTTOM = ["about"]
DEV_ONLY = {"logs", "character"}
DEV_ONLY.add("quick")
DEV_ONLY.add("multi")  # 2026-11-26 HD1-039 用户定：8 人房间先只在开发者模式显示
# 2026-11-28 用户定：普通模式不再显示「数据」「玩法」「昵称」，只有开发者模式能看到（K-ON 照旧有自己的简易数据页和玩法）；
# 看不到的页面里的设置一律按原版（app._drop_hidden）
DEV_ONLY.update({"data", "play", "names"})
# 2026-11-28 用户定：旧的「帮作者录对局」去掉，「录制」页换成每局录像开关（能回放、也当 AI 训练数据），所有人都看得到
# 2026-11-28 用户定：K-ON 加「录制」页（训练 AI 的提醒在 K-ON 也弹，开了录制要能在这里关）
KON_PAGES = {"mod", "play", "data", "cursor", "record", "about"}

if build.camera_enabled():
    PAGES.insert(2, SplitPage)
    NAV[0][1].insert(2, "split")
    DEV_ONLY.add("split")

if not build.is_public():
    from pages.arena import ArenaPage
    from pages.overlay import OverlayPage

    PAGES.extend([ArenaPage, OverlayPage])
    NAV.append(("陪玩", ["arena", "overlay"]))

PAGES.append(AboutPage)
