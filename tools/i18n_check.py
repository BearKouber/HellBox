r"""中英文对照表自检：扫一遍界面代码，检查 lang_en.json 缺没缺词条、占位符 {0}/{1} 对不对得上、有没有漏包 tr()/T() 的中文 f-string。

    python tools\i18n_check.py           # 查发行版玩家看得到的页面和公共模块
    python tools\i18n_check.py --all     # 连开发者工坊页一起查
    python tools\i18n_check.py --dump <json路径>  # 把缺的词条导出成 JSON，方便补翻译
"""
import ast
import json
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
LANG_FILE = os.path.join(ROOT, "hellbox", "lang_en.json")

PUBLIC_FILES = [
    "hellbox/app.py",
    "hellbox/ui.py",
    "hellbox/updater.py",
    "hellbox/pages/about.py",
    "hellbox/pages/base.py",
    "hellbox/pages/character.py",
    "hellbox/pages/cursor.py",
    "hellbox/pages/custom_modifiers.py",
    "hellbox/pages/data_blocks.py",
    "hellbox/pages/display.py",
    "hellbox/pages/hard.py",
    "hellbox/pages/hop_rows.py",
    "hellbox/pages/map_picker.py",
    "hellbox/pages/mod.py",
    "hellbox/pages/mod_registry.py",
    "hellbox/pages/modifier_dialogs.py",
    "hellbox/pages/multi.py",
    "hellbox/pages/music.py",
    "hellbox/pages/names.py",
    "hellbox/pages/options_widgets.py",
    "hellbox/pages/perf.py",
    "hellbox/pages/play.py",
    "hellbox/pages/play_modes.py",
    "hellbox/pages/profile_feed.py",
    "hellbox/pages/quick.py",
    "hellbox/pages/random_gameplay.py",
    "hellbox/pages/record.py",
    "hellbox/pages/results.py",
    "hellbox/pages/strong.py",
    "hellbox/pages/training.py",
    "hellbox/pages/training_slots.py",
    "hellbox/pages/voice.py",
]

DEV_FILES = [
    "hellbox/pages/bindings_editor.py",
    "hellbox/pages/data_page.py",
    "hellbox/pages/edit_util.py",
    "hellbox/pages/enemy_editor.py",
    "hellbox/pages/feature_cards_widget.py",
    "hellbox/pages/logs.py",
    "hellbox/pages/mechanics_editor.py",
    "hellbox/pages/player_editor.py",
    "hellbox/pages/rules_editor.py",
    "hellbox/pages/spawn.py",
    "hellbox/pages/strat_editor.py",
    "hellbox/pages/weapon_editor.py",
    "hellbox/pages/world_editor.py",
]

ZH_RE = re.compile(r"[\u4e00-\u9fff]")
PH_RE = re.compile(r"\{[^{}]*\}")
LOG_ATTRS = {"info", "warn", "error", "debug", "exception", "write"}

# 明确不用翻的常量（人名、搜索关键词、底层正则/解析字面量等）
IGNORE_LITERALS = {
    "hellbox/pages/about.py": {
        "91、HalfSugar、吃大份、K-ON!、Kent、QiQi、Lhgrzr、Six、深海のひとつ星、鬼鬼、Oct0pu5、Chis303、三九 - 塔达林高阶领主、金蒲公英、跑起来！、feng-ye、zz_pleia、Hardmod高难插件生化人、Asyralle、BJ",
    },
}

# 允许的动态拼接 f-string（所有展开结果本身已在 lang_en.json 里校验）
ALLOW_FSTRINGS = {
    ("hellbox/pages/play_modes.py", 'f"{DIFF_NAMES.get(diff, diff)}难度"'),
}


def load_lang_with_dups():
    dups = []

    def hook(pairs):
        d = {}
        for k, v in pairs:
            if k in d:
                dups.append(k)
            d[k] = v
        return d

    with open(LANG_FILE, encoding="utf-8") as f:
        data = json.load(f, object_pairs_hook=hook)
    return data, dups


def load_dynamic_en():
    """与 hellbox/i18n.py 同步：把 ai/*.json 里自带英文名的怪 / 武器 / 战备也算作已翻译。"""
    en = {}

    def load_ai(name):
        p = os.path.join(ROOT, "ai", name)
        if not os.path.isfile(p):
            return {}
        try:
            with open(p, encoding="utf-8") as f:
                return json.load(f)
        except (OSError, ValueError):
            return {}

    for info in (load_ai("drill_monsters.json").get("races") or {}).values():
        for u in info.get("units") or []:
            if u.get("en"):
                for zh in (u.get("zh"), u.get("nick")):
                    if zh:
                        en.setdefault(zh, u["en"])
    for w in (load_ai("weapon_fields.json").get("weapons") or {}).values():
        if w.get("zh") and w.get("en"):
            en.setdefault(w["zh"], w["en"])
        for zh, e2 in zip(w.get("upgrades") or [], w.get("upgrades_en") or []):
            if zh and e2:
                en.setdefault(zh, e2)
    for s in (load_ai("strat_fields.json").get("strats") or {}).values():
        if s.get("zh") and s.get("en"):
            en.setdefault(s["zh"], s["en"])
            en.setdefault(f"{s['zh']}（{s['en']}）", s["en"])
    for u in (load_ai("enemy_fields.json").get("units") or {}).values():
        if u.get("zh") and u.get("en"):
            en.setdefault(u["zh"], u["en"])
    return en


def _is_docstring(parents, node):
    par = parents.get(node)
    if not isinstance(par, ast.Expr):
        return False
    gp = parents.get(par)
    if isinstance(gp, (ast.Module, ast.ClassDef, ast.FunctionDef, ast.AsyncFunctionDef)):
        return bool(gp.body) and gp.body[0] is par
    return False


def _in_log_call(parents, node):
    cur = parents.get(node)
    for _ in range(4):
        if isinstance(cur, ast.Call):
            fn = cur.func
            if isinstance(fn, ast.Attribute) and fn.attr in LOG_ATTRS:
                return True
            if isinstance(fn, ast.Name) and fn.id in ("print",):
                return True
        cur = parents.get(cur)
        if cur is None:
            break
    return False


def _is_search_tags_value(parents, node):
    """mod_registry.py 里卡片的 "tags" 字段是拼音+中文搜索关键词，不显示给玩家。"""
    par = parents.get(node)
    if isinstance(par, ast.Dict):
        for k, v in zip(par.keys, par.values):
            if v is node and isinstance(k, ast.Constant) and k.value == "tags":
                return True
    return False


def _is_translated(s, table):
    if s in table:
        return True
    if "\n" in s:
        lines = s.split("\n")
        if all((not ln or not ZH_RE.search(ln) or ln in table) for ln in lines):
            return True
    return False


def scan_files(files, table):
    missing = []
    seen = set()
    bad_fstrings = []

    for rel in files:
        full = os.path.join(ROOT, rel.replace("/", os.sep))
        if not os.path.isfile(full):
            continue
        src = open(full, encoding="utf-8").read()
        tree = ast.parse(src, filename=rel)
        parents = {}
        for parent in ast.walk(tree):
            for child in ast.iter_child_nodes(parent):
                parents[child] = parent

        ignored = IGNORE_LITERALS.get(rel, set())

        for node in ast.walk(tree):
            if isinstance(node, ast.JoinedStr):
                has_zh = any(
                    isinstance(v, ast.Constant) and isinstance(v.value, str) and ZH_RE.search(v.value)
                    for v in node.values
                )
                if not has_zh or _in_log_call(parents, node):
                    continue
                seg = (ast.get_source_segment(src, node) or "").replace("\n", " ")
                if (rel, seg) in ALLOW_FSTRINGS:
                    continue
                bad_fstrings.append((rel, node.lineno, seg))
                continue

            if isinstance(node, ast.Constant) and isinstance(node.value, str):
                s = node.value
                if not ZH_RE.search(s):
                    continue
                if isinstance(parents.get(node), ast.JoinedStr):
                    continue
                if _is_docstring(parents, node) or _in_log_call(parents, node):
                    continue
                if rel == "hellbox/pages/mod_registry.py" and _is_search_tags_value(parents, node):
                    continue
                if s in ignored:
                    continue
                if _is_translated(s, table):
                    continue
                if s not in seen:
                    seen.add(s)
                    missing.append({"file": rel, "line": node.lineno, "zh": s})

    return missing, bad_fstrings


def check_placeholders(lang_data):
    bad = []
    for k, v in lang_data.items():
        if not isinstance(v, str):
            bad.append((k, v, "value not str"))
            continue
        pk = sorted(PH_RE.findall(k))
        pv = sorted(PH_RE.findall(v))
        if pk != pv:
            bad.append((k, v, f"{pk} != {pv}"))
    return bad


def main():
    args = sys.argv[1:]
    include_all = "--all" in args
    dump_path = None
    if "--dump" in args:
        idx = args.index("--dump")
        if idx + 1 >= len(args):
            print("error: --dump requires a path", file=sys.stderr)
            return 2
        dump_path = args[idx + 1]

    lang_data, dups = load_lang_with_dups()
    table = dict(lang_data)
    for k, v in list(table.items()):
        if k.startswith("\n"):
            table.setdefault(k.lstrip("\n"), v.lstrip("\n"))
    for k, v in load_dynamic_en().items():
        table.setdefault(k, v)

    files = list(PUBLIC_FILES) + (list(DEV_FILES) if include_all else [])
    missing, bad_fstrings = scan_files(files, table)
    ph_bad = check_placeholders(lang_data)

    if dump_path:
        with open(dump_path, "w", encoding="utf-8", newline="\n") as f:
            json.dump(missing, f, ensure_ascii=False, indent=2)
            f.write("\n")

    print(f"lang_en.json entries: {len(lang_data)} (duplicates: {len(dups)}, placeholder mismatches: {len(ph_bad)})")
    print(f"scanned files: {len(files)} ({'public+dev' if include_all else 'public'})")
    print(f"missing translations: {len(missing)}, unwrapped Chinese f-strings: {len(bad_fstrings)}")

    if dups:
        print("\n[DUPLICATE KEYS]")
        for k in dups[:20]:
            print(f"  {k!r}")
    if ph_bad:
        print("\n[PLACEHOLDER MISMATCHES]")
        for k, v, msg in ph_bad[:20]:
            print(f"  {msg}: {k!r} -> {v!r}")
    if bad_fstrings:
        print("\n[UNWRAPPED CHINESE F-STRINGS]")
        for rel, ln, seg in bad_fstrings[:30]:
            print(f"  {rel}:{ln}: {seg}")
    if missing:
        print("\n[MISSING TRANSLATIONS (first 30)]")
        for m in missing[:30]:
            print(f"  {m['file']}:{m['line']}: {m['zh']!r}")

    return 1 if (dups or ph_bad or bad_fstrings or missing) else 0


if __name__ == "__main__":
    sys.exit(main())
