import private_overlay

# 开发者版：私有的战备编辑器（全数据）先于公开的导入，见 mod/private_overlay.py
private_overlay.extend_pages(__path__)
from pages.about import AboutPage
from pages.character import CharacterPage
from pages.cursor import CursorPage
from pages.data_page import DataPage
from pages.display import DisplayPage
from pages.hard import HardPage
from pages.logs import LogsPage
from pages.mod import ModPage
from pages.multi import MultiPage
from pages.names import NamesPage
from pages.play import PlayPage
from pages.quick import QuickPage
from pages.results import ResultsPage

PAGES = [QuickPage, PlayPage, HardPage, MultiPage, ModPage, DisplayPage, CursorPage, NamesPage, CharacterPage, ResultsPage, DataPage, LogsPage, AboutPage]
NAV = [
    ("出发前", ["quick", "play", "hard", "multi"]),
    ("常驻", ["mod", "display", "cursor"]),
    ("我的", ["names", "character", "results", "data", "logs"]),
]
NAV_BOTTOM = ["about"]
# 发行版隐藏开发者工坊与日志；难度页对所有玩家公开
DEV_ONLY = {"data", "logs"}
