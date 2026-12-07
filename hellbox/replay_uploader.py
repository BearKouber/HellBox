"""HellBox desktop replay uploader (packs .hbmatch ZIP and streams to HellBox Hub)."""
from __future__ import annotations

import json
import os
import tempfile
import time
import urllib.error
import urllib.parse
import urllib.request
from pathlib import Path
from typing import Any, Callable

try:
    import places
except ImportError:
    places = None

try:
    import safe_write
except ImportError:
    safe_write = None

HUB_URL = os.environ.get("HELLBOX_HUB_URL", "https://hellbox.auroraascent.cyou").rstrip("/")
UPLOAD_ENDPOINT = f"{HUB_URL}/api/replays/upload"
MAX_UPLOAD_BYTES = 80 * 1024 * 1024
USER_AGENT = "HellBox-ReplayUploader/1.0"


def _uploaded_state_path() -> Path:
    if places is not None and getattr(places, "HB_DIR", None):
        return Path(places.HB_DIR) / "uploaded_replays.json"
    base = Path(os.getenv("LOCALAPPDATA") or Path.home()) / "HellBox"
    return base / "uploaded_replays.json"


def load_uploaded_map() -> dict[str, dict[str, Any]]:
    path = _uploaded_state_path()
    try:
        data = json.loads(path.read_text(encoding="utf-8"))
        return data if isinstance(data, dict) else {}
    except (FileNotFoundError, ValueError, OSError):
        return {}


def is_uploaded(ident: str) -> bool:
    if not ident:
        return False
    return str(ident) in load_uploaded_map()


def mark_uploaded(ident: str, info: dict[str, Any]) -> None:
    if not ident:
        return
    path = _uploaded_state_path()
    data = load_uploaded_map()
    data[str(ident)] = {
        "uploaded_at": int(time.time()),
        "id": info.get("id"),
        "sha256": str(info.get("sha256") or "")[:16],
        "file_size": int(info.get("file_size") or 0),
    }
    # Keep at most 500 recent upload records
    if len(data) > 500:
        keys = sorted(data.keys(), key=lambda k: int((data[k] or {}).get("uploaded_at") or 0))
        for k in keys[:-500]:
            data.pop(k, None)
    try:
        path.parent.mkdir(parents=True, exist_ok=True)
        payload = json.dumps(data, ensure_ascii=False, indent=2)
        if safe_write is not None:
            safe_write.write_text(path, payload)
        else:
            tmp = path.with_suffix(".tmp")
            tmp.write_text(payload, encoding="utf-8")
            os.replace(tmp, path)
    except OSError:
        pass


class _ProgressFileReader:
    """File-like wrapper for urllib.request that streams chunks and reports progress."""

    def __init__(self, fh, total_size: int, on_progress: Callable[[int, int], None] | None = None):
        self._fh = fh
        self._total = max(1, int(total_size))
        self._sent = 0
        self._on_progress = on_progress
        self._last_report = 0.0

    def __len__(self) -> int:
        return self._total

    def read(self, amt: int = 65536) -> bytes:
        chunk = self._fh.read(amt if amt and amt > 0 else 65536)
        if chunk:
            self._sent += len(chunk)
            if self._on_progress is not None:
                now = time.monotonic()
                if now - self._last_report >= 0.12 or self._sent >= self._total:
                    self._last_report = now
                    try:
                        self._on_progress(self._sent, self._total)
                    except Exception:
                        pass
        return chunk


def upload_match_replay(
    ident: str,
    row: dict[str, Any],
    rec: Any,
    *,
    note: str = "",
    hellbox_version: str = "",
    endpoint: str = UPLOAD_ENDPOINT,
    on_stage: Callable[[str], None] | None = None,
    on_progress: Callable[[int, int], None] | None = None,
    timeout: float = 180.0,
) -> dict[str, Any]:
    """Pack match + .nrec into compressed .hbmatch and upload to HellBox Hub."""
    if rec is None or not getattr(rec, "path", None) or not Path(rec.path).is_file():
        raise ValueError("这局没有可上传的回放录像文件。")

    from pages import results as results_mod

    filename = results_mod.default_export_name(row)
    with tempfile.TemporaryDirectory(prefix="hb_up_") as td:
        tmp_pkg = Path(td) / filename
        if on_stage:
            on_stage("packing")
        results_mod.export_match(ident, row, rec, tmp_pkg)
        pkg_size = tmp_pkg.stat().st_size
        if pkg_size > MAX_UPLOAD_BYTES:
            raise ValueError(
                f"压缩后的回放包为 {pkg_size / (1024 * 1024):.1f} MB，超过服务端 {MAX_UPLOAD_BYTES // (1024 * 1024)} MB 上限。"
            )

        headers = {
            "Content-Type": "application/octet-stream",
            "Content-Length": str(pkg_size),
            "User-Agent": USER_AGENT,
            "X-Replay-Filename": urllib.parse.quote(filename, safe="._-"),
            "X-Replay-Note": urllib.parse.quote((note or "").strip()[:240], safe=""),
            "X-HellBox-Version": (hellbox_version or "").strip()[:24],
        }
        if on_stage:
            on_stage("uploading")

        with open(tmp_pkg, "rb") as fh:
            reader = _ProgressFileReader(fh, pkg_size, on_progress=on_progress)
            req = urllib.request.Request(endpoint, data=reader, headers=headers, method="POST")
            try:
                with urllib.request.urlopen(req, timeout=timeout) as resp:
                    raw = resp.read().decode("utf-8", errors="replace")
                    body = json.loads(raw)
            except urllib.error.HTTPError as err:
                raw = err.read().decode("utf-8", errors="replace")
                detail = ""
                try:
                    detail = str(json.loads(raw).get("detail") or "")
                except Exception:
                    detail = raw.strip()[:120]
                raise RuntimeError(detail or f"服务器返回错误 HTTP {err.code}") from err
            except urllib.error.URLError as err:
                raise RuntimeError(f"无法连接上传服务器：{err.reason}") from err

        if not isinstance(body, dict) or not body.get("ok"):
            raise RuntimeError(str((body or {}).get("detail") if isinstance(body, dict) else "上传失败"))

        mark_uploaded(ident, body)
        return body
