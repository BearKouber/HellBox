r"""核心「只编译、不安装」对比：整理代码时确认装进游戏的 Lua 有没有变。

    python tools\core_compile_check.py run <输出目录> [--luajit luajit.exe] [--base 原版9e13包]
    python tools\core_compile_check.py compare <输出目录A> <输出目录B>

run：把仓库里 mod\ 的源码（git 管着的 + 没被忽略的新文件，不带本机的设置 json / txt）复制到临时文件夹，
     在那里按 build.patches() 把每个游戏脚本拼好、编成 bytecode，结果写进 <输出目录>：
       <脚本名>.lua（拼好的源码）、<脚本名>.ljbc（bytecode）、summary.txt（每个文件的 sha256）。
     原版脚本取自「原版 9e13 包」（默认找 %APPDATA%\Arrowhead\Helldivers\hellbox\backup\ 或 mod\backup\ 里核对过的原版），
     所以结果不受游戏里现在装了什么影响。只读游戏目录（找游戏字体表），不往游戏目录写任何东西，不改仓库。
compare：逐个比较两次 run 的 .lua 和 .ljbc，列出不一样的。
"""
import hashlib
import os
import shutil
import subprocess
import sys
import tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SKIP_DIRS = ("mod/out/", "mod/backup/")


def repo_files(sub):
    r = subprocess.run(["git", "-C", ROOT, "ls-files", "-co", "--exclude-standard", "--", sub],
                       capture_output=True, text=True, encoding="utf-8", check=True)
    return [f for f in r.stdout.splitlines() if f and not f.startswith(SKIP_DIRS) and os.path.isfile(os.path.join(ROOT, f))]


def find_luajit(arg):
    cands = [arg] if arg else []
    cands += [os.path.join(ROOT, "tools", "luajit-2.0", "src", "luajit.exe"),
              os.path.join(os.path.dirname(ROOT), "Helldivers", "tools", "luajit-2.0", "src", "luajit.exe")]
    for c in cands:
        if c and os.path.isfile(c):
            return os.path.abspath(c)
    raise SystemExit("找不到 luajit.exe，用 --luajit 指定")


VANILLA_SHA = "5ded3de9994ced0ee70597115c46c3604b754897b10de689c5b127ea8b1750a8"


def find_base(arg):
    cands = [arg] if arg else []
    appdata = os.environ.get("APPDATA", "")
    cands += [os.path.join(appdata, "Arrowhead", "Helldivers", "hellbox", "backup", "9e13b2414b41b842"),
              os.path.join(ROOT, "mod", "backup", "9e13b2414b41b842")]
    for c in cands:
        if c and os.path.isfile(c):
            with open(c, "rb") as f:
                if hashlib.sha256(f.read()).hexdigest() == VANILLA_SHA:
                    return os.path.abspath(c)
    raise SystemExit("找不到核对过的原版 9e13b2414b41b842，用 --base 指定")


CHILD = r'''
import os, sys
sys.path.insert(0, os.path.join(sys.argv[1], "mod"))
import build, bundle
out, luajit, base = sys.argv[2], sys.argv[3], sys.argv[4]
build.LUAJIT = luajit
raw, size = bundle.decompress(open(base, "rb").read())
build.BASE_RAW_OVERRIDE = raw[:size]
build.install = build.restore = build.build = None  # 这里只编译
for res, srcs in sorted(build.patches().items()):
    name = res.rsplit("/", 1)[-1]
    bc = build.compile_lua(res, srcs, eight_capable=True)
    with open(os.path.join(build.HERE, "out", name + ".lua"), "rb") as f:
        text = f.read()
    open(os.path.join(out, name + ".lua"), "wb").write(text)
    open(os.path.join(out, name + ".ljbc"), "wb").write(bc)
    print(name, len(srcs), "files", len(bc), "bytes")
'''


def run(out, luajit, base):
    os.makedirs(out, exist_ok=True)
    tmp = tempfile.mkdtemp(prefix="hb-core-")
    try:
        for f in repo_files("mod"):
            dst = os.path.join(tmp, f)
            os.makedirs(os.path.dirname(dst), exist_ok=True)
            shutil.copy2(os.path.join(ROOT, f), dst)
        os.makedirs(os.path.join(tmp, "mod", "out"), exist_ok=True)
        env = dict(os.environ)
        env["APPDATA"] = os.path.join(tmp, "appdata")  # 设置模块读不到本机的热读文件，也写不到真实位置
        env["LOCALAPPDATA"] = os.path.join(tmp, "localappdata")
        env["PYTHONDONTWRITEBYTECODE"] = "1"
        env["PYTHONIOENCODING"] = "utf-8"
        # glyphs 要读游戏字体（只读）：APPDATA 换掉不影响找游戏目录（走注册表）
        subprocess.run([sys.executable, "-I", "-c", CHILD, tmp, os.path.abspath(out), luajit, base],
                       check=True, env=env, cwd=tmp)
    finally:
        shutil.rmtree(tmp, ignore_errors=True)
    lines = []
    for n in sorted(os.listdir(out)):
        if n.endswith((".lua", ".ljbc")):
            with open(os.path.join(out, n), "rb") as f:
                lines.append(f"{hashlib.sha256(f.read()).hexdigest()}  {n}")
    with open(os.path.join(out, "summary.txt"), "w", encoding="utf-8", newline="\n") as f:
        f.write("\n".join(lines) + "\n")
    print("\n".join(lines))


def compare(a, b):
    names = sorted({n for d in (a, b) for n in os.listdir(d) if n.endswith((".lua", ".ljbc"))})
    bad = 0
    for n in names:
        pa, pb = os.path.join(a, n), os.path.join(b, n)
        if not (os.path.isfile(pa) and os.path.isfile(pb)):
            print(f"只有一边有：{n}")
            bad += 1
            continue
        with open(pa, "rb") as fa, open(pb, "rb") as fb:
            da, db = fa.read(), fb.read()
        if da == db:
            print(f"一样：{n}")
        else:
            bad += 1
            print(f"不一样：{n}（{len(da)} -> {len(db)} 字节）")
    print("全部一样" if not bad else f"{bad} 个不一样")
    return 1 if bad else 0


def main():
    args = sys.argv[1:]

    def opt(name):
        if name in args:
            i = args.index(name)
            v = args[i + 1]
            del args[i:i + 2]
            return v
        return None

    luajit, base = opt("--luajit"), opt("--base")
    if len(args) == 2 and args[0] == "run":
        run(args[1], find_luajit(luajit), find_base(base))
        return 0
    if len(args) == 3 and args[0] == "compare":
        return compare(args[1], args[2])
    print(__doc__)
    return 2


if __name__ == "__main__":
    raise SystemExit(main())
