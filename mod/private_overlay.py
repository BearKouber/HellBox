r"""自留全数据版的 4 个私有文件（2026-12-03 整理定）：放在仓库外面，开发者版运行 / 打包时叠在公开文件上面。

私有文件（永远不进公开仓库、不进发行包）：
    ai/strat_fields.json           战备全字段（多了 magazines_max、"@damage" 和更多 @ 路径）
    hellbox/pages/strat_editor.py  战备编辑器（认 @ 路径、common_mult）
    mod/src/strat_params.lua       游戏端战备参数（INT_KEYS 多了 magazines / magazines_max）
    tools/strat_fields.py          生成上面那个 json 的工具

放在哪（按顺序找第一个存在的）：
    1. 环境变量 HELLBOX_PRIVATE 指的文件夹
    2. <ROOT>\private\           （make_exe --dev 打的开发者包里，见 make_exe.copy_private）
    3. <ROOT> 旁边的 HellBox-private\  （源码运行：P:\Claude\HellBox-private\）
只在开发者版生效（判断和 paths.is_dev_build 一样）；发行版就算旁边有这个文件夹也不用。
"""
import os
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
MOD = os.path.join(ROOT, "mod")
FILES = ("ai/strat_fields.json", "hellbox/pages/strat_editor.py", "mod/src/strat_params.lua", "tools/strat_fields.py")


def dev_build():
    """和 hellbox/paths.is_dev_build 同一个判断（这里在 mod 里，构建脚本也要用，不依赖 hellbox）。"""
    if "--public-preview" in sys.argv:
        return False
    if "--dev-preview" in sys.argv:
        return True
    if os.path.isfile(os.path.join(MOD, "dev_build")) or os.path.isfile(os.path.join(MOD, "data_full")):
        return True
    return not os.path.isfile(os.path.join(MOD, "public_release"))


def folder():
    """私有文件夹（存在才返回），不看是不是开发者版。"""
    for d in (os.environ.get("HELLBOX_PRIVATE"), os.path.join(ROOT, "private"),
              os.path.join(os.path.dirname(ROOT), "HellBox-private")):
        if d and os.path.isdir(d):
            return os.path.abspath(d)
    return None


def active():
    return folder() is not None and dev_build()


def path(rel):
    """仓库里的相对路径（用 /）→ 实际要读的文件：开发者版且私有文件夹里有这个文件就用私有的。"""
    rel = rel.replace("\\", "/")
    if rel in FILES and active():
        p = os.path.join(folder(), *rel.split("/"))
        if os.path.isfile(p):
            return p
    return os.path.join(ROOT, *rel.split("/"))


def extend_pages(pkg_path):
    """pages 包的 __path__ 前面加上私有的 hellbox/pages：同名模块（strat_editor）先从私有文件夹导入。"""
    if not active():
        return
    d = os.path.join(folder(), "hellbox", "pages")
    if os.path.isdir(d) and d not in pkg_path:
        pkg_path.insert(0, d)
