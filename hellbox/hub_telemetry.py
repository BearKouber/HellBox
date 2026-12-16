"""HellBox 社区热度排行榜匿名自动上报模块（事件驱动 + 5 层防重发熔断保护）。

职责：
1. 每打完一局正常对局（非训练场、时长 >= 5 分钟、非中断/导入战绩），自动抓取当场启用的
   修正参数卡片（房主读取本地启用卡；客机读取同步到的房主卡）与开启的内置功能开关，
   生成全队一致的 match_fingerprint，加入本地持久化队列。
2. 后台单飞守护线程异步上报到 https://hellbox.auroraascent.cyou/api/telemetry/report：
   - 3~15 秒随机延迟抖动，削平同局结算瞬时并发尖峰；
   - 单飞互斥锁，全客户端同时最多 1 个在飞请求；
   - 收到 200 / 400 / 413 立刻出队，绝不死循环重发；
   - 网络失败严格按 2 分钟 -> 10 分钟 -> 30 分钟指数退避，失败 3 次或超过 48 小时自动丢弃；
   - 遇到 429 或连续 2 次网络故障触发 30 分钟全局冷却熔断；
   - 队列硬上限 20 条，单次请求超时 5 秒，断网静默跳过，绝不卡顿 UI 或游戏。
"""
from __future__ import annotations

import hashlib
import json
import os
import random
import sys
import threading
import time
import urllib.error
import urllib.request
from datetime import datetime
from pathlib import Path
from typing import Any

import logbook

HUB_URL = "https://hellbox.auroraascent.cyou"
DEFAULT_ENDPOINT = f"{HUB_URL}/api/telemetry/report"

STATE_DIR = Path(os.getenv("LOCALAPPDATA") or Path.home()) / "HellBox"
STATE_FILE = STATE_DIR / "hub_telemetry.json"

MIN_MATCH_SECONDS = 300  # 2026-12-03 用户定：5 分钟以上的对局才上传
MAX_QUEUE_ITEMS = 20
MAX_BATCH_SIZE = 10
MAX_SEEN_IDS = 300
MAX_ATTEMPTS = 3
MAX_AGE_SECONDS = 48 * 3600
REQUEST_TIMEOUT_SEC = 5.0
JITTER_RANGE_SEC = (3.0, 15.0)
BACKOFF_STEPS_SEC = (120, 600, 1800)  # 2min -> 10min -> 30min
COOLDOWN_SEC = 1800  # 30min circuit breaker

_STATE_LOCK = threading.Lock()
_SEND_LOCK = threading.Lock()


def _default_state() -> dict[str, Any]:
    return {
        "enabled": True,  # 2026-12-05 用户定：默认开启匿名上传（只上传修正参数做玩法排行榜），可在「关于」页关闭
        "no_remind": False,
        "no_remind_version": "",  # 2026-12-17 用户定：每次发新版自动刷新「不再提醒」，需在新版重新勾选
        "last_prompt_date": "",  # YYYY-MM-DD：未勾「不再提醒」时每天最多提醒一次
        "last_prompt_version": "",
        "endpoint": DEFAULT_ENDPOINT,
        "baseline_epoch": 0,
        "seen_ids": [],
        "queue": [],
        "cooldown_until": 0.0,
        "consecutive_failures": 0,
        "last_success_at": 0.0,
    }


def load_state(path: Path | None = None) -> dict[str, Any]:
    p = path or STATE_FILE
    try:
        raw = json.loads(p.read_text(encoding="utf-8"))
        if not isinstance(raw, dict):
            raw = {}
    except (FileNotFoundError, ValueError, OSError):
        raw = {}
    st = _default_state()
    st.update({k: raw[k] for k in st if k in raw})
    if not isinstance(st["seen_ids"], list):
        st["seen_ids"] = []
    if not isinstance(st["queue"], list):
        st["queue"] = []
    return st


def save_state(st: dict[str, Any], path: Path | None = None) -> None:
    p = path or STATE_FILE
    p.parent.mkdir(parents=True, exist_ok=True)
    # Enforce hard caps before writing
    st["seen_ids"] = list(dict.fromkeys(str(x) for x in st.get("seen_ids") or []))[-MAX_SEEN_IDS:]
    st["queue"] = list(st.get("queue") or [])[-MAX_QUEUE_ITEMS:]
    import safe_write  # 在 mod 文件夹里：app.py 顶部导入本模块时 paths.setup() 还没把 mod 加进 sys.path，只能用到时再导
    safe_write.write_text(p, json.dumps(st, ensure_ascii=False, indent=2) + "\n")


def is_enabled(path: Path | None = None) -> bool:
    with _STATE_LOCK:
        return bool(load_state(path).get("enabled", True))


def _today_str(today: str | None = None) -> str:
    if today:
        return str(today)
    return datetime.now().strftime("%Y-%m-%d")


def should_prompt(
    path: Path | None = None,
    today: str | None = None,
    current_version: str | None = None,
) -> bool:
    """启动时要不要弹合并提示窗：仅在当前版本勾了「不再提醒」才不弹；每次升级新版本自动刷新重弹，未勾时每天最多弹一次。"""
    with _STATE_LOCK:
        st = load_state(path)
        if current_version is not None:
            ver = str(current_version)
            if st.get("no_remind", False) and str(st.get("no_remind_version") or "") == ver:
                return False
            if str(st.get("last_prompt_version") or "") != ver:
                return True
            return str(st.get("last_prompt_date") or "") != _today_str(today)
        if st.get("no_remind", False):
            return False
        return str(st.get("last_prompt_date") or "") != _today_str(today)


def mark_prompted(
    today: str | None = None,
    path: Path | None = None,
    current_version: str | None = None,
) -> None:
    """记录今天与当前版本已经弹过启动提示窗；版本升级时顺手清掉旧版本的不再提醒标记。"""
    with _STATE_LOCK:
        st = load_state(path)
        st["last_prompt_date"] = _today_str(today)
        if current_version is not None:
            ver = str(current_version)
            if str(st.get("no_remind_version") or "") != ver:
                st["no_remind"] = False
                st["no_remind_version"] = ""
            st["last_prompt_version"] = ver
        save_state(st, path)


def set_no_remind(
    on: bool,
    path: Path | None = None,
    current_version: str | None = None,
) -> None:
    with _STATE_LOCK:
        st = load_state(path)
        st["no_remind"] = bool(on)
        st["no_remind_version"] = str(current_version or "") if on else ""
        save_state(st, path)


def set_enabled(on: bool, path: Path | None = None) -> None:
    with _STATE_LOCK:
        st = load_state(path)
        st["enabled"] = bool(on)
        if not on:
            st["queue"] = []
            st["cooldown_until"] = 0.0
            st["consecutive_failures"] = 0
        save_state(st, path)


def compute_match_fingerprint(row: dict[str, Any], modifier_codes: list[str]) -> str:
    """生成跨玩家一致的对局指纹，保证多人联机同时上报只计 1 局并精准累加人数。"""
    epoch = int(row.get("epoch") or 0)
    time_bucket = epoch // 120  # 2 分钟时间桶，容忍不同电脑时钟微小偏差
    seed = int(row.get("seed") or 0)
    race = int(row.get("race") or 0)
    diff = int(row.get("difficulty") or 0)
    players = sorted(
        str(p.get("name") or "").strip().lower()
        for p in (row.get("list") or [])
        if isinstance(p, dict) and str(p.get("name") or "").strip()
    )
    codes = sorted(str(c).strip() for c in modifier_codes if str(c).strip())
    raw = f"{seed}|{race}|{diff}|{time_bucket}|{','.join(players)}|{','.join(codes)}"
    return hashlib.sha256(raw.encode("utf-8")).hexdigest()[:32]


def collect_active_modifiers(running: bool = True) -> list[dict[str, str]]:
    """抓取当前局生效的修正参数（房主取本地启用卡；客机取同步到的房主卡）。"""
    from pages import custom_modifiers as cm
    from pages import play_modes as pm

    out: list[dict[str, str]] = []
    seen_codes: set[str] = set()

    def _add(code: str, name: str = "", note: str = "") -> None:
        c = (code or "").strip()
        if not c or c in seen_codes:
            return
        seen_codes.add(c)
        out.append({
            "code": c,
            "name": (name or "").strip()[:48],
            "author": "",
            "note": (note or "").strip()[:240],
        })

    ginfo = {}
    try:
        ginfo = pm.guest_info(running=running)
    except Exception:
        ginfo = {}

    if ginfo.get("guest"):
        cards = cm.decode_cards_sync(ginfo.get("host_cmod_cards_raw") or "")
        for card in cards:
            cid = card.get("id") or ""
            code = (card.get("code") or "").strip()
            name = card.get("name") or ""
            desc = card.get("desc") or ""
            if not code and cid in cm.OFFICIAL_BY_ID:
                spec = cm.OFFICIAL_BY_ID[cid]
                try:
                    code = cm.encode_code(spec[4])
                    name = name or spec[1]
                    desc = desc or spec[2]
                except Exception:
                    continue
            _add(code, name, desc)
        if not out:
            hp = ginfo.get("host_play") or {}
            if hp.get("custom"):
                ids = []
                if hp.get("env") == "ghost_town":
                    ids.append("off_ghost_town")
                if hp.get("cond") == "reload_surprise":
                    ids.append("off_reload_surprise")
                for ev in hp.get("events") or ():
                    oid = cm.LEGACY_TO_OFFICIAL.get(("event", ev))
                    if oid and oid not in ids:
                        ids.append(oid)
                for oid in ids:
                    spec = cm.OFFICIAL_BY_ID.get(oid)
                    if spec:
                        try:
                            _add(cm.encode_code(spec[4]), spec[1], spec[2])
                        except Exception:
                            pass
        return out

    # Host / Solo: read enabled cards from local library
    try:
        items, _ = cm.ensure_official_cards(migrate_play=False, write=False)
    except Exception:
        items = []
    for it in items:
        if not it.get("enabled"):
            continue
        code = (it.get("code") or "").strip()
        if not code and isinstance(it.get("payload"), dict):
            try:
                code = cm.encode_code(it["payload"])
            except Exception:
                continue
        _add(code, it.get("name") or "", it.get("desc") or "")
    return out


def collect_active_features() -> list[dict[str, str]]:
    """抓取当前开启的内置功能与修复项 key（仅用于开发者后台功能热度统计）。"""
    keys: list[str] = []
    try:
        import hellbox_options as opts
        d = opts.load()
        for k in (
            "ime_fix", "seat_exit_fix", "pod_exit_fix", "dh_qol_fix",
            "drop", "supply", "noslide", "strat_nostep", "spawn_inside",
            "speed", "xp_freeze", "voice", "dh_ping", "hide_samples",
            "refresh", "dh_friends",
        ):
            if d.get(k):
                keys.append(k)
    except Exception:
        pass

    try:
        import build
        if build.get_eight_players():
            keys.append("eight_players")
    except Exception:
        pass

    try:
        import hellbox_perf as perf
        p = perf.load()
        if any(bool(v) for v in p.values()):
            keys.append("perf_light")
    except Exception:
        pass

    try:
        from pages import play_modes as pm
        cfg = pm.load()
        if cfg.get("split"):
            keys.append("event_split")
        if "better_loadout" in pm.split_list(cfg.get("event")):
            keys.append("event_better_loadout")
    except Exception:
        pass

    return [{"key": k} for k in dict.fromkeys(keys)]


def is_eligible_match(row: dict[str, Any]) -> bool:
    """过滤训练场、闪退/中断局、导入战绩、以及不足 5 分钟的局。"""
    if not isinstance(row, dict):
        return False
    if row.get("lost") or row.get("shared"):
        return False
    seconds = int(row.get("seconds") or 0)
    if seconds < MIN_MATCH_SECONDS:
        return False
    seed = int(row.get("seed") or 0)
    kind = (seed % 100) // 20 % 5
    if kind in (3, 4):  # 训练场
        return False
    epoch = int(row.get("epoch") or 0)
    if epoch <= 0:
        return False
    return True


def _row_day(epoch: int) -> str:
    try:
        return datetime.fromtimestamp(epoch).strftime("%Y-%m-%d")
    except (OSError, OverflowError, ValueError):
        return datetime.now().strftime("%Y-%m-%d")


def enqueue_new_matches(
    rows: dict[str, dict[str, Any]],
    *,
    running: bool = True,
    now: float | None = None,
    path: Path | None = None,
    modifiers_override: list[dict[str, str]] | None = None,
    features_override: list[dict[str, str]] | None = None,
) -> int:
    """扫描战绩字典，将新结算的对局加入持久化待传队列。返回新入队条数。"""
    cur_now = time.time() if now is None else float(now)
    with _STATE_LOCK:
        st = load_state(path)
        if not st.get("enabled", False):
            return 0

        # 首次初始化：记录当前已有战绩的最大时间戳，不倒灌历史旧局
        if int(st.get("baseline_epoch") or 0) <= 0:
            max_ep = max((int(r.get("epoch") or 0) for r in rows.values() if isinstance(r, dict)), default=0)
            st["baseline_epoch"] = max(max_ep, int(cur_now))
            st["seen_ids"] = list(rows.keys())[-MAX_SEEN_IDS:]
            save_state(st, path)
            return 0

        seen = set(st.get("seen_ids") or [])
        baseline = int(st.get("baseline_epoch") or 0)
        new_entries: list[tuple[str, dict[str, Any]]] = []
        for ident, row in rows.items():
            if ident in seen or not is_eligible_match(row):
                continue
            ep = int(row.get("epoch") or 0)
            if ep <= baseline:
                seen.add(ident)
                continue
            new_entries.append((ident, row))

        if not new_entries:
            return 0

        mods = modifiers_override if modifiers_override is not None else collect_active_modifiers(running=running)
        feats = features_override if features_override is not None else collect_active_features()
        mod_codes = [m["code"] for m in mods]

        queued_fps = {item.get("fingerprint") for item in st["queue"] if isinstance(item, dict)}
        added = 0
        for ident, row in sorted(new_entries, key=lambda kv: int(kv[1].get("epoch") or 0)):
            seen.add(ident)
            ep = int(row.get("epoch") or 0)
            pcount = max(1, min(13, int(row.get("players") or len(row.get("list") or []) or 1)))
            fp = compute_match_fingerprint(row, mod_codes)
            if fp in queued_fps:
                continue
            # 无修正参数且无功能开关则无需上报
            if not mods and not feats:
                continue
            jitter = random.uniform(*JITTER_RANGE_SEC)
            st["queue"].append({
                "fingerprint": fp,
                "attempts": 0,
                "created_at": cur_now,
                "next_retry_at": cur_now + jitter,
                "payload": {
                    "match_fingerprint": fp,
                    "player_count": pcount,
                    "day": _row_day(ep),
                    "modifiers": mods[:16],
                    "features": feats[:64],
                },
            })
            queued_fps.add(fp)
            added += 1

        st["seen_ids"] = list(seen)[-MAX_SEEN_IDS:]
        save_state(st, path)
        return added


def _post_json(url: str, body: dict[str, Any], timeout: float = REQUEST_TIMEOUT_SEC) -> tuple[int, str]:
    data = json.dumps(body, ensure_ascii=False, separators=(",", ":")).encode("utf-8")
    req = urllib.request.Request(
        url,
        data=data,
        headers={
            "Content-Type": "application/json",
            "User-Agent": "HellBox-Telemetry/1.0",
        },
        method="POST",
    )
    try:
        with urllib.request.urlopen(req, timeout=timeout) as resp:
            return int(resp.status), resp.read(512).decode("utf-8", errors="replace")
    except urllib.error.HTTPError as exc:
        try:
            msg = exc.read(512).decode("utf-8", errors="replace")
        except Exception:
            msg = str(exc)
        return int(exc.code), msg


def flush_queue(
    *,
    hellbox_version: str = "1.19.9",
    now: float | None = None,
    path: Path | None = None,
    sender=None,
) -> dict[str, Any]:
    """尝试发送本地到期队列（单飞锁 + 指数退避 + 熔断保护）。"""
    if not _SEND_LOCK.acquire(blocking=False):
        return {"skipped": "in_flight"}

    try:
        cur_now = time.time() if now is None else float(now)
        with _STATE_LOCK:
            st = load_state(path)
            if not st.get("enabled", False):
                return {"skipped": "disabled"}

            # 清理过期（> 48h）或超次（>= MAX_ATTEMPTS）的陈旧条目
            fresh_q = []
            dropped = 0
            for item in st.get("queue") or []:
                if not isinstance(item, dict) or not isinstance(item.get("payload"), dict):
                    dropped += 1
                    continue
                age = cur_now - float(item.get("created_at") or cur_now)
                if age > MAX_AGE_SECONDS or int(item.get("attempts") or 0) >= MAX_ATTEMPTS:
                    dropped += 1
                    continue
                fresh_q.append(item)
            if dropped:
                st["queue"] = fresh_q
                save_state(st, path)

            if not fresh_q:
                return {"sent": 0, "dropped": dropped}

            if cur_now < float(st.get("cooldown_until") or 0.0):
                return {"skipped": "cooldown", "remaining": len(fresh_q)}

            due = [it for it in fresh_q if cur_now >= float(it.get("next_retry_at") or 0.0)][:MAX_BATCH_SIZE]
            if not due:
                return {"skipped": "backoff", "remaining": len(fresh_q)}

            endpoint = str(st.get("endpoint") or DEFAULT_ENDPOINT)
            batch_fps = {it["fingerprint"] for it in due}
            req_body = {
                "hellbox_version": hellbox_version[:24],
                "matches": [it["payload"] for it in due],
            }

        send_fn = sender or _post_json
        try:
            status, detail = send_fn(endpoint, req_body, REQUEST_TIMEOUT_SEC)
        except Exception as exc:
            status, detail = 0, str(exc)

        with _STATE_LOCK:
            st = load_state(path)
            if status in (200, 400, 413):
                # 200 成功/幂等去重；400/413 数据不合规：一律永久移出队列，绝不死循环重发
                st["queue"] = [it for it in st.get("queue") or [] if it.get("fingerprint") not in batch_fps]
                if status == 200:
                    st["consecutive_failures"] = 0
                    st["cooldown_until"] = 0.0
                    st["last_success_at"] = cur_now
                save_state(st, path)
                if status != 200:
                    logbook.warn("HubTelemetry", f"dropped invalid batch (HTTP {status}): {detail[:120]}")
                return {"status": status, "sent": len(due) if status == 200 else 0, "remaining": len(st["queue"])}

            if status == 429:
                # 触发服务端限流：全局冷静 30 分钟
                st["cooldown_until"] = cur_now + COOLDOWN_SEC
                save_state(st, path)
                logbook.warn("HubTelemetry", "rate limited (429), cooling down for 30 min")
                return {"status": 429, "cooldown": True, "remaining": len(st["queue"])}

            # 网络错误 / 超时 / 5xx：严格指数退避 + 超次丢弃 + 连续 2 次触发熔断
            st["consecutive_failures"] = int(st.get("consecutive_failures") or 0) + 1
            next_q = []
            for it in st.get("queue") or []:
                if it.get("fingerprint") in batch_fps:
                    att = int(it.get("attempts") or 0) + 1
                    if att >= MAX_ATTEMPTS:
                        continue  # 超过最大重试次数直接丢弃
                    step = BACKOFF_STEPS_SEC[min(att - 1, len(BACKOFF_STEPS_SEC) - 1)]
                    it["attempts"] = att
                    it["next_retry_at"] = cur_now + step
                next_q.append(it)
            st["queue"] = next_q
            if st["consecutive_failures"] >= 2:
                st["cooldown_until"] = cur_now + COOLDOWN_SEC
            save_state(st, path)
            logbook.write("INFO", "HubTelemetry", f"upload deferred (status={status}, fails={st['consecutive_failures']}): {detail[:100]}")
            return {"status": status, "deferred": len(due), "remaining": len(next_q)}
    finally:
        _SEND_LOCK.release()


class TelemetryWorker:
    """挂载在 App 生命周期内的轻量后台上报调度器。"""

    POLL_SEC = 15.0

    def __init__(self, hellbox_version: str = "1.19.9", is_game_running=None):
        self.hellbox_version = hellbox_version
        self._is_game_running = is_game_running or (lambda: False)
        self._stop = threading.Event()
        self._thread: threading.Thread | None = None

    def start(self) -> None:
        if "--check-ui" in sys.argv or self._thread is not None:
            return
        self._thread = threading.Thread(target=self._loop, name="hellbox-hub-telemetry", daemon=True)
        self._thread.start()

    def stop(self) -> None:
        self._stop.set()

    def _loop(self) -> None:
        # 启动后稍等 6 秒避开 UI 初始化 IO 高峰
        if self._stop.wait(6.0):
            return
        while not self._stop.is_set():
            try:
                if is_enabled():
                    from pages import results as results_mod
                    rows = results_mod.read()
                    enqueue_new_matches(rows, running=bool(self._is_game_running()))
                    flush_queue(hellbox_version=self.hellbox_version)
            except Exception as exc:
                logbook.write("INFO", "HubTelemetry", f"tick skipped: {exc}")
            if self._stop.wait(self.POLL_SEC):
                break
