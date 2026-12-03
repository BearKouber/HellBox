r"""查自留全数据版的私有内容有没有漏进公开的地方（2026-12-03）。

    python tools\private_leak_check.py              查仓库：git 管着的文件 + 准备提交的新文件，以及 main / dev 两个分支
    python tools\private_leak_check.py <文件夹>      查打好的发行包（make_exe 发行版打完自动跑）

每个私有文件按自己的标记查（magazines_max 在公开的 weapon_fields.json 里本来就有，所以不能全仓库搜一个词）：
    ai/strat_fields.json           含 "magazines_max" / "@damage"（公开版里本来就有 263 个 "@gameobjects 路径，不算）
    mod/src/strat_params.lua       含 magazines_max
    hellbox/pages/strat_editor.py  含 def common_mult（编译后的 .pyc 里含 common_mult）
    tools/strat_fields.py          文件存在就算漏
    private/ 文件夹                存在就算漏（开发者包才有）
还查：本地的发行 zip 有没有被 git 管着。有漏的话退出码 1。
"""
import os
import subprocess
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

RULES = {
    "ai/strat_fields.json": (b'"magazines_max"', b'"@damage"'),
    "mod/src/strat_params.lua": (b"magazines_max",),
    "hellbox/pages/strat_editor.py": (b"def common_mult",),
    "hellbox/pages/strat_editor.pyc": (b"common_mult",),
}
MUST_NOT_EXIST = ("tools/strat_fields.py", "private")


def check_blob(rel, data):
    return [m.decode() for m in RULES.get(rel, ()) if m in data]


def check_folder(top):
    bad = []
    for d, dirs, files in os.walk(top):
        for name in dirs + files:
            full = os.path.join(d, name)
            rel = os.path.relpath(full, top).replace(os.sep, "/")
            # 发行包里文件在 app/ 或 mod/ 下面一层，按结尾匹配
            for must in MUST_NOT_EXIST:
                if rel == must or rel.endswith("/" + must):
                    bad.append(f"{rel}：这个不该在发行包里")
            for key in RULES:
                if (rel == key or rel.endswith("/" + key)) and os.path.isfile(full):
                    with open(full, "rb") as f:
                        hits = check_blob(key, f.read())
                    if hits:
                        bad.append(f"{rel}：含私有标记 {', '.join(hits)}")
            if name.lower().endswith(".zip") and os.path.isfile(full):
                bad.append(f"{rel}：发行包里不该再套 zip")
    return bad


def git(*args):
    return subprocess.run(["git", "-C", ROOT, *args], capture_output=True, check=True).stdout


def check_repo():
    bad = []
    tracked = git("ls-files", "-z", "--cached", "--others", "--exclude-standard").decode("utf-8").split("\0")
    for rel in filter(None, tracked):
        p = os.path.join(ROOT, rel)
        if rel in MUST_NOT_EXIST or rel.startswith("private/"):
            bad.append(f"工作区 {rel}：不该进仓库")
        if rel.lower().endswith(".zip"):
            bad.append(f"工作区 {rel}：zip 不该进仓库")
        if rel in RULES and os.path.isfile(p):
            with open(p, "rb") as f:
                hits = check_blob(rel, f.read())
            if hits:
                bad.append(f"工作区 {rel}：含私有标记 {', '.join(hits)}")
    for ref in ("main", "dev", "HEAD"):
        try:
            names = git("ls-tree", "-r", "--name-only", "-z", ref).decode("utf-8").split("\0")
        except subprocess.CalledProcessError:
            continue
        for rel in filter(None, names):
            if rel in MUST_NOT_EXIST or rel.startswith("private/") or rel.lower().endswith(".zip"):
                bad.append(f"分支 {ref} 里有 {rel}")
            if rel in RULES:
                hits = check_blob(rel, git("show", f"{ref}:{rel}"))
                if hits:
                    bad.append(f"分支 {ref} 的 {rel}：含私有标记 {', '.join(hits)}")
    return bad


def main():
    if len(sys.argv) == 2:
        bad = check_folder(os.path.abspath(sys.argv[1]))
    elif len(sys.argv) == 1:
        bad = check_repo()
    else:
        print(__doc__)
        return 2
    for b in bad:
        print("漏了：" + b)
    print("没有发现私有内容" if not bad else f"发现 {len(bad)} 处，不能发布 / 推送")
    return 1 if bad else 0


if __name__ == "__main__":
    raise SystemExit(main())
