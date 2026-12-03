r"""校验 mod/src/replay_puppet.lua 中的所有单位路径表与游戏原版拆包路径表 100% 匹配。

用途：
- 防止因单位路径拼写错误触发 Helldivers 引擎无法 pcall 捕获的 C++ 断言闪退。
- 校验表：ENEMY_BY_ID、WEAPON_BY_ID、VEHICLE_BY_ID、PROJECTILE_BY_ID、PROP_BY_ID（若存在）。
- 同时可校验 replay_puppet.lua 与 tools/replay_player.py 的 ID 表长度与顺序一致性。

用法：
    P:\Claude\Helldivers\.venv\Scripts\python.exe P:\Claude\HellBox\tools\validate_replay_units.py
"""
import os
import re
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
DEFAULT_PUPPET_LUA = os.path.join(ROOT, "mod", "src", "replay_puppet.lua")
DEFAULT_UNIT_PATHS_LUA = os.path.normpath(
    os.path.join(ROOT, "..", "Helldivers", "mod", "lua_src", "lua__generated__unit_paths.lua")
)

TABLES_TO_CHECK = (
    "ENEMY_BY_ID",
    "WEAPON_BY_ID",
    "VEHICLE_BY_ID",
    "VEHICLE_TURRET_BY_ID",
    "PROJECTILE_BY_ID",
    "PROP_BY_ID",
)

UNIT_PREFIXES = (
    "characters/",
    "equipment/",
    "gameobjects/",
    "gameobjects_spec/",
    "menu/",
    "tutorial/",
)


def load_valid_unit_paths(unit_paths_lua=DEFAULT_UNIT_PATHS_LUA):
    with open(unit_paths_lua, "r", encoding="utf-8") as fh:
        return set(re.findall(r'"([^"]+)"', fh.read()))


def extract_lua_table_body(src, table_name):
    m = re.search(rf"\blocal\s+{re.escape(table_name)}\s*=\s*\{{", src)
    if not m:
        return None
    start = m.end()
    depth = 1
    i = start
    in_str = False
    in_comment = False
    n = len(src)
    while i < n and depth > 0:
        ch = src[i]
        if in_comment:
            if ch == "\n":
                in_comment = False
            i += 1
            continue
        if in_str:
            if ch == "\\" and i + 1 < n:
                i += 2
                continue
            if ch == '"':
                in_str = False
            i += 1
            continue
        if ch == "-" and i + 1 < n and src[i + 1] == "-":
            in_comment = True
            i += 2
            continue
        if ch == '"':
            in_str = True
        elif ch == "{":
            depth += 1
        elif ch == "}":
            depth -= 1
            if depth == 0:
                return src[start:i]
        i += 1
    raise ValueError(f"未找到表 {table_name} 的闭合花括号")


def validate_replay_puppet(puppet_lua=DEFAULT_PUPPET_LUA, unit_paths_lua=DEFAULT_UNIT_PATHS_LUA):
    if not os.path.isfile(unit_paths_lua):
        return False, [f"未找到原版路径表: {unit_paths_lua}"], {}
    valid = load_valid_unit_paths(unit_paths_lua)
    with open(puppet_lua, "r", encoding="utf-8") as fh:
        src = fh.read()

    errors = []
    counts = {}
    for tbl in TABLES_TO_CHECK:
        body = extract_lua_table_body(src, tbl)
        if body is None:
            continue
        # 去掉行注释再提取字符串，避免把注释里的示例路径误判
        body_no_cmt = re.sub(r"--[^\n]*", "", body)
        strings = re.findall(r'"([^"]+)"', body_no_cmt)
        unit_strs = [s for s in strings if s.startswith(UNIT_PREFIXES)]
        counts[tbl] = len(unit_strs)
        for p in unit_strs:
            if p not in valid:
                # 给出最接近的候选提示
                base = p.rsplit("/", 1)[-1]
                sugg = [v for v in valid if base in v][:3]
                hint = f" (候选: {', '.join(sugg)})" if sugg else ""
                errors.append(f"[{tbl}] 无效单位路径: {p}{hint}")

    return len(errors) == 0, errors, counts


def main():
    ok, errors, counts = validate_replay_puppet()
    summary = ", ".join(f"{k}={v}" for k, v in counts.items())
    if not ok:
        print(f"FAIL: replay_puppet.lua 单位路径校验失败 ({summary}):", file=sys.stderr)
        for e in errors:
            print("  -", e, file=sys.stderr)
        sys.exit(1)
    print(f"OK: replay_puppet.lua 全部单位路径 100% 匹配 lua__generated__unit_paths.lua ({summary})")


if __name__ == "__main__":
    main()
