"""
HellBox 音乐播放引擎：监听游戏写入的 %APPDATA%\\Arrowhead\\Helldivers\\hellbox\\music-state.txt，
在「场上仅剩 1 人存活」时播放 HellBox/music/solo/ 独存曲库（默认自带《雨爱》，可自行替换或多曲轮换/随机），
在「驾驶机动车」时播放 HellBox/music/car/ 车载曲库（默认为空，支持勾选曲目、指定默认曲目及随机/轮换/仅播默认）。

纯标准库 + Windows 原生音频接口（优先 Media Foundation MFPlay，失败回退 winmm MCI），
零额外依赖，不增加打包体积；顶层不导入 mod 文件夹模块（满足 import_order_check）。
"""

import ctypes
from ctypes import wintypes
import hashlib
import json
import os
import random
import shutil
import subprocess
import sys
import threading
import time

try:
    from i18n import T, tr
except ImportError:
    def tr(s):
        return s

    def T(template, *args, **kw):
        return template.format(*args, **kw)

AUDIO_EXTS = (".mp3", ".wav", ".flac", ".m4a", ".aac", ".wma", ".ogg", ".opus")
AUDIO_FILTER = "音频文件 (*.mp3 *.wav *.flac *.m4a *.aac *.wma *.ogg *.opus);;所有文件 (*.*)"
PLAY_MODES = ("default", "sequence", "shuffle")
SOLO_WHO_OPTIONS = ("any", "self", "other")

APPDATA = os.environ.get("APPDATA") or os.path.expanduser("~")
HB_DIR = os.path.join(APPDATA, "Arrowhead", "Helldivers", "hellbox")
STATE_PATH = os.path.join(HB_DIR, "music-state.txt")
CONFIG_PATH = os.path.join(HB_DIR, "music", "config.json")
CACHE_DIR = os.path.join(HB_DIR, "music", "cache")


def hellbox_root():
    """返回 HellBox 根目录（开发态为仓库根，打包/便携版为 HellBox.exe 所在目录）。"""
    try:
        import paths
        root = paths.ROOT
        parent = os.path.dirname(root)
        # 便携版结构：HellBox/HellBox.exe + HellBox/app/hellbox/app.pyc
        if os.path.basename(root).lower() == "app" and os.path.isfile(os.path.join(parent, "HellBox.exe")):
            return parent
        return root
    except Exception:
        here = os.path.dirname(os.path.abspath(__file__))
        return os.path.dirname(here)


MUSIC_DIR = os.path.join(hellbox_root(), "music")
SOLO_DIR = os.path.join(MUSIC_DIR, "solo")
CAR_DIR = os.path.join(MUSIC_DIR, "car")

STATE_STALE_SECS = 6.0
SOLO_DEBOUNCE_SECS = 3.0
DIR_POLL_SECS = 2.0
FADE_OUT_SECS = 2.0
FADE_STEP_SECS = 0.03

DEFAULT_CONFIG = {
    "enabled": True,
    "master_volume": 75,
    "priority": "car",          # "car" | "solo"
    # 独存音乐（多人对局中场上仅剩最后 1 人存活时播放，默认仅自己独存触发，单人任务不触发）
    "solo_enabled": True,
    "solo_mode": "default",     # "default" | "sequence" | "shuffle"
    "solo_who": "self",         # "self"（仅自己，默认）| "any"（任何人）| "other"（仅队友）
    "solo_loop": True,
    "solo_tracks": [],
    "solo_disabled": [],
    "solo_default": "",
    # 车载音乐（默认为空）
    "car_enabled": True,
    "car_mode": "shuffle",      # "shuffle" | "sequence" | "default"
    "car_include_exo": False,
    "car_passenger": False,
    "car_tracks": [],
    "car_disabled": [],
    "car_default": "",
}

_LIST_KEYS = ("solo_tracks", "solo_disabled", "car_tracks", "car_disabled")


def channel_dir(channel):
    return SOLO_DIR if channel == "solo" else CAR_DIR


def _norm(path):
    if not path:
        return ""
    return os.path.normcase(os.path.abspath(path))


def _atomic_write_json(path, data):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    tmp = f"{path}.{os.getpid()}.{threading.get_ident()}.tmp"
    text = json.dumps(data, ensure_ascii=False, indent=2)
    with open(tmp, "w", encoding="utf-8", newline="\n") as f:
        f.write(text)
    os.replace(tmp, path)


def is_audio_file(path):
    return bool(path) and os.path.isfile(path) and os.path.splitext(path)[1].lower() in AUDIO_EXTS


def display_name(path):
    if not path:
        return ""
    return os.path.splitext(os.path.basename(path))[0]


def _is_preferred_solo(path):
    stem = display_name(path)
    low = stem.lower()
    return low.startswith("yu_ai") or low.startswith("yuai") or ("雨爱" in stem)


_ASF_MAGIC = b"\x30\x26\xb2\x75\x8e\x66\xcf\x11\xa6\xd9\x00\xaa\x00\x62\xce\x6c"


def sniff_audio_ext(path):
    """通过文件头魔数识别真实音频封装格式，解决下载器保存的假后缀（如 OggS 伪装成 .m4a）。"""
    if not path or not os.path.isfile(path):
        return ""
    try:
        with open(path, "rb") as f:
            head = f.read(96)
    except OSError:
        return ""
    if len(head) < 4:
        return ""
    if head.startswith(b"OggS"):
        if b"OpusHead" in head:
            return ".opus"
        return ".ogg"
    if head.startswith(b"fLaC"):
        return ".flac"
    if len(head) >= 12 and head[:4] == b"RIFF" and head[8:12] == b"WAVE":
        return ".wav"
    if len(head) >= 8 and head[4:8] == b"ftyp":
        return ".m4a"
    if len(head) >= 16 and head[:16] == _ASF_MAGIC:
        return ".wma"
    if head.startswith(b"ID3"):
        return ".mp3"
    # 跳过前导空字节后检查 MPEG / ADTS 同步帧头
    i = 0
    n = len(head)
    while i < n and head[i] == 0:
        i += 1
    if i + 2 <= n and head[i] == 0xFF and (head[i + 1] & 0xE0) == 0xE0:
        if (head[i + 1] & 0x06) == 0x00:
            return ".aac"
        return ".mp3"
    return ""


def _find_ffmpeg():
    """查找本机已安装的 ffmpeg（不捆绑体积，仅在需要兼容转码时按需调用）。"""
    hit = shutil.which("ffmpeg")
    if hit and os.path.isfile(hit):
        return hit
    if sys.platform == "win32":
        local_app = os.environ.get("LOCALAPPDATA") or ""
        user_prof = os.environ.get("USERPROFILE") or ""
        cands = [
            os.path.join(local_app, "Microsoft", "WinGet", "Links", "ffmpeg.exe"),
            os.path.join(user_prof, "scoop", "shims", "ffmpeg.exe"),
            r"C:\ProgramData\chocolatey\bin\ffmpeg.exe",
            r"C:\ffmpeg\bin\ffmpeg.exe",
        ]
        for p in cands:
            if p and os.path.isfile(p):
                return p
    return ""


def _transcode_to_m4a(src, dst):
    """使用本机 ffmpeg 静默将非原生音频（如 Ogg/Opus 或假后缀文件）转为标准 AAC .m4a。"""
    ff = _find_ffmpeg()
    if not ff:
        return False
    os.makedirs(os.path.dirname(dst), exist_ok=True)
    tmp = f"{dst}.{os.getpid()}.{threading.get_ident()}.tmp.m4a"
    flags = getattr(subprocess, "CREATE_NO_WINDOW", 0) if sys.platform == "win32" else 0
    try:
        res = subprocess.run(
            [
                ff, "-y", "-v", "error", "-i", src,
                "-vn", "-c:a", "aac", "-b:a", "256k", "-movflags", "+faststart",
                tmp,
            ],
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
            timeout=90,
            creationflags=flags,
        )
        if res.returncode == 0 and os.path.isfile(tmp) and os.path.getsize(tmp) > 0:
            os.replace(tmp, dst)
            return True
    except (OSError, subprocess.SubprocessError):
        pass
    try:
        if os.path.isfile(tmp):
            os.remove(tmp)
    except OSError:
        pass
    return False


def _cache_key(path):
    try:
        st = os.stat(path)
        sig = f"{_norm(path)}|{st.st_size}|{int(st.st_mtime_ns)}"
    except OSError:
        sig = _norm(path)
    return hashlib.sha1(sig.encode("utf-8", errors="ignore")).hexdigest()[:16]


def _ensure_ext_alias(path, real_ext):
    """为假后缀文件创建带真实扩展名的缓存别名（同盘优先硬链接零拷贝），供 Windows 按后缀选解码器。"""
    os.makedirs(CACHE_DIR, exist_ok=True)
    alias = os.path.join(CACHE_DIR, _cache_key(path) + real_ext)
    if os.path.isfile(alias):
        return alias
    try:
        os.link(path, alias)
        return alias
    except OSError:
        pass
    tmp = f"{alias}.{os.getpid()}.{threading.get_ident()}.tmp"
    try:
        shutil.copy2(path, tmp)
        os.replace(tmp, alias)
        return alias
    except OSError:
        try:
            if os.path.isfile(tmp):
                os.remove(tmp)
        except OSError:
            pass
        return ""


def _ensure_transcoded_cache(path):
    """播放兜底：若本机有 ffmpeg，将无法原生解码的音频转成标准 .m4a 缓存，只转一次后续秒播。"""
    os.makedirs(CACHE_DIR, exist_ok=True)
    cached = os.path.join(CACHE_DIR, _cache_key(path) + ".m4a")
    if os.path.isfile(cached) and os.path.getsize(cached) > 0:
        return cached
    if _transcode_to_m4a(path, cached):
        return cached
    return ""


def _probe_mfplay_supported(path):
    """快速探测当前 Windows 原生 MFPlay 是否支持直接打开该音频文件。"""
    if sys.platform != "win32":
        return True
    res = [False]

    def _check():
        com_ok = False
        try:
            ctypes.windll.ole32.CoInitializeEx(None, 2)
            com_ok = True
        except Exception:
            pass
        ptr = ctypes.c_void_p()
        try:
            mfplay = ctypes.windll.mfplay
            create = mfplay.MFPCreateMediaPlayer
            create.argtypes = [
                wintypes.LPCWSTR, wintypes.BOOL, wintypes.DWORD,
                ctypes.c_void_p, wintypes.HWND, ctypes.POINTER(ctypes.c_void_p),
            ]
            create.restype = ctypes.c_long
            hr = create(path, False, 1, None, None, ctypes.byref(ptr))
            if hr >= 0 and ptr.value:
                res[0] = True
                vtbl = ctypes.cast(ptr, ctypes.POINTER(ctypes.POINTER(ctypes.c_void_p))).contents
                try:
                    ctypes.WINFUNCTYPE(ctypes.c_long, ctypes.c_void_p)(vtbl[38])(ptr)
                except Exception:
                    pass
                try:
                    ctypes.WINFUNCTYPE(ctypes.c_ulong, ctypes.c_void_p)(vtbl[2])(ptr)
                except Exception:
                    pass
        except Exception:
            pass
        finally:
            if com_ok:
                try:
                    ctypes.windll.ole32.CoUninitialize()
                except Exception:
                    pass

    t = threading.Thread(target=_check, daemon=True)
    t.start()
    t.join(timeout=3.0)
    return res[0]


def _friendly_decode_error(path, real_ext, raw_err):
    orig_ext = os.path.splitext(path)[1].lower()
    raw_s = str(raw_err or "")
    real_lbl = (real_ext or orig_ext).lstrip(".").upper() or "AUDIO"
    orig_lbl = orig_ext.lstrip(".").upper() or "AUDIO"
    if real_ext and orig_ext and real_ext != orig_ext:
        if real_ext in (".ogg", ".opus"):
            return T(
                "文件实际为 {0} 编码（后缀误标为 .{1}），当前 Windows 缺少 {0} 解码器，请转为 MP3/M4A/WAV 或安装微软商店「Web 媒体扩展」",
                real_lbl,
                orig_ext.lstrip("."),
            )
        return T(
            "文件实际为 {0} 编码（后缀误标为 .{1}），当前系统无法直接解码，请转为 MP3/M4A/WAV",
            real_lbl,
            orig_ext.lstrip("."),
        )
    if (real_ext or orig_ext) in (".ogg", ".opus") or "c00d36c4" in raw_s.lower():
        return T(
            "当前 Windows 缺少 {0} 解码器，请安装微软商店「Web 媒体扩展」或将音频转为 MP3/M4A/WAV",
            real_lbl,
        )
    return raw_s or tr("当前系统不支持该音频格式")


def _unique_copy(src, dst_dir):
    os.makedirs(dst_dir, exist_ok=True)
    base = os.path.basename(src)
    stem, orig_ext = os.path.splitext(base)
    orig_ext = orig_ext.lower()
    real_ext = sniff_audio_ext(src)
    ext = real_ext if real_ext in AUDIO_EXTS else orig_ext

    # 若已在目标目录且后缀与真实编码一致，直接复用
    if _norm(os.path.dirname(src)) == _norm(dst_dir) and ext == orig_ext:
        return os.path.abspath(src)

    # 若系统原生无法打开（典型如无 Web Media Extensions 的 OGG/OPUS），有本机 ffmpeg 时导入即自动转为标准 .m4a
    needs_transcode = False
    if ext in (".ogg", ".opus"):
        probe_target = src if ext == orig_ext else (_ensure_ext_alias(src, ext) or src)
        if not _probe_mfplay_supported(probe_target) and _find_ffmpeg():
            needs_transcode = True
            ext = ".m4a"

    dst = os.path.join(dst_dir, stem + ext)
    idx = 2
    while os.path.exists(dst):
        if not needs_transcode:
            try:
                if os.path.getsize(dst) == os.path.getsize(src):
                    return os.path.abspath(dst)
            except OSError:
                pass
        dst = os.path.join(dst_dir, f"{stem}_{idx}{ext}")
        idx += 1

    if needs_transcode:
        if _transcode_to_m4a(src, dst):
            return os.path.abspath(dst)
        # 转码异常时退回按真实后缀直接拷贝
        ext = real_ext if real_ext in AUDIO_EXTS else orig_ext
        dst = os.path.join(dst_dir, stem + ext)
        idx = 2
        while os.path.exists(dst):
            dst = os.path.join(dst_dir, f"{stem}_{idx}{ext}")
            idx += 1

    shutil.copy2(src, dst)
    return os.path.abspath(dst)


def _is_under(path, folder):
    try:
        p = _norm(path)
        f = _norm(folder)
        return p == f or p.startswith(f + os.sep)
    except OSError:
        return False


def _normalize_mode(mode, fallback):
    if mode == "repeat_one":
        return "default"
    if mode in PLAY_MODES:
        return mode
    return fallback


def load_config():
    cfg = dict(DEFAULT_CONFIG)
    for k in _LIST_KEYS:
        cfg[k] = []
    if os.path.isfile(CONFIG_PATH):
        try:
            with open(CONFIG_PATH, encoding="utf-8") as f:
                raw = json.load(f)
            if isinstance(raw, dict):
                for k, default in DEFAULT_CONFIG.items():
                    if k not in raw:
                        continue
                    v = raw[k]
                    if k in _LIST_KEYS:
                        if isinstance(v, list):
                            cfg[k] = [str(x) for x in v if isinstance(x, str) and x.strip()]
                    elif isinstance(default, bool):
                        cfg[k] = bool(v)
                    elif isinstance(default, int):
                        try:
                            cfg[k] = max(0, min(100, int(v)))
                        except (TypeError, ValueError):
                            pass
                    elif isinstance(default, str):
                        cfg[k] = str(v) if v is not None else default
                # 兼容旧版 solo_track 单槽位配置
                legacy_solo = raw.get("solo_track")
                if isinstance(legacy_solo, str) and legacy_solo.strip() and is_audio_file(legacy_solo):
                    if _norm(legacy_solo) not in {_norm(p) for p in cfg["solo_tracks"]}:
                        cfg["solo_tracks"].insert(0, os.path.abspath(legacy_solo))
                    if not cfg["solo_default"]:
                        cfg["solo_default"] = os.path.abspath(legacy_solo)
        except (OSError, ValueError):
            pass
    if cfg["priority"] not in ("car", "solo"):
        cfg["priority"] = "car"
    if cfg.get("solo_who") not in SOLO_WHO_OPTIONS:
        cfg["solo_who"] = "self"
    cfg["solo_mode"] = _normalize_mode(cfg.get("solo_mode"), "default")
    cfg["car_mode"] = _normalize_mode(cfg.get("car_mode"), "shuffle")
    return cfg


def save_config(cfg):
    clean = dict(DEFAULT_CONFIG)
    for k in DEFAULT_CONFIG:
        if k in cfg:
            clean[k] = cfg[k]
    for k in _LIST_KEYS:
        clean[k] = list(clean.get(k) or [])
    if clean.get("solo_who") not in SOLO_WHO_OPTIONS:
        clean["solo_who"] = "self"
    clean["solo_mode"] = _normalize_mode(clean.get("solo_mode"), "default")
    clean["car_mode"] = _normalize_mode(clean.get("car_mode"), "shuffle")
    # 落盘时曲目路径一律存相对文件名（相对当前 HellBox/music/{solo|car}/），
    # 避免切换/复制 HellBox 目录时出现跨目录幽灵条目或重复曲目
    disk = _clone_cfg(clean)
    for ch in ("solo", "car"):
        folder = channel_dir(ch)
        for lk in (f"{ch}_tracks", f"{ch}_disabled"):
            disk[lk] = [
                os.path.basename(p) if _is_under(p, folder) or not os.path.isabs(p) else os.path.basename(p)
                for p in disk.get(lk) or []
                if p
            ]
        df = disk.get(f"{ch}_default") or ""
        disk[f"{ch}_default"] = os.path.basename(df) if df else ""
    _atomic_write_json(CONFIG_PATH, disk)
    return clean


def _clone_cfg(cfg):
    out = dict(cfg)
    for k in _LIST_KEYS:
        out[k] = list(cfg.get(k) or [])
    return out


# ------------------------------------------------------------ Windows 原生音频后端

_MFP_EMPTY = 0
_MFP_STOPPED = 1
_MFP_PLAYING = 2
_MFP_PAUSED = 3
_MFP_SHUTDOWN = 4


class _MFPlayer:
    """Windows Media Foundation MFPlay（mfplay.dll），原生支持 MP3 / WAV / FLAC / M4A / AAC / WMA / OGG。"""

    def __init__(self):
        self._mfplay = ctypes.windll.mfplay
        self._create = self._mfplay.MFPCreateMediaPlayer
        self._create.argtypes = [
            wintypes.LPCWSTR,
            wintypes.BOOL,
            wintypes.DWORD,
            ctypes.c_void_p,
            wintypes.HWND,
            ctypes.POINTER(ctypes.c_void_p),
        ]
        self._create.restype = ctypes.c_long
        self._ptr = None
        self._vtbl = None
        self._vol = 0.75
        self._vol_applied = False
        self._ever_playing = False
        self._opened_at = 0.0
        self._path = ""

    def _call(self, idx, restype, *argtypes):
        return ctypes.WINFUNCTYPE(restype, ctypes.c_void_p, *argtypes)(self._vtbl[idx])

    def open_and_play(self, path, volume):
        self.close()
        ptr = ctypes.c_void_p()
        hr = self._create(path, False, 1, None, None, ctypes.byref(ptr))
        if hr < 0 or not ptr.value:
            raise OSError(f"MFPlay open failed: 0x{hr & 0xffffffff:08x}")
        self._ptr = ptr
        self._vtbl = ctypes.cast(ptr, ctypes.POINTER(ctypes.POINTER(ctypes.c_void_p))).contents
        self._path = path
        self._vol = max(0.0, min(1.0, float(volume)))
        self._vol_applied = False
        self._ever_playing = False
        self._opened_at = time.monotonic()
        self._apply_volume()
        hr_p = self._call(3, ctypes.c_long)(self._ptr)
        if hr_p < 0:
            self.close()
            raise OSError(f"MFPlay play failed: 0x{hr_p & 0xffffffff:08x}")

    def _apply_volume(self):
        if not self._ptr:
            return
        try:
            hr = self._call(20, ctypes.c_long, ctypes.c_float)(self._ptr, ctypes.c_float(self._vol))
            if hr >= 0:
                self._vol_applied = True
        except Exception:
            pass

    def set_volume(self, volume):
        self._vol = max(0.0, min(1.0, float(volume)))
        self._vol_applied = False
        self._apply_volume()

    def pause(self):
        if self._ptr:
            try:
                self._call(4, ctypes.c_long)(self._ptr)
            except Exception:
                pass

    def resume(self):
        if self._ptr:
            try:
                self._apply_volume()
                self._call(3, ctypes.c_long)(self._ptr)
            except Exception:
                pass

    def state(self):
        if not self._ptr:
            return "empty"
        st = ctypes.c_int(_MFP_EMPTY)
        hr = self._call(13, ctypes.c_long, ctypes.POINTER(ctypes.c_int))(self._ptr, ctypes.byref(st))
        if hr < 0:
            return "ended"
        val = st.value
        if val == _MFP_PLAYING:
            first_play = not self._ever_playing
            self._ever_playing = True
            if first_play or not self._vol_applied:
                self._apply_volume()
            return "playing"
        if val == _MFP_PAUSED:
            return "paused"
        if val in (_MFP_EMPTY, _MFP_STOPPED):
            # 刚打开的前 2.5 秒内 MFPlay 异步加载媒体项期间会先处于 EMPTY(0) 或 STOPPED(1)，不误判为播完
            if not self._ever_playing and (time.monotonic() - self._opened_at) < 2.5:
                return "playing"
            return "ended"
        return "ended"

    def close(self):
        ptr = self._ptr
        vtbl = self._vtbl
        self._ptr = None
        self._vtbl = None
        self._path = ""
        self._ever_playing = False
        if ptr and vtbl:
            try:
                ctypes.WINFUNCTYPE(ctypes.c_long, ctypes.c_void_p)(vtbl[5])(ptr)   # Stop
            except Exception:
                pass
            try:
                ctypes.WINFUNCTYPE(ctypes.c_long, ctypes.c_void_p)(vtbl[38])(ptr)  # Shutdown
            except Exception:
                pass
            try:
                ctypes.WINFUNCTYPE(ctypes.c_ulong, ctypes.c_void_p)(vtbl[2])(ptr)  # Release
            except Exception:
                pass


class _MCIPlayer:
    """winmm.dll MCI 回退后端（原生支持 MP3 / WAV / WMA）。"""

    ALIAS = "hb_music_mci"

    def __init__(self):
        self._winmm = ctypes.windll.winmm
        self._open = False
        self._vol = 0.75

    def _send(self, cmd):
        buf = ctypes.create_unicode_buffer(512)
        err = self._winmm.mciSendStringW(cmd, buf, 512, 0)
        return err, buf.value

    @staticmethod
    def _short_path(path):
        """MCI 对超长路径/特殊符号敏感，优先转 8.3 短路径避免 error 310。"""
        try:
            buf = ctypes.create_unicode_buffer(1024)
            n = ctypes.windll.kernel32.GetShortPathNameW(path, buf, len(buf))
            if 0 < n < len(buf):
                return buf.value
        except Exception:
            pass
        return path

    def open_and_play(self, path, volume):
        self.close()
        mci_path = self._short_path(path)
        err, _ = self._send(f'open "{mci_path}" type mpegvideo alias {self.ALIAS}')
        if err:
            err, _ = self._send(f'open "{mci_path}" alias {self.ALIAS}')
        if err:
            ebuf = ctypes.create_unicode_buffer(512)
            self._winmm.mciGetErrorStringW(err, ebuf, 512)
            raise OSError(f"MCI open failed ({err}): {ebuf.value}")
        self._open = True
        self.set_volume(volume)
        err, _ = self._send(f"play {self.ALIAS} from 0")
        if err:
            self.close()
            raise OSError(f"MCI play failed ({err})")

    def set_volume(self, volume):
        self._vol = max(0.0, min(1.0, float(volume)))
        if self._open:
            self._send(f"setaudio {self.ALIAS} volume to {int(round(self._vol * 1000))}")

    def pause(self):
        if self._open:
            self._send(f"pause {self.ALIAS}")

    def resume(self):
        if self._open:
            self.set_volume(self._vol)
            self._send(f"resume {self.ALIAS}")

    def state(self):
        if not self._open:
            return "empty"
        err, val = self._send(f"status {self.ALIAS} mode")
        if err:
            return "ended"
        low = val.strip().lower()
        if low == "playing":
            return "playing"
        if low == "paused":
            return "paused"
        return "ended"

    def close(self):
        if self._open:
            self._send(f"stop {self.ALIAS}")
            self._send(f"close {self.ALIAS}")
            self._open = False


class _DualAudioBackend:
    """优先使用 MFPlay，打不开时自动回退到 winmm MCI。"""

    def __init__(self):
        self._mf = None
        self._mci = None
        self._active = None
        self._path = ""
        if sys.platform == "win32":
            try:
                self._mf = _MFPlayer()
            except Exception:
                self._mf = None
            try:
                self._mci = _MCIPlayer()
            except Exception:
                self._mci = None

    def _try_backends(self, target_path, volume):
        last_err = None
        for backend in (self._mf, self._mci):
            if backend is None:
                continue
            try:
                backend.open_and_play(target_path, volume)
                self._active = backend
                return True, None
            except Exception as e:
                last_err = e
        return False, last_err

    def open_and_play(self, path, volume):
        self.close()
        if not is_audio_file(path):
            raise FileNotFoundError(path)
        orig_ext = os.path.splitext(path)[1].lower()
        real_ext = sniff_audio_ext(path)

        # 1) 若文件头魔数与后缀不一致（假后缀，如 OggS/FLAC/MP3 误标为 .m4a），优先用真实后缀别名零拷贝打开
        candidates = []
        if real_ext and real_ext in AUDIO_EXTS and real_ext != orig_ext:
            alias = _ensure_ext_alias(path, real_ext)
            if alias:
                candidates.append(alias)
        candidates.append(path)

        last_err = None
        for cand in candidates:
            ok, err = self._try_backends(cand, volume)
            if ok:
                self._path = path
                return
            last_err = err

        # 2) 原生解码均失败（如 Windows 缺 Ogg/Opus 解码器）：若本机有 ffmpeg，自动转码为标准 .m4a 缓存后秒播
        cached = _ensure_transcoded_cache(path)
        if cached:
            ok, err = self._try_backends(cached, volume)
            if ok:
                self._path = path
                return
            last_err = err

        raise OSError(_friendly_decode_error(path, real_ext, last_err))

    def set_volume(self, volume):
        if self._active is not None:
            self._active.set_volume(volume)

    def pause(self):
        if self._active is not None:
            self._active.pause()

    def resume(self):
        if self._active is not None:
            self._active.resume()

    def state(self):
        if self._active is None:
            return "empty"
        return self._active.state()

    def close(self):
        if self._active is not None:
            try:
                self._active.close()
            finally:
                self._active = None
                self._path = ""


# ------------------------------------------------------------ 游戏状态解析

def _parse_game_state():
    empty = {
        "fresh": False,
        "in_game": False,
        "state": "idle",
        "total": 0,
        "alive": 0,
        "dead": 0,
        "local_alive": False,
        "extracted": 0,
        "mission_ended": False,
        "reinforce_active": False,
        "max_alive": 0,
        "elapsed": 0,
        "driving_motor": False,
        "seated_motor": False,
        "driving_exo": False,
        "vehicle": "none",
    }
    if not os.path.isfile(STATE_PATH):
        return empty
    try:
        with open(STATE_PATH, encoding="utf-8", errors="replace") as f:
            text = f.read()
    except OSError:
        return empty
    lines = text.splitlines()
    if not lines or lines[0].strip() != "HBMUSIC1":
        return empty
    kv = {}
    for line in lines[1:]:
        if "=" in line:
            k, v = line.split("=", 1)
            kv[k.strip()] = v.strip()
    try:
        ts = int(kv.get("ts", "0"))
    except ValueError:
        ts = 0
    age = abs(time.time() - ts)
    if ts <= 0 or age > STATE_STALE_SECS:
        return empty

    def _int(key):
        try:
            return int(kv.get(key, "0"))
        except ValueError:
            return 0

    return {
        "fresh": True,
        "in_game": _int("in_game") == 1,
        "state": kv.get("state", "idle"),
        "total": _int("total"),
        "alive": _int("alive"),
        "dead": _int("dead"),
        "local_alive": _int("local_alive") == 1,
        "extracted": _int("extracted"),
        "mission_ended": _int("mission_ended") == 1,
        "reinforce_active": _int("reinforce_active") == 1,
        "max_alive": _int("max_alive"),
        "elapsed": _int("elapsed"),
        "driving_motor": _int("driving_motor") == 1,
        "seated_motor": _int("seated_motor") == 1,
        "driving_exo": _int("driving_exo") == 1,
        "vehicle": kv.get("vehicle", "none"),
    }


# ------------------------------------------------------------ 音乐总控器

class MusicController:
    """后台线程管理音频播放、状态轮询、车载曲库与独存曲库切换。"""

    def __init__(self):
        self._lock = threading.RLock()
        self._cfg = load_config()
        self._stop_ev = threading.Event()
        self._wake_ev = threading.Event()
        self._thread = None
        self._cmd_q = []

        # 运行态（在音频线程读写，快照通过 _lock 暴露给 UI）
        self._mode = "idle"           # "idle" | "preview" | "solo" | "car"
        self._paused = False
        self._track_path = ""
        self._preview_channel = "car"
        self._seq_index = {"solo": -1, "car": -1}
        self._last_played = {"solo": "", "car": ""}
        self._car_paused_path = ""
        self._solo_since = None
        self._coop_since = None
        self._fade_out_start = None
        self._fade_out_from_vol = 0.0
        self._fade_in_start = None
        self._fade_in_from_vol = 0.0
        self._current_vol = 0.0
        self._was_in_game = False
        self._last_error = ""
        self._game = _parse_game_state()
        self._volume_dirty = False
        self._dir_sig = {}
        self._pending_delete = set()

        # 初始化时自动创建 music/solo 与 music/car 并同步曲库
        self.sync_all(save_if_changed=True)

    # ---- 目录与配置同步

    def _dir_snapshot(self, folder):
        try:
            os.makedirs(folder, exist_ok=True)
            entries = sorted(
                fn for fn in os.listdir(folder)
                if os.path.splitext(fn)[1].lower() in AUDIO_EXTS
            )
            return tuple(entries)
        except OSError:
            return ()

    def _sync_channel_locked(self, ch, save_if_changed=True):
        folder = channel_dir(ch)
        os.makedirs(folder, exist_ok=True)
        tkey = f"{ch}_tracks"
        dkey = f"{ch}_disabled"
        defkey = f"{ch}_default"

        old_tracks = list(self._cfg.get(tkey) or [])
        old_disabled = list(self._cfg.get(dkey) or [])
        old_default = self._cfg.get(defkey) or ""

        # 清理已完成磁盘删除的 pending 标记
        self._pending_delete = {p for p in self._pending_delete if os.path.isfile(p)}

        def _resolve_in_folder(p):
            """只认当前 HellBox/music/{ch}/ 内的真实音频文件，杜绝跨目录幽灵条目或重复项。"""
            if not p:
                return ""
            if _is_under(p, folder) and is_audio_file(p):
                cand = os.path.abspath(p)
            else:
                cand = os.path.abspath(os.path.join(folder, os.path.basename(p)))
                if not is_audio_file(cand):
                    return ""
            if _norm(cand) in self._pending_delete:
                return ""
            return cand

        tracks = []
        seen = set()
        for p in old_tracks:
            rp = _resolve_in_folder(p)
            if rp:
                n = _norm(rp)
                if n not in seen:
                    tracks.append(rp)
                    seen.add(n)

        # 扫描当前目录中新增的音频文件
        disk_files = []
        try:
            for fn in sorted(os.listdir(folder)):
                full = os.path.abspath(os.path.join(folder, fn))
                if is_audio_file(full) and _norm(full) not in self._pending_delete:
                    disk_files.append(full)
        except OSError:
            pass

        if ch == "solo" and not tracks and disk_files:
            # 独存目录首次发现时把《雨爱》排在首位作为默认
            disk_files.sort(key=lambda p: (0 if _is_preferred_solo(p) else 1, os.path.basename(p).lower()))

        added = 0
        for full in disk_files:
            n = _norm(full)
            if n not in seen:
                tracks.append(full)
                seen.add(n)
                added += 1

        # 清理失效的 disabled 条目
        disabled = []
        disabled_seen = set()
        for p in old_disabled:
            rp = _resolve_in_folder(p)
            if rp:
                n = _norm(rp)
                if n in seen and n not in disabled_seen:
                    disabled.append(rp)
                    disabled_seen.add(n)

        # 校验默认曲目
        default_path = _resolve_in_folder(old_default) if old_default else ""
        if not default_path or _norm(default_path) not in seen:
            default_path = ""
            if ch == "solo":
                for p in tracks:
                    if _is_preferred_solo(p):
                        default_path = p
                        break
            if not default_path and tracks:
                default_path = tracks[0]

        changed = (
            tracks != old_tracks
            or disabled != old_disabled
            or default_path != old_default
        )
        self._cfg[tkey] = tracks
        self._cfg[dkey] = disabled
        self._cfg[defkey] = default_path
        self._dir_sig[ch] = self._dir_snapshot(folder)
        if changed and save_if_changed:
            self._cfg = save_config(self._cfg)
        return added

    def sync_channel(self, ch, save_if_changed=True):
        with self._lock:
            return self._sync_channel_locked(ch, save_if_changed=save_if_changed)

    def sync_all(self, save_if_changed=True):
        with self._lock:
            a1 = self._sync_channel_locked("solo", save_if_changed=False)
            a2 = self._sync_channel_locked("car", save_if_changed=False)
            if save_if_changed:
                self._cfg = save_config(self._cfg)
            return a1 + a2

    # ---- 配置接口（UI 线程可随时调用）

    def get_config(self):
        with self._lock:
            return _clone_cfg(self._cfg)

    def update_config(self, **patch):
        with self._lock:
            self._cfg.update(patch)
            self._cfg = save_config(self._cfg)
            self._volume_dirty = True
            out = _clone_cfg(self._cfg)
        self._wake_ev.set()
        return out

    def set_master_volume(self, master_volume, save=True):
        """拖动总音量滑条时实时更新内存音量并唤醒音频线程，仅在松手或显式保存时写盘。"""
        with self._lock:
            self._cfg["master_volume"] = max(0, min(100, int(master_volume)))
            self._volume_dirty = True
            if save:
                self._cfg = save_config(self._cfg)
            out = _clone_cfg(self._cfg)
        self._wake_ev.set()
        return out

    def set_volumes(self, master_volume, _solo_volume=100, _car_volume=100, save=True):
        return self.set_master_volume(master_volume, save=save)

    def effective_default_track(self, ch, cfg=None):
        if cfg is None:
            with self._lock:
                cfg = _clone_cfg(self._cfg)
        tracks = [p for p in (cfg.get(f"{ch}_tracks") or []) if is_audio_file(p)]
        if not tracks:
            return ""
        want = cfg.get(f"{ch}_default") or ""
        if want and is_audio_file(want):
            wn = _norm(want)
            for p in tracks:
                if _norm(p) == wn:
                    return p
        if ch == "solo":
            for p in tracks:
                if _is_preferred_solo(p):
                    return p
        return tracks[0]

    def selected_tracks(self, ch, cfg=None):
        """返回列表中被勾选参与播放的曲目（不含未勾选与失效文件）。"""
        if cfg is None:
            with self._lock:
                cfg = _clone_cfg(self._cfg)
        disabled = {_norm(p) for p in (cfg.get(f"{ch}_disabled") or [])}
        return [p for p in (cfg.get(f"{ch}_tracks") or []) if is_audio_file(p) and _norm(p) not in disabled]

    def active_pool(self, ch, cfg=None):
        """返回当前播放模式下实际参与播放的曲目池。"""
        if cfg is None:
            with self._lock:
                cfg = _clone_cfg(self._cfg)
        mode = _normalize_mode(cfg.get(f"{ch}_mode"), "default" if ch == "solo" else "shuffle")
        if mode == "default":
            d = self.effective_default_track(ch, cfg)
            return [d] if d else []
        return self.selected_tracks(ch, cfg)

    def import_tracks(self, ch, file_paths, set_default_first=False):
        folder = channel_dir(ch)
        added = []
        with self._lock:
            tkey = f"{ch}_tracks"
            dkey = f"{ch}_disabled"
            defkey = f"{ch}_default"
            tracks = list(self._cfg.get(tkey) or [])
            disabled = list(self._cfg.get(dkey) or [])
            existing = {_norm(p) for p in tracks}
            first_dst = ""
            for src in file_paths:
                if not is_audio_file(src):
                    continue
                dst = _unique_copy(src, folder)
                if not first_dst:
                    first_dst = dst
                n = _norm(dst)
                if n not in existing:
                    tracks.append(dst)
                    existing.add(n)
                    added.append(dst)
                # 新导入或重新导入的曲目默认勾选
                disabled = [p for p in disabled if _norm(p) != n]
            self._cfg[tkey] = tracks
            self._cfg[dkey] = disabled
            if set_default_first and first_dst:
                self._cfg[defkey] = first_dst
            elif not self._cfg.get(defkey) and tracks:
                self._cfg[defkey] = tracks[0]
            self._cfg = save_config(self._cfg)
            self._dir_sig[ch] = self._dir_snapshot(folder)
        if set_default_first and first_dst:
            self._enqueue(("default_changed", ch, first_dst))
        return added

    def replace_default_track(self, ch, src_path):
        """导入一首新音频并直接设为该频道的默认曲目（且确保勾选）。"""
        if not is_audio_file(src_path):
            raise ValueError("不支持的音频格式")
        folder = channel_dir(ch)
        dst = _unique_copy(src_path, folder)
        with self._lock:
            tkey = f"{ch}_tracks"
            dkey = f"{ch}_disabled"
            defkey = f"{ch}_default"
            tracks = list(self._cfg.get(tkey) or [])
            n = _norm(dst)
            if n not in {_norm(p) for p in tracks}:
                tracks.insert(0, dst)
            self._cfg[tkey] = tracks
            self._cfg[dkey] = [p for p in (self._cfg.get(dkey) or []) if _norm(p) != n]
            self._cfg[defkey] = dst
            self._cfg = save_config(self._cfg)
            self._dir_sig[ch] = self._dir_snapshot(folder)
        self._enqueue(("default_changed", ch, dst))
        return dst

    def set_default_track(self, ch, path):
        if not is_audio_file(path):
            return False
        n = _norm(path)
        with self._lock:
            tracks = list(self._cfg.get(f"{ch}_tracks") or [])
            matched = ""
            for p in tracks:
                if _norm(p) == n:
                    matched = p
                    break
            if not matched:
                return False
            self._cfg[f"{ch}_default"] = matched
            # 设为默认时顺带取消其禁用状态，避免切模式时困惑
            self._cfg[f"{ch}_disabled"] = [p for p in (self._cfg.get(f"{ch}_disabled") or []) if _norm(p) != n]
            self._cfg = save_config(self._cfg)
        self._enqueue(("default_changed", ch, matched))
        return True

    def set_track_enabled(self, ch, path, enabled):
        n = _norm(path)
        with self._lock:
            dkey = f"{ch}_disabled"
            disabled = [p for p in (self._cfg.get(dkey) or []) if _norm(p) != n]
            if not enabled:
                disabled.append(os.path.abspath(path))
            self._cfg[dkey] = disabled
            self._cfg = save_config(self._cfg)

    def move_track(self, ch, index, delta):
        with self._lock:
            tkey = f"{ch}_tracks"
            tracks = list(self._cfg.get(tkey) or [])
            new_idx = index + delta
            if 0 <= index < len(tracks) and 0 <= new_idx < len(tracks):
                tracks[index], tracks[new_idx] = tracks[new_idx], tracks[index]
                self._cfg[tkey] = tracks
                self._cfg = save_config(self._cfg)

    def remove_track(self, ch, index):
        folder = channel_dir(ch)
        removed = ""
        with self._lock:
            tkey = f"{ch}_tracks"
            dkey = f"{ch}_disabled"
            defkey = f"{ch}_default"
            tracks = list(self._cfg.get(tkey) or [])
            if 0 <= index < len(tracks):
                removed = tracks.pop(index)
                rn = _norm(removed)
                self._cfg[tkey] = tracks
                self._cfg[dkey] = [p for p in (self._cfg.get(dkey) or []) if _norm(p) != rn]
                if _norm(self._cfg.get(defkey) or "") == rn:
                    self._cfg[defkey] = tracks[0] if tracks else ""
                self._cfg = save_config(self._cfg)
                still_used = any(_norm(p) == rn for p in tracks)
            else:
                still_used = True
        if removed and not still_used:
            self._enqueue(("stop_if_path", removed))
            if _is_under(removed, folder):
                with self._lock:
                    self._pending_delete.add(_norm(removed))
                self._try_remove_now_or_later(removed)

    def clear_tracks(self, ch):
        folder = channel_dir(ch)
        with self._lock:
            old = list(self._cfg.get(f"{ch}_tracks") or [])
            self._cfg[f"{ch}_tracks"] = []
            self._cfg[f"{ch}_disabled"] = []
            self._cfg[f"{ch}_default"] = ""
            for p in old:
                if _is_under(p, folder):
                    self._pending_delete.add(_norm(p))
            self._cfg = save_config(self._cfg)
        self._enqueue(("stop_if_channel", ch))
        for p in old:
            if _is_under(p, folder):
                self._try_remove_now_or_later(p)

    def _try_remove_now_or_later(self, path):
        # 未占用时立刻删掉；若正被音频句柄占用则略等释放后再删
        try:
            if os.path.isfile(path):
                os.remove(path)
                with self._lock:
                    self._pending_delete.discard(_norm(path))
                return
        except OSError:
            pass
        threading.Timer(0.4, self._safe_remove, args=(path,)).start()

    # 兼容旧方法名
    def effective_solo_track(self):
        p = self.effective_default_track("solo")
        return (p, "custom") if p else ("", "empty")

    def import_car_tracks(self, file_paths):
        return self.import_tracks("car", file_paths)

    def scan_car_dir(self):
        return self.sync_channel("car")

    def remove_car_track(self, index):
        return self.remove_track("car", index)

    def move_car_track(self, index, delta):
        return self.move_track("car", index, delta)

    def clear_car_tracks(self):
        return self.clear_tracks("car")

    @staticmethod
    def _safe_remove(path):
        try:
            if os.path.isfile(path):
                os.remove(path)
        except OSError:
            pass

    # ---- 播放控制接口

    def _enqueue(self, cmd):
        with self._lock:
            self._cmd_q.append(cmd)
        self._wake_ev.set()

    def preview(self, path, channel="car"):
        if not is_audio_file(path):
            return False
        self._enqueue(("preview", path, channel))
        return True

    def stop_playback(self):
        self._enqueue(("stop_all",))

    def next_track(self, ch):
        self._enqueue(("next_track", ch))

    def next_car_track(self):
        self.next_track("car")

    def get_status(self):
        with self._lock:
            return {
                "mode": self._mode,
                "paused": self._paused,
                "track_path": self._track_path,
                "track_name": display_name(self._track_path),
                "preview_channel": self._preview_channel,
                "in_game": bool(self._game.get("in_game")),
                "game_fresh": bool(self._game.get("fresh")),
                "total": int(self._game.get("total") or 0),
                "alive": int(self._game.get("alive") or 0),
                "local_alive": bool(self._game.get("local_alive")),
                "vehicle": str(self._game.get("vehicle") or "none"),
                "driving_motor": bool(self._game.get("driving_motor")),
                "seated_motor": bool(self._game.get("seated_motor")),
                "driving_exo": bool(self._game.get("driving_exo")),
                "last_error": self._last_error,
            }

    # ---- 后台线程生命周期

    def start(self):
        with self._lock:
            if self._thread is not None and self._thread.is_alive():
                return
            self._stop_ev.clear()
            self._thread = threading.Thread(target=self._run, name="hellbox-music", daemon=True)
            self._thread.start()

    def stop(self):
        self._stop_ev.set()
        self._wake_ev.set()
        t = self._thread
        if t is not None:
            t.join(timeout=2.0)
            self._thread = None

    # ---- 音频线程内部逻辑

    def _calc_volume(self, cfg, _channel=None):
        return max(0.0, min(1.0, float(cfg.get("master_volume", 75)) / 100.0))

    def _pick_track(self, ch, cfg, advance=True):
        """按频道模式（default / sequence / shuffle）挑选下一首曲目。"""
        pool = self.active_pool(ch, cfg)
        if not pool:
            return ""
        mode = _normalize_mode(cfg.get(f"{ch}_mode"), "default" if ch == "solo" else "shuffle")
        if mode == "default" or len(pool) == 1:
            self._seq_index[ch] = 0
            return pool[0]
        if mode == "shuffle":
            last_n = _norm(self._last_played.get(ch) or "")
            candidates = [p for p in pool if _norm(p) != last_n]
            chosen = random.choice(candidates if candidates else pool)
            try:
                self._seq_index[ch] = pool.index(chosen)
            except ValueError:
                self._seq_index[ch] = 0
            return chosen
        # sequence（顺序轮换）
        idx = self._seq_index.get(ch, -1)
        if advance or idx < 0:
            idx = (idx + 1) % len(pool)
        else:
            idx = idx % len(pool)
        self._seq_index[ch] = idx
        return pool[idx]

    def _play_file(self, backend, path, channel, cfg):
        vol = self._calc_volume(cfg, channel)
        try:
            backend.open_and_play(path, vol)
            with self._lock:
                self._track_path = path
                self._paused = False
                self._last_error = ""
                self._last_played[channel] = path
                self._fade_out_start = None
                self._fade_in_start = None
                self._current_vol = vol
            return True
        except Exception as e:
            with self._lock:
                self._last_error = str(e)
                self._track_path = ""
                self._paused = False
                self._fade_out_start = None
                self._fade_in_start = None
            return False

    def _stop_backend(self, backend):
        backend.close()
        with self._lock:
            self._mode = "idle"
            self._paused = False
            self._track_path = ""
            self._car_paused_path = ""
            self._fade_out_start = None
            self._fade_in_start = None
            self._current_vol = 0.0

    def _begin_fade_out(self, backend, cfg, now):
        """开启平滑淡出收尾（不立刻硬切），淡出完成后自动停止释放音频。"""
        if self._paused or self._mode == "idle":
            self._stop_backend(backend)
            return
        if self._fade_out_start is not None:
            return
        cur_vol = self._current_vol if self._current_vol > 0.0 else self._calc_volume(cfg, self._mode)
        if cur_vol <= 0.005:
            self._stop_backend(backend)
            return
        self._fade_in_start = None
        self._fade_out_start = now
        self._fade_out_from_vol = cur_vol

    def _step_fade_out(self, backend, now):
        """推进淡出曲线，返回 True 表示已淡出结束并释放。"""
        if self._fade_out_start is None:
            return False
        if backend.state() == "ended":
            self._stop_backend(backend)
            return True
        elapsed = now - self._fade_out_start
        if elapsed >= FADE_OUT_SECS:
            backend.set_volume(0.0)
            self._stop_backend(backend)
            return True
        progress = max(0.0, min(1.0, elapsed / FADE_OUT_SECS))
        # 对数听感友好的平滑淡出曲线（前段柔和、尾段自然归零）
        vol = self._fade_out_from_vol * ((1.0 - progress) ** 1.8)
        self._current_vol = vol
        backend.set_volume(vol)
        return False

    def _cancel_fade_out_and_recover(self, backend, cfg, now):
        """若淡出期间再次满足触发条件（例如队友刚复活又立刻阵亡），平滑拉回音量无缝续播。"""
        if self._fade_out_start is None:
            return
        self._fade_out_start = None
        self._fade_in_start = now
        self._fade_in_from_vol = self._current_vol

    def _step_fade_in(self, backend, cfg, now):
        if self._fade_in_start is None or self._mode not in ("solo", "car"):
            return
        target = self._calc_volume(cfg, self._mode)
        dur = 0.35
        elapsed = now - self._fade_in_start
        if elapsed >= dur:
            self._fade_in_start = None
            self._current_vol = target
            backend.set_volume(target)
            return
        p = max(0.0, min(1.0, elapsed / dur))
        vol = self._fade_in_from_vol + (target - self._fade_in_from_vol) * p
        self._current_vol = vol
        backend.set_volume(vol)

    def _decide_game_channel(self, cfg, g, now):
        if not cfg.get("enabled", True) or not g.get("fresh") or not g.get("in_game") or g.get("mission_ended"):
            self._solo_since = None
            return None

        # 1) 车载音乐条件
        car_pool = self.active_pool("car", cfg)
        in_veh = bool(g.get("driving_motor"))
        if cfg.get("car_passenger") and g.get("seated_motor"):
            in_veh = True
        if cfg.get("car_include_exo") and g.get("driving_exo"):
            in_veh = True
        want_car = bool(cfg.get("car_enabled", True)) and bool(car_pool) and in_veh

        # 2) 独存音乐条件（多人对局且真有队友阵亡、无人已登机撤离、场上仅剩最后 1 名存活潜兵）
        solo_pool = self.active_pool("solo", cfg)
        alive = int(g.get("alive") or 0)
        dead = int(g.get("dead") or 0)
        total = int(g.get("total") or 0)
        extracted = int(g.get("extracted") or 0)
        reinforce_active = bool(g.get("reinforce_active"))

        solo_raw = (
            bool(cfg.get("solo_enabled", True))
            and bool(solo_pool)
            and (total >= 2)
            and (dead >= 1)
            and (extracted == 0)
            and (alive == 1)
        )
        if solo_raw:
            who = cfg.get("solo_who", "self")
            local_alive = bool(g.get("local_alive"))
            if who == "self" and not local_alive:
                solo_raw = False
            elif who == "other" and local_alive:
                solo_raw = False

        already_solo = (self._mode == "solo")
        if solo_raw:
            if already_solo:
                # 音乐已响起后不再因投出增援球而提前中断，持续到队友真正落地复活再平滑淡出
                want_solo = True
            elif reinforce_active:
                # 尚未起歌前已有落地激活的增援球 / 空投复活进行中：不触发并重置 3 秒计时
                self._solo_since = None
                want_solo = False
            else:
                if self._solo_since is None:
                    self._solo_since = now
                want_solo = (now - self._solo_since) >= SOLO_DEBOUNCE_SECS
        else:
            self._solo_since = None
            want_solo = False

        if want_car and want_solo:
            return "solo" if cfg.get("priority") == "solo" else "car"
        if want_car:
            return "car"
        if want_solo:
            return "solo"
        return None

    def _poll_dirs_if_changed(self):
        for ch in ("solo", "car"):
            snap = self._dir_snapshot(channel_dir(ch))
            if snap != self._dir_sig.get(ch):
                self.sync_channel(ch, save_if_changed=True)

    def _run(self):
        com_inited = False
        if sys.platform == "win32":
            try:
                ctypes.windll.ole32.CoInitializeEx(None, 2)  # COINIT_APARTMENTTHREADED（MFPlay 官方推荐）
                com_inited = True
            except Exception:
                pass

        backend = _DualAudioBackend()
        last_poll = 0.0
        last_dir_poll = 0.0
        try:
            while not self._stop_ev.is_set():
                self._wake_ev.clear()
                now = time.monotonic()

                # 定时检测 music/solo 与 music/car 文件夹变动，玩家手动拖放音频自动同步
                if now - last_dir_poll >= DIR_POLL_SECS:
                    last_dir_poll = now
                    self._poll_dirs_if_changed()

                # 读取配置与命令队列
                with self._lock:
                    cfg = _clone_cfg(self._cfg)
                    cmds = list(self._cmd_q)
                    self._cmd_q.clear()
                    vol_dirty = self._volume_dirty
                    self._volume_dirty = False

                # 处理 UI 指令
                for cmd in cmds:
                    op = cmd[0]
                    if op == "preview":
                        _, path, ch = cmd
                        self._car_paused_path = ""
                        if self._play_file(backend, path, ch, cfg):
                            with self._lock:
                                self._mode = "preview"
                                self._preview_channel = ch
                    elif op == "stop_all":
                        self._stop_backend(backend)
                    elif op == "stop_if_channel":
                        if self._mode == cmd[1] or (self._mode == "preview" and self._preview_channel == cmd[1]):
                            self._stop_backend(backend)
                    elif op == "stop_if_path":
                        if self._track_path and _norm(self._track_path) == _norm(cmd[1]):
                            self._stop_backend(backend)
                    elif op == "default_changed":
                        _, ch, new_path = cmd
                        ch_mode = _normalize_mode(cfg.get(f"{ch}_mode"), "default" if ch == "solo" else "shuffle")
                        if ch_mode == "default" and self._mode == ch and not self._paused:
                            self._play_file(backend, new_path, ch, cfg)
                    elif op == "next_track":
                        ch = cmd[1]
                        path = self._pick_track(ch, cfg, advance=True)
                        if path:
                            if self._mode == ch:
                                self._play_file(backend, path, ch, cfg)
                            elif self._mode == "preview" and self._preview_channel == ch:
                                self._play_file(backend, path, ch, cfg)
                            elif ch == "car":
                                self._car_paused_path = ""

                # 定时刷新游戏状态（每 0.2 秒）
                if now - last_poll >= 0.2:
                    last_poll = now
                    g = _parse_game_state()
                    with self._lock:
                        self._game = g
                else:
                    g = self._game

                # 离开任务后清空车载暂停点；若正在播放则平滑淡出而不是硬截断
                in_game_now = bool(g.get("fresh") and g.get("in_game"))
                if self._was_in_game and not in_game_now:
                    self._car_paused_path = ""
                    if self._mode in ("car", "solo"):
                        if self._paused:
                            self._stop_backend(backend)
                        else:
                            self._begin_fade_out(backend, cfg, now)
                self._was_in_game = in_game_now

                # 实时响应音量滑条变化（淡出收尾期间不把音量拉回）
                if vol_dirty and self._mode != "idle" and not self._paused and self._fade_out_start is None:
                    ch = self._preview_channel if self._mode == "preview" else self._mode
                    v = self._calc_volume(cfg, ch)
                    self._current_vol = v
                    backend.set_volume(v)

                # 仲裁游戏触发目标
                want = self._decide_game_channel(cfg, g, now)

                # 若正在试听，但游戏进入真实触发状态，则切到游戏音乐
                if self._mode == "preview":
                    if want is not None:
                        self._stop_backend(backend)
                    else:
                        if backend.state() == "ended":
                            self._stop_backend(backend)
                        self._wake_ev.wait(0.12)
                        continue

                # 状态切换
                if want is None:
                    if self._mode == "car" and in_game_now:
                        if not self._paused:
                            self._fade_out_start = None
                            self._fade_in_start = None
                            backend.pause()
                            with self._lock:
                                self._paused = True
                                self._car_paused_path = self._track_path
                    elif self._mode in ("solo", "car"):
                        # 独存条件结束（例如队友复活）或任务结束：平滑淡出 2 秒后停止，避免突兀截断
                        self._begin_fade_out(backend, cfg, now)
                        self._step_fade_out(backend, now)
                    elif self._mode != "idle":
                        self._stop_backend(backend)
                elif want == "car":
                    pool = self.active_pool("car", cfg)
                    pool_norms = {_norm(p) for p in pool}
                    if not pool:
                        self._stop_backend(backend)
                    elif (self._mode == "car" and self._paused and self._car_paused_path
                          and is_audio_file(self._car_paused_path)
                          and _norm(self._car_paused_path) in pool_norms):
                        v = self._calc_volume(cfg, "car")
                        self._current_vol = v
                        backend.set_volume(v)
                        backend.resume()
                        with self._lock:
                            self._paused = False
                    elif self._mode != "car" or self._paused or self._fade_out_start is not None:
                        self._car_paused_path = ""
                        path = self._pick_track("car", cfg, advance=True)
                        if path and self._play_file(backend, path, "car", cfg):
                            with self._lock:
                                self._mode = "car"
                    else:
                        if backend.state() == "ended":
                            path = self._pick_track("car", cfg, advance=True)
                            if path:
                                self._play_file(backend, path, "car", cfg)
                elif want == "solo":
                    pool = self.active_pool("solo", cfg)
                    if not pool:
                        self._stop_backend(backend)
                    elif self._mode != "solo":
                        self._car_paused_path = ""
                        path = self._pick_track("solo", cfg, advance=True)
                        if path and self._play_file(backend, path, "solo", cfg):
                            with self._lock:
                                self._mode = "solo"
                    else:
                        # 若正在淡出途中再次回到仅剩 1 人，平滑恢复音量继续播放
                        if self._fade_out_start is not None:
                            self._cancel_fade_out_and_recover(backend, cfg, now)
                        self._step_fade_in(backend, cfg, now)
                        if not self._paused and backend.state() == "ended":
                            if cfg.get("solo_loop", True):
                                path = self._pick_track("solo", cfg, advance=True)
                                if path:
                                    self._play_file(backend, path, "solo", cfg)
                            else:
                                with self._lock:
                                    self._paused = True

                # 淡出 / 淡入期间高频推进（~33Hz），保证音量渐变丝滑无台阶感
                wait_s = FADE_STEP_SECS if (self._fade_out_start is not None or self._fade_in_start is not None) else 0.12
                self._wake_ev.wait(wait_s)
        finally:
            backend.close()
            if com_inited:
                try:
                    ctypes.windll.ole32.CoUninitialize()
                except Exception:
                    pass


_singleton = None


def controller():
    global _singleton
    if _singleton is None:
        _singleton = MusicController()
    return _singleton


def start():
    controller().start()


def stop():
    if _singleton is not None:
        _singleton.stop()
