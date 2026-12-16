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
from pages.music import MusicPage
from pages.names import NamesPage
from pages.play import PlayPage
from pages.quick import QuickPage
from pages.results import ResultsPage

PAGES = [QuickPage, PlayPage, MultiPage, ModPage, DisplayPage, CursorPage, MusicPage, NamesPage, CharacterPage, ResultsPage, DataPage, LogsPage, AboutPage]
NAV = [
    ("出发前", ["quick", "play", "multi"]),
    ("常驻", ["mod", "display", "cursor", "music"]),
    ("我的", ["names", "character", "results", "data", "logs"]),
]
NAV_BOTTOM = ["about"]
# 发行版隐藏日志页，开放「工坊」作为纯参数配置工作台（不直接生效，且隐藏开发者版底层「新建一块」）
DEV_ONLY = {"logs"}
