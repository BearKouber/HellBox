"""
把 HellBox 打包成 bin\\HellBox\\HellBox.exe（文件夹版），不自动创建或更新快捷方式。

运行：.venv\\Scripts\\python hellbox\\make_exe.py
     .venv\\Scripts\\python hellbox\\make_exe.py --dist .work\\hb_test   先打一份测试用的（不碰 bin；
     要放在 Helldivers 下面三层以内，exe 才找得到 mod 文件夹）
     --public 会打独立发行目录，可用 --luajit 指定现有 LuaJIT 工具目录。
     2026-11-21 HD1-037：--public --portable 是另一种打法（Python 官方便携版 + .pyc，make_portable.py）；
     用户同日定发行版还是用 PyInstaller（界面看着舒服），--portable 留着备用。
"""
import os
import shutil
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
WORK = os.path.join(ROOT, ".work", "hellbox-build")
DIST = os.path.join(ROOT, "bin")

# mod 代码在磁盘上，不打进 exe
FROM_DISK = ["build", "bundle", "cursor_mod", "cursor_patch", "aura_ring_mod", "texture", "room_name_live", "hellbox_options", "hellbox_hop", "hellbox_perf", "drill_spec", "ghost_maps", "patch_files", "obsidian_compat", "camera_stack", "safe_write", "places", "gameproc", "private_overlay", "eight_players", "glyphs", "ljbc", "better_icons"]

# mod 代码用到、界面本身没用到的模块（以及延迟导入的 V1.20.0 工坊子模块）
HIDDEN = ["hashlib", "functools", "copy", "random", "re", "shutil", "struct", "subprocess", "zlib", "winreg", "json", "time", "math", "base64", "bisect",
          "ctypes", "ctypes.wintypes", "dataclasses", "concurrent", "concurrent.futures", "concurrent.futures.thread", "gzip", "queue", "collections", "argparse", "datetime", "winsound", "webbrowser", "pymem", "pymem.process", "pymem.memory",
          "pymem.exception", "pymem.ressources", "pymem.pattern", "pymem.ptypes", "pymem.thread",
          "pages.mod_registry", "pages.mod_controls", "pages.random_gameplay", "pages.feature_cards_widget", "pages.control_cards_widget", "pages.bindings_editor", "pages.custom_modifiers", "pages.custom_perks_spec", "pages.n12_packs_spec", "urllib.parse", "replay_uploader",
          "pages.hard", "pages.mechanics_editor", "pages.world_editor", "pages.rules_editor", "pages.modifier_dialogs",
          "pages.player_editor", "pages.enemy_editor", "pages.weapon_editor", "pages.strat_editor", "pages.spawn"]

# 界面只用到 QtCore / QtGui / QtWidgets
EXCLUDE = ["PIL", "customtkinter", "numpy", "tkinter", "_tkinter",
           "PySide6.QtNetwork", "PySide6.QtQml", "PySide6.QtQuick", "PySide6.QtSvg", "PySide6.QtOpenGL",
           "PySide6.QtDBus", "PySide6.QtPrintSupport", "PySide6.QtSql", "PySide6.QtTest", "PySide6.QtXml",
           "PySide6.QtConcurrent", "PySide6.QtUiTools", "PySide6.QtHelp", "PySide6.QtDesigner"]

# 打完从 _internal\PySide6 里删掉的（相对路径）
PRUNE = ["translations", "opengl32sw.dll", "Qt6Network.dll", "Qt6Svg.dll", "plugins/platforms/qdirect2d.dll", "plugins/platforms/qminimal.dll",
         "plugins/platforms/qoffscreen.dll", "plugins/generic", "plugins/networkinformation", "plugins/tls",
         "plugins/platforminputcontexts", "plugins/iconengines", "plugins/imageformats/qgif.dll",
         "plugins/imageformats/qjpeg.dll", "plugins/imageformats/qpdf.dll", "plugins/imageformats/qsvg.dll",
         "plugins/imageformats/qtga.dll", "plugins/imageformats/qtiff.dll", "plugins/imageformats/qwbmp.dll",
         "plugins/imageformats/qwebp.dll", "plugins/imageformats/qicns.dll"]


PUBLIC_MOD_FILES = ("build.py", "bundle.py", "cursor_mod.py", "cursor_patch.py", "aura_ring_mod.py", "texture.py",
                    "room_name_live.py", "hellbox_options.py", "hellbox_hop.py", "hellbox_perf.py",
                    "ghost_maps.py", "ghost_shading.bin",
                    "patch_files.py", "obsidian_compat.py", "safe_write.py", "places.py", "gameproc.py", "private_overlay.py",
                    "camera_stack.py", "eight_players.py", "ljbc.py",
                    "glyphs.py", "better_icons.py")  # better_icons.py + assets/icons/*.dds：「更好的战略配备」自定义图标补丁
PUBLIC_DATA = ("drill_spec.py", "drill_monsters.json", "loadout_items.json", "room_words.json", "enemy_settings.json", "enemy_fields.json", "weapon_fields.json", "strat_fields.json", "spawn_tables.json")


def copy_public_support(target, compiler, app=None):
    sys.path.insert(0, os.path.join(ROOT, "mod"))
    import build

    app = app or target
    mod = os.path.join(app, "mod")
    os.makedirs(mod, exist_ok=True)
    shutil.copy2(os.path.join(ROOT, "LICENSE"), os.path.join(target, "LICENSE.txt"))
    for name in PUBLIC_MOD_FILES:
        shutil.copy2(os.path.join(ROOT, "mod", name), mod)
    with open(os.path.join(mod, "public_release"), "w", encoding="ascii") as f:
        f.write("HellBox public build\n")
    sources = {file for files in build.patches().values() for file in files if not file.startswith(build.VANILLA)}
    for file in sources:
        dst = os.path.join(mod, file)
        os.makedirs(os.path.dirname(dst), exist_ok=True)
        shutil.copy2(os.path.join(ROOT, "mod", file), dst)
    shutil.copytree(os.path.join(ROOT, "mod", "camera"), os.path.join(mod, "camera"), dirs_exist_ok=True)
    icons_src = os.path.join(ROOT, "mod", "assets", "icons")
    if os.path.isdir(icons_src):
        icons_dst = os.path.join(mod, "assets", "icons")
        os.makedirs(icons_dst, exist_ok=True)
        for fn in os.listdir(icons_src):
            if fn.endswith(".dds"):
                shutil.copy2(os.path.join(icons_src, fn), os.path.join(icons_dst, fn))
    music_src = os.path.join(ROOT, "mod", "assets", "music")
    if os.path.isdir(music_src):
        music_dst = os.path.join(mod, "assets", "music")
        os.makedirs(music_dst, exist_ok=True)
        for fn in os.listdir(music_src):
            full = os.path.join(music_src, fn)
            if os.path.isfile(full):
                shutil.copy2(full, os.path.join(music_dst, fn))
    # 顶层 music/ 目录（放在 HellBox.exe 同级：music/solo 自带默认曲目，music/car 默认为空）
    top_music_src = os.path.join(ROOT, "music")
    top_music_dst = os.path.join(target, "music")
    os.makedirs(os.path.join(top_music_dst, "solo"), exist_ok=True)
    os.makedirs(os.path.join(top_music_dst, "car"), exist_ok=True)
    if os.path.isdir(top_music_src):
        shutil.copytree(top_music_src, top_music_dst, dirs_exist_ok=True)
    data = os.path.join(app, "ai")
    os.makedirs(data, exist_ok=True)
    for name in PUBLIC_DATA:
        shutil.copy2(os.path.join(ROOT, "ai", name), data)
    lua = os.path.join(app, "tools", "luajit-2.0")
    src = os.path.join(lua, "src")
    os.makedirs(src, exist_ok=True)
    for name in ("luajit.exe", "lua51.dll"):
        shutil.copy2(os.path.join(compiler, "src", name), src)
    shutil.copytree(os.path.join(compiler, "src", "jit"), os.path.join(src, "jit"), dirs_exist_ok=True,
                    ignore=shutil.ignore_patterns("*.obj", "*.o", "*.dll", "*.lib", "*.exp"))
    shutil.copy2(os.path.join(compiler, "COPYRIGHT"), lua)


def copy_private(target):
    """开发者全数据版（--dev / --full）：把仓库外的 4 个私有文件放进包里的 private 文件夹（运行时由 mod/private_overlay.py 叠上去）。
    找不到私有文件夹就停下来，免得打出一个「开发者版」其实是公开数据的包。"""
    sys.path.insert(0, os.path.join(ROOT, "mod"))
    import private_overlay
    src = private_overlay.folder()
    assert src and os.path.abspath(src) != os.path.abspath(os.path.join(ROOT, "private")), \
        "开发者全数据版要用私有文件：没找到 HellBox-private 文件夹（或用环境变量 HELLBOX_PRIVATE 指定）"
    for rel in private_overlay.FILES:
        if rel.startswith("tools/"):
            continue
        s = os.path.join(src, *rel.split("/"))
        assert os.path.isfile(s), f"私有文件缺了：{s}"
        d = os.path.join(target, "private", *rel.split("/"))
        os.makedirs(os.path.dirname(d), exist_ok=True)
        shutil.copy2(s, d)
    print(f"已放入私有全数据文件：{os.path.join(target, 'private')}")


def leak_check(target):
    """发行版打完：查私有内容有没有漏进包里（tools/private_leak_check.py）。"""
    r = subprocess.run([sys.executable, os.path.join(ROOT, "tools", "private_leak_check.py"), target])
    assert r.returncode == 0, f"发行包里发现私有内容，不能发：{target}"


def compiler_dir():
    if "--luajit" in sys.argv:
        return os.path.abspath(sys.argv[sys.argv.index("--luajit") + 1])
    return os.path.join(ROOT, "tools", "luajit-2.0")


VERSION_INFO = """VSVersionInfo(
  ffi=FixedFileInfo(filevers={nums}, prodvers={nums}, mask=0x3f, flags=0x0, OS=0x40004, fileType=0x1, subtype=0x0, date=(0, 0)),
  kids=[
    StringFileInfo([StringTable('040904B0', [
      StringStruct('CompanyName', '07'),
      StringStruct('FileDescription', 'HellBox - HELLDIVERS (2015) mod tool'),
      StringStruct('FileVersion', '{text}'),
      StringStruct('InternalName', 'HellBox'),
      StringStruct('LegalCopyright', 'Copyright (c) 2026 07. MIT License.'),
      StringStruct('OriginalFilename', 'HellBox.exe'),
      StringStruct('ProductName', 'HellBox'),
      StringStruct('ProductVersion', '{text}')])]),
    VarFileInfo([VarStruct('Translation', [1033, 1200])])
  ]
)
"""


def version_file():
    """2026-11-22（GPT 建议，减误报 / 方便核对）：exe 带版本信息（右键属性 → 详细信息），版本号跟 app.py 的 VERSION。"""
    import re
    with open(os.path.join(HERE, "app.py"), encoding="utf-8") as f:
        m = re.search(r'^VERSION = "V(\d+)\.(\d+)(?:\.(\d+))?(?:-[^"]+)?"', f.read(), re.M)
    major, minor, patch = int(m.group(1)), int(m.group(2)), int(m.group(3) or 0)
    path = os.path.join(WORK, "version_info.txt")
    os.makedirs(WORK, exist_ok=True)
    with open(path, "w", encoding="utf-8") as f:
        f.write(VERSION_INFO.format(nums=(major, minor, patch, 0), text=f"{major}.{minor}.{patch}"))
    return path


def main():
    if (3, 14, 0) <= sys.version_info[:3] < (3, 14, 5):
        raise SystemExit(
            f"拒绝用 Python {sys.version.split()[0]} 打包：3.14.0-3.14.4 的增量 GC 会在 PySide6 多线程下触发 0xc0000005 闪退，"
            "请升级到 Python 3.14.5+ 或使用 Python 3.13。"
        )
    public = "--public" in sys.argv
    dist = os.path.join(ROOT, ".work", "hellbox-public") if public else DIST
    if "--dist" in sys.argv:
        dist = os.path.abspath(sys.argv[sys.argv.index("--dist") + 1])
    # 2026-12-14：打包前默认跑防回归总门禁（共享 Hook 影响面 + import_order + i18n + private_leak + Lua 回归套 + 字节码编译）
    # 紧急本地调试可传 --skip-gate 跳过，但仍保留最基础的 import_order_check
    gate_script = os.path.join(ROOT, "tools", "regression_gate.py")
    if "--skip-gate" not in sys.argv and os.path.isfile(gate_script):
        gate_cmd = [sys.executable, gate_script, "--luajit", compiler_dir()]
        subprocess.run(gate_cmd, check=True)
    else:
        # 2026-12-03：app.py 顶部导入的模块不能在 paths.setup() 之前用到 mod 文件夹（exe 里没有 mod，会打不开）
        subprocess.run([sys.executable, os.path.join(ROOT, "tools", "import_order_check.py")], check=True)
    subprocess.run([sys.executable, os.path.join(HERE, "make_icon.py")], check=True)
    if public and "--portable" in sys.argv:
        import make_portable
        target = os.path.join(dist, "HellBox")
        app = os.path.join(target, "app")
        if os.path.isdir(target):
            assert os.path.isfile(os.path.join(target, "HellBox.exe")), f"不认识的目录，不删：{target}"
            shutil.rmtree(target)
        make_portable.build_runtime(target, app)
        copy_public_support(target, compiler_dir(), app)
        if "--dev" in sys.argv or "--full" in sys.argv:
            with open(os.path.join(app, "mod", "dev_build"), "w", encoding="ascii") as f:
                f.write("HellBox developer full-data build\n")
            with open(os.path.join(app, "mod", "data_full"), "w", encoding="ascii") as f:
                f.write("")
            copy_private(app)
        make_portable.compile_app(target, app)
        if not ("--dev" in sys.argv or "--full" in sys.argv):
            leak_check(target)
        print(f"发行测试包：{target}" + ("（开发者全数据版）" if ("--dev" in sys.argv or "--full" in sys.argv) else "（发行版）"))
        return
    sep = os.pathsep
    cmd = [sys.executable, "-m", "PyInstaller", "--noconfirm", "--clean", "--onedir",
           "--console" if "--console" in sys.argv else "--windowed",
           "--name", "HellBox",
           "--icon", os.path.join(HERE, "icon.ico"),
           "--noupx",
           "--version-file", version_file(),
           "--add-data", f"{os.path.join(HERE, 'fonts')}{sep}fonts",
           "--add-data", f"{os.path.join(HERE, 'icon.png')}{sep}.",
           "--add-data", f"{os.path.join(HERE, 'icon.ico')}{sep}.",
           "--add-data", f"{os.path.join(HERE, 'lang_en.json')}{sep}.",
           "--paths", HERE,
           "--distpath", dist,
           "--workpath", os.path.join(WORK, "work"),
           "--specpath", WORK]
    for m in EXCLUDE:
        cmd += ["--exclude-module", m]
    hidden = HIDDEN
    if public:
        # 2026-11-22：发布版不带 pymem（发布版读写内存走 mod\room_name_live.py 的 ctypes；用 pymem 的 ai\bridge.py 不进发布版）。
        #   不带 base_library.zip：Python 模块散放在 _internal 里（N 网把「压缩包里套压缩包」当隔离理由）。顶层目录和图标不变。
        hidden = [m for m in HIDDEN if m != "pymem" and not m.startswith("pymem.")]
        cmd += ["--debug", "noarchive"]
        cmd += ["--exclude-module", "pymem"]
    for m in hidden:
        cmd += ["--hidden-import", m]
    for m in FROM_DISK:
        cmd += ["--exclude-module", m]
    cmd.append(os.path.join(HERE, "app.py"))
    subprocess.run(cmd, check=True)
    exe = os.path.join(dist, "HellBox", "HellBox.exe")
    internal = os.path.join(dist, "HellBox", "_internal")
    prune(os.path.join(internal, "PySide6"))
    for name in os.listdir(internal):
        if name.casefold().startswith(("icuuc", "icudt", "icuin")) and name.lower().endswith(".dll"):
            os.remove(os.path.join(internal, name))
    if public:
        target = os.path.dirname(exe)
        copy_public_support(target, compiler_dir())
        if "--dev" in sys.argv or "--full" in sys.argv:
            with open(os.path.join(target, "mod", "dev_build"), "w", encoding="ascii") as f:
                f.write("HellBox developer full-data build\n")
            with open(os.path.join(target, "mod", "data_full"), "w", encoding="ascii") as f:
                f.write("")
            copy_private(target)
        else:
            leak_check(target)
        print(f"发行测试包：{target}" + ("（开发者全数据版）" if ("--dev" in sys.argv or "--full" in sys.argv) else "（发行版）"))
        return
    if dist != DIST:
        print(f"测试版：{exe}（没改 bin 和快捷方式）")
        return
    old = os.path.join(ROOT, "HellBox.exe")
    if os.path.exists(old):
        os.remove(old)
    link = os.path.join(ROOT, "HellBox.lnk")
    make_shortcut(exe, link)
    size = sum(os.path.getsize(os.path.join(d, f)) for d, _, fs in os.walk(os.path.dirname(exe)) for f in fs)
    print(f"已生成 {exe}（整个文件夹 {size / 1e6:.1f} MB），快捷方式 {link}")


def prune(qt):
    import shutil
    for rel in PRUNE:
        p = os.path.join(qt, *rel.split("/"))
        if os.path.isdir(p):
            shutil.rmtree(p)
        elif os.path.isfile(p):
            os.remove(p)



def make_shortcut(target, link):
    ps = (f"$s = (New-Object -ComObject WScript.Shell).CreateShortcut('{link}'); "
          f"$s.TargetPath = '{target}'; $s.WorkingDirectory = '{os.path.dirname(target)}'; "
          f"$s.IconLocation = '{target},0'; $s.Description = 'HellBox'; $s.Save()")
    subprocess.run(["powershell", "-NoProfile", "-Command", ps], check=True,
                   creationflags=getattr(subprocess, "CREATE_NO_WINDOW", 0))


if __name__ == "__main__":
    main()
