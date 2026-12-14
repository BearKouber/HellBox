r"""
HellBox 防回归总门禁 & 共享 Hook 影响面扫描器。

用途：
  1. 修改任何 mod/src/*.lua 或 mod/hop/*.lua 前后，扫描 git diff 涉及的原版共享 Hook 点，
     自动列出全仓库还有哪些其他模块也在 Hook 同一个类/方法，防止改 A 坏 B；
  2. 强制拦截在常驻模块中全局覆写高频引擎 C API（Unit.get_data / has_data / is_a / alive）；
  3. 一键串跑核心 Python 静态检查 + 全部关键 Lua 回归测试 + LuaJIT 2.0 字节码编译检查；
  4. 被 hellbox/make_exe.py 在打包前默认调用（紧急调试可传 --skip-gate）。

常用命令（在仓库根目录运行）：
  .\.venv\Scripts\python.exe tools\regression_gate.py
  .\.venv\Scripts\python.exe tools\regression_gate.py --impact-only
  .\.venv\Scripts\python.exe tools\regression_gate.py --luajit ".work\HellBox-music-test\HellBox\tools\luajit-2.0"
"""
from __future__ import annotations

import argparse
import glob
import os
import re
import subprocess
import sys
import tempfile
import time
from collections import defaultdict

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

# 原版高风险共享类名前缀/精准名（用于从 Lua 源码中识别真实挂钩点）
VANILLA_CLASS_RE = re.compile(
    r"^(?:"
    r"CharacterState[A-Za-z0-9_]*|"
    r"CharacterSubstate[A-Za-z0-9_]*|"
    r"StateGame|StateMenu|StateLoading|StateIntro|"
    r"SpawnManager|MissionManager|ExplosionManager|CameraManager|WorldManager|"
    r"EntitySpawner|PlayerManager|NetworkRouter|GameSession|LoadoutSettings|"
    r"LuaSettingsManager|Provinggrounds[A-Za-z0-9_]*|HdGui|Gui|Hud[A-Za-z0-9_]*|"
    r"[A-Z][A-Za-z0-9_]*Component"
    r")$"
)

# 严禁在常驻模块中全局覆写的高频引擎 C API（仅按需装卸的 netplay.lua 豁免）
FORBIDDEN_GLOBAL_UNIT_RE = re.compile(
    r"^\s*(?:Unit|rawset\s*\(\s*Unit\s*,)\s*(?:\.\s*(get_data|has_data|is_a|alive)\s*=|\s*[\"'](get_data|has_data|is_a|alive)[\"']\s*,)",
    re.MULTILINE,
)

# 提取 Hook 目标的正则集合
HOOK_PATTERNS = [
    # wrap("ClassName", "method", ...) / wrap_reload_state("ClassName", ...)
    re.compile(r'\bwrap(?:_[a-z0-9_]+)?\s*\(\s*["\']([A-Z][A-Za-z0-9_]*)["\']\s*(?:,\s*["\']([a-zA-Z0-9_]+)["\'])?'),
    # box_mod_wrap(ClassName)
    re.compile(r'\bbox_mod_wrap\s*\(\s*([A-Z][A-Za-z0-9_]*)\s*\)'),
    # ClassName.method = function / function ClassName.method / function ClassName:method
    re.compile(r'\b([A-Z][A-Za-z0-9_]*)\s*[.:]\s*([a-zA-Z0-9_]+)\s*=\s*function\b'),
    re.compile(r'\bfunction\s+([A-Z][A-Za-z0-9_]*)\s*[.:]\s*([a-zA-Z0-9_]+)\s*\('),
    # rawget(_G, "ClassName")（在包含 hook/wrap 逻辑的文件中引用原版类）
    re.compile(r'\brawget\s*\(\s*_G\s*,\s*["\']([A-Z][A-Za-z0-9_]*)["\']\s*\)'),
]

# 默认核心回归 Lua 测试（按优先级排序，全部毫秒～秒级完成）
CORE_LUA_TESTS = [
    "tools/qol_and_hop_check.lua",
    "tools/custom_modifiers_check.lua",
    "tools/replay_modifiers_check.lua",
    "tools/better_gear_split_check.lua",
    "tools/hellbox_bus_check.lua",
    "tools/hellbox_alive_check.lua",
    "tools/custom_perks_check.lua",
    "tools/replay_hooks_check.lua",
]

# 额外 Python 静态检查
CORE_PY_CHECKS = [
    "tools/import_order_check.py",
    "tools/i18n_check.py",
    "tools/private_leak_check.py",
]


def _rel(path: str) -> str:
    return os.path.relpath(path, ROOT).replace("\\", "/")


def find_luajit(hint: str | None = None) -> str | None:
    """按优先级自动定位可用的 LuaJIT 2.0 可执行文件。"""
    candidates: list[str] = []
    if hint:
        h = os.path.abspath(hint)
        if os.path.isfile(h):
            candidates.append(h)
        else:
            candidates.append(os.path.join(h, "src", "luajit.exe"))
            candidates.append(os.path.join(h, "luajit.exe"))
    candidates.extend([
        os.path.join(ROOT, "tools", "luajit-2.0", "src", "luajit.exe"),
        os.path.join(ROOT, ".work", "hellbox-public", "HellBox", "tools", "luajit-2.0", "src", "luajit.exe"),
    ])
    for hit in sorted(glob.glob(os.path.join(ROOT, ".work", "*", "HellBox", "tools", "luajit-2.0", "src", "luajit.exe"))):
        candidates.append(hit)
    for c in candidates:
        if os.path.isfile(c):
            return c
    return None


def _strip_lua_comments(text: str) -> str:
    # 去掉单行注释（保留行结构，避免注释里的示例代码触发误报）
    return re.sub(r"--[^\r\n]*", "", text)


def extract_hooks_from_text(raw: str) -> set[str]:
    code = _strip_lua_comments(raw)
    symbols: set[str] = set()
    for pat in HOOK_PATTERNS:
        for m in pat.finditer(code):
            cls = m.group(1)
            if not VANILLA_CLASS_RE.match(cls):
                continue
            symbols.add(cls)
            if m.lastindex and m.lastindex >= 2 and m.group(2):
                symbols.add(f"{cls}.{m.group(2)}")
    return symbols


def extract_hooks_from_file(path: str) -> tuple[set[str], list[str]]:
    """返回 (hooked_classes_and_methods, forbidden_unit_overrides)。"""
    with open(path, encoding="utf-8", errors="replace") as f:
        raw = f.read()
    code = _strip_lua_comments(raw)
    symbols = extract_hooks_from_text(raw)

    # 检查是否违规覆写了全局 Unit.*
    forbidden: list[str] = []
    rel = _rel(path)
    if rel != "mod/src/netplay.lua":
        for m in FORBIDDEN_GLOBAL_UNIT_RE.finditer(code):
            fn = m.group(1) or m.group(2)
            forbidden.append(f"Unit.{fn}")
    return symbols, forbidden


def extract_diff_hooks(rel: str, full_symbols: set[str]) -> set[str]:
    """优先从 git diff（含前后 25 行上下文）提取本次真正碰到的原版 Hook 类，避免大文件刷屏；新文件回退全文件。"""
    try:
        r = subprocess.run(
            ["git", "diff", "HEAD", "-U25", "--", rel],
            cwd=ROOT,
            capture_output=True,
            text=True,
            encoding="utf-8",
            errors="replace",
            check=False,
        )
    except OSError:
        return full_symbols
    if r.returncode != 0 or not r.stdout.strip():
        return full_symbols
    hunk_lines = [ln[1:] for ln in r.stdout.splitlines() if ln.startswith(("+", "-", " ")) and not ln.startswith(("+++", "---"))]
    diff_syms = extract_hooks_from_text("\n".join(hunk_lines))
    return diff_syms if diff_syms else full_symbols


def collect_all_lua_mod_files() -> list[str]:
    files: list[str] = []
    for sub in ("mod/src/*.lua", "mod/hop/*.lua"):
        files.extend(sorted(glob.glob(os.path.join(ROOT, sub))))
    return files


def get_modified_lua_files(explicit_files: list[str] | None = None) -> list[str]:
    if explicit_files:
        out = []
        for p in explicit_files:
            ap = os.path.abspath(p)
            if os.path.isfile(ap) and ap.endswith(".lua"):
                out.append(ap)
        return out
    try:
        r = subprocess.run(
            ["git", "status", "--porcelain"],
            cwd=ROOT,
            capture_output=True,
            text=True,
            check=False,
        )
    except OSError:
        return []
    out: list[str] = []
    for ln in r.stdout.splitlines():
        if len(ln) < 4:
            continue
        rel = ln[3:].strip().strip('"')
        if " -> " in rel:
            rel = rel.split(" -> ", 1)[1].strip().strip('"')
        if (rel.startswith("mod/src/") or rel.startswith("mod/hop/")) and rel.endswith(".lua"):
            ap = os.path.join(ROOT, rel)
            if os.path.isfile(ap):
                out.append(ap)
    return sorted(set(out))


def run_impact_scan(explicit_files: list[str] | None = None) -> bool:
    """扫描共享 Hook 影响面并检查全局 Unit.* 红线。返回 True 表示红线通过。"""
    all_files = collect_all_lua_mod_files()
    symbol_to_files: dict[str, set[str]] = defaultdict(set)
    file_to_symbols: dict[str, set[str]] = {}
    forbidden_hits: list[tuple[str, list[str]]] = []

    for f in all_files:
        rel = _rel(f)
        syms, forb = extract_hooks_from_file(f)
        file_to_symbols[rel] = syms
        for s in syms:
            symbol_to_files[s].add(rel)
        if forb:
            forbidden_hits.append((rel, sorted(set(forb))))

    if forbidden_hits:
        print("[FAIL] 检测到违反性能红线的全局 Unit.* 覆写（禁止在常驻模块中覆写引擎高频 C API）：")
        for rel, fns in forbidden_hits:
            print(f"  - {rel}: {', '.join(fns)}")
        return False

    modified = [_rel(p) for p in get_modified_lua_files(explicit_files)]
    if not modified:
        print("[IMPACT] 当前无改动的 mod/src 或 mod/hop Lua 文件（全局 Unit.* 红线检查通过）。")
        return True

    print(f"[IMPACT] 共享 Hook 影响面扫描（本次改动 {len(modified)} 个 Lua 文件，仅按改动 hunk 精准匹配）：")
    shared_count = 0
    # 仅按类粒度汇总高信号冲突，避免把同一类的 10 个方法拆成 10 条刷屏
    cls_to_mod: dict[str, set[str]] = defaultdict(set)
    for rel in modified:
        touched = file_to_symbols.get(rel, set()) if explicit_files else extract_diff_hooks(rel, file_to_symbols.get(rel, set()))
        for s in touched:
            if "." not in s and s != "WorldManager":
                cls_to_mod[s].add(rel)

    for cls in sorted(cls_to_mod):
        others = sorted(symbol_to_files[cls] - set(modified))
        if not others:
            continue
        shared_count += 1
        print(f"  * {cls}")
        print(f"      本次改动: {', '.join(sorted(cls_to_mod[cls]))}")
        print(f"      共存模块: {', '.join(others)}")

    if shared_count == 0:
        print("  （本次改动的原版 Hook 点没有与其他模块共享冲突）")
    else:
        print(f"  -> 共检测到 {shared_count} 个共享原版 Hook 类，请确认未破坏上述共存模块逻辑。")
    return True


def run_step(label: str, cmd: list[str], cwd: str | None = None) -> bool:
    t0 = time.perf_counter()
    r = subprocess.run(cmd, cwd=cwd or ROOT, capture_output=True, text=True, encoding="utf-8", errors="replace")
    dt = time.perf_counter() - t0
    if r.returncode == 0:
        print(f"  [PASS] {label} ({dt:.2f}s)")
        return True
    print(f"  [FAIL] {label} (exit={r.returncode}, {dt:.2f}s)")
    if r.stdout.strip():
        print("    --- stdout ---")
        for ln in r.stdout.strip().splitlines()[-25:]:
            print("    " + ln)
    if r.stderr.strip():
        print("    --- stderr ---")
        for ln in r.stderr.strip().splitlines()[-25:]:
            print("    " + ln)
    return False


def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser(description="HellBox 防回归总门禁 & 共享 Hook 影响面扫描")
    ap.add_argument("--impact-only", action="store_true", help="只运行共享 Hook 影响面扫描与红线检查")
    ap.add_argument("--files", nargs="*", help="指定扫描的 Lua 文件（默认读取 git status 改动文件）")
    ap.add_argument("--luajit", default=None, help="LuaJIT 2.0 目录或 luajit.exe 路径")
    ap.add_argument("--skip-compile", action="store_true", help="跳过 core_compile_check.py（仅做快速单测）")
    args = ap.parse_args(argv)

    t_start = time.perf_counter()
    ok = run_impact_scan(args.files)
    if args.impact_only:
        return 0 if ok else 1

    print("\n[GATE] 运行 Python 静态检查：")
    for script in CORE_PY_CHECKS:
        full = os.path.join(ROOT, script)
        if os.path.isfile(full):
            if not run_step(script, [sys.executable, full]):
                ok = False

    luajit = find_luajit(args.luajit)
    if not luajit:
        print("\n[FAIL] 未找到 LuaJIT 2.0（luajit.exe），请用 --luajit 指定路径。")
        return 1

    print(f"\n[GATE] 运行核心 Lua 回归测试（LuaJIT: {_rel(luajit) if luajit.startswith(ROOT) else luajit}）：")
    for script in CORE_LUA_TESTS:
        full = os.path.join(ROOT, script)
        if os.path.isfile(full):
            if not run_step(script, [luajit, full]):
                ok = False

    if not args.skip_compile:
        appdata = os.environ.get("APPDATA", "")
        has_base = any(
            os.path.isfile(p)
            for p in (
                os.path.join(ROOT, "mod", "backup", "9e13b2414b41b842"),
                os.path.join(appdata, "Arrowhead", "Helldivers", "hellbox", "backup", "9e13b2414b41b842"),
            )
        )
        if has_base:
            print("\n[GATE] 运行核心脚本字节码编译检查：")
            tmp_dir = os.path.join(tempfile.gettempdir(), "hb_regression_compile")
            if not run_step(
                "tools/core_compile_check.py",
                [sys.executable, os.path.join(ROOT, "tools", "core_compile_check.py"), "run", tmp_dir, "--luajit", luajit],
            ):
                ok = False
        else:
            print("\n[GATE] 无原版 9e13 备份（如 CI 环境），改为逐文件 LuaJIT 2.0 语法/200-local 编译校验：")
            tmp_out = os.path.join(tempfile.gettempdir(), "hb_syntax_check.ljbc")
            # LuaJIT 2.0 -b 需在 luajit.exe 同级 src 目录（含 jit/bcsave.lua）下运行
            lj_dir = os.path.dirname(os.path.abspath(luajit))
            for f in collect_all_lua_mod_files():
                if not run_step(f"luajit -b {_rel(f)}", [luajit, "-b", os.path.abspath(f), tmp_out], cwd=lj_dir):
                    ok = False
                    break

    total = time.perf_counter() - t_start
    if ok:
        print(f"\n[GATE PASS] 全部防回归检查通过（总耗时 {total:.2f}s）")
        return 0
    print(f"\n[GATE FAIL] 存在未通过的防回归检查（总耗时 {total:.2f}s），已拦截。")
    return 1


if __name__ == "__main__":
    raise SystemExit(main())
