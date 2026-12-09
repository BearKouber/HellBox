r"""「更好的战略配备」自定义天赋/手雷图标生成与 UI 贴图补丁器（方案 B）。

原版天赋图标位于菜单包 3be0bb8b566a8fe0（及大包 21f858a58ab6cce7）：
  - 每张图标是一份独立 texture 资源（356×92，DXT5 / BC3，7 级 mipmap，资源名 hud/<icon>）；
  - 由总材质 0xafa98ef66b673ce3（Stingray Material v10，按 IdString32 升序排列）绑定。

本模块负责：
  1. 用 4× 超采样绘制 7 张与原版绝地潜兵 1 统一风格的纯白/浅灰扁平军事剪影图标（356×92 RGBA）：
       - perk_grenade_frag_01     破片手雷
       - perk_reload_master_01    装填大师
       - perk_driver_license_01   机动车驾驶证
       - perk_mysterious_01       静默协议
       - perk_fortress_core_01    阵地核心
       - perk_scavenger_01        拾荒者
       - perk_orbital_authority_01 轨道火力权限
  2. 将 RGBA PNG 编码为带 7 级 mipmap 的标准 DXT5 (BC3) DDS 纹理字节（纯 Python，零外部工具依赖）；
  3. 精确解析材质 0xafa98ef66b673ce3，按 IdString32 升序插入 7 条 52 字节子材质记录；
  4. 通过 patch_files.py 生成轻量 .patch_N 补丁（仅 ~200KB），不改动任何原版大文件。
"""
import io
import math
import os
import struct
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
if HERE not in sys.path:
    sys.path.insert(0, HERE)

from bundle import murmur64a
import patch_files

ICON_W = 356
ICON_H = 92
MIPS = 7

TEX_TYPE = murmur64a(b"texture")
MAT_TYPE = murmur64a(b"material")
PART_TYPE = murmur64a(b"particles")
PKG_TYPE = murmur64a(b"package")
MENU_MAT_HASH = 0xAFA98EF66B673CE3
REF_PERK_TEX_HASH = murmur64a(b"hud/perk_laser_sight_01")
# 原版天赋图标（如 perk_laser_sight_01）使用的 shader 与通道哈希
PERK_SHADER_H32 = 0xE9FEF583
DIFFUSE_CHAN_H32 = 0x3AA8B87E
CTX_H32 = 0x46F80ADE

UI_BUNDLES = ("3be0bb8b566a8fe0", "21f858a58ab6cce7")
TESLA_BUNDLE = "68e5a323f59aa64c"
TESLA_IDLE_PART = 0x1D62A50107C7B03E
TESLA_RING_PART = 0x7B3698D32D0419A2
# 发射器 e1 (子材质 0x3e0023c7) 原版扩散环贴图自带青蓝色像素，敌人自定义光圈需复制一份去色灰度版供粒子着色
TESLA_RING_BLUE_TEX = 0xF23254C5EC6F3F33
ENEMY_RING_TEX_NAME = "effects/hb_enemy_ring_tex"
ENEMY_RING_TEX_HASH = murmur64a(ENEMY_RING_TEX_NAME.encode("ascii"))
# 电塔范围圈各档大小（相对原版 8 米）：更好的战略配备 ×1.25 → 10 米；阵地核心在此基础上再 ×1.25 / ×0.75。
# 2026-12-04：以前只有 1x / 1.25x 两档，阵地核心放大后圈跟不上。游戏里按电塔当前射程挑最接近的一档。
TESLA_RING_VARIANTS = (
    ("effects/hb_tesla_ring_1x", 1.0),
    ("effects/hb_tesla_ring_125x", 1.25),
    ("effects/hb_tesla_ring_075x", 0.75),
    ("effects/hb_tesla_ring_094x", 0.9375),
    ("effects/hb_tesla_ring_156x", 1.5625),
)
ENEMY_RING_VARIANTS = (
    ("effects/hb_enemy_ring_1x", 1.0),
    ("effects/hb_enemy_ring_125x", 1.25),
    ("effects/hb_enemy_ring_075x", 0.75),
    ("effects/hb_enemy_ring_094x", 0.9375),
    ("effects/hb_enemy_ring_156x", 1.5625),
)
TESLA_RING_NAMES = tuple(n for n, _s in TESLA_RING_VARIANTS)
ENEMY_RING_NAMES = tuple(n for n, _s in ENEMY_RING_VARIANTS)
# 手持烟雾雷 3 秒持续浓烟粒子（基于原版 gameobject_smoke_area 14s 粒子 0xfef263ddb1c8a8a3 克隆缩短寿命，
# 避免重复播放 3 次 wep_handgrenade_smoke 导致「炸三下」，同时不动原版 12~14s 烟雾炮击）
GRENADE_SMOKE_SRC_PART = 0xFEF263DDB1C8A8A3
GRENADE_SMOKE_CLOUD_NAME = "effects/hb_grenade_smoke_cloud"
GRENADE_SMOKE_CLOUD_HASH = murmur64a(GRENADE_SMOKE_CLOUD_NAME.encode("ascii"))
TESLA_RING_VER = "v8_enemy_ring_smoke21_30"


def tesla_ring_ver(cfg=None) -> str:
    try:
        import aura_ring_mod
        tag = aura_ring_mod.version_tag(cfg)
    except Exception:
        tag = "default"
    return f"{TESLA_RING_VER}_{tag}"
ICON_VER = "v5_15icons_custom_perks"
ASSETS_DIR = os.path.join(HERE, "assets", "icons")

CUSTOM_ICON_NAMES = (
    "perk_hb_custom_01",
    "perk_hb_custom_02",
    "perk_hb_custom_03",
    "perk_hb_custom_04",
    "perk_hb_custom_05",
    "perk_hb_custom_06",
    "perk_hb_custom_07",
    "perk_hb_custom_08",
)

ICON_NAMES = (
    "perk_grenade_frag_01",
    "perk_reload_master_01",
    "perk_driver_license_01",
    "perk_mysterious_01",
    "perk_fortress_core_01",
    "perk_scavenger_01",
    "perk_orbital_authority_01",
    *CUSTOM_ICON_NAMES,
)


def idstring32(name: str) -> int:
    return (murmur64a(name.encode("ascii")) >> 32) & 0xFFFFFFFF


# ---------------------------------------------------------------------------
# 1. Stingray Material v10 解析 / 插入 / 序列化
# ---------------------------------------------------------------------------

def parse_material_v10(blob: bytes):
    """解析 Stingray Material v10 -> (version, [(name_h32, raw_record_bytes), ...])。"""
    ver, count = struct.unpack_from("<II", blob, 0)
    if ver != 10:
        raise ValueError(f"不支持的材质版本: {ver}")
    off = 8
    items = []
    for _ in range(count):
        start = off
        name_h32, _shader, _f1, _f2, n_tex = struct.unpack_from("<IIIII", blob, off)
        off += 20 + 12 * n_tex
        n_ctx = struct.unpack_from("<I", blob, off)[0]
        off += 4 + 8 * n_ctx
        n_var = struct.unpack_from("<I", blob, off)[0]
        off += 4 + 16 * n_var
        var_data_len = struct.unpack_from("<I", blob, off)[0]
        off += 4 + var_data_len
        items.append((name_h32, blob[start:off]))
    if off != len(blob):
        raise ValueError(f"材质尾部未对齐: {off} != {len(blob)}")
    return ver, items


def make_perk_submaterial(icon_name: str) -> tuple[int, bytes]:
    """构造与 perk_laser_sight_01 完全同结构的 52 字节子材质记录。"""
    h32 = idstring32(icon_name)
    tex_h64 = murmur64a(("hud/" + icon_name).encode("ascii"))
    rec = struct.pack(
        "<IIIIIIQIIIII",
        h32,
        PERK_SHADER_H32,
        0,
        0,
        1,                 # n_tex = 1
        DIFFUSE_CHAN_H32,  # texture channel
        tex_h64,           # hud/<icon_name>
        1,                 # n_ctx = 1
        CTX_H32,
        0,
        0,                 # n_var = 0
        0,                 # var_data_len = 0
    )
    assert len(rec) == 52
    return h32, rec


def patch_material_v10(blob: bytes, icon_names=ICON_NAMES) -> bytes:
    """往材质表中按 IdString32 升序插入/替换新图标子材质。"""
    ver, items = parse_material_v10(blob)
    by_h32 = {h: r for h, r in items}
    for name in icon_names:
        h32, rec = make_perk_submaterial(name)
        by_h32[h32] = rec
    ordered = sorted(by_h32.items(), key=lambda kv: kv[0])
    out = [struct.pack("<II", ver, len(ordered))]
    out.extend(rec for _, rec in ordered)
    return b"".join(out)


def parse_package(blob: bytes):
    """解析 Stingray .package 清单 -> ([(type_h64, name_h64, (parent_h32, ...)), ...], tail_bytes)。"""
    n = struct.unpack_from("<I", blob, 0)[0]
    off = 4
    items = []
    for _ in range(n):
        t, nm, np = struct.unpack_from("<QQI", blob, off)
        off += 20
        parents = struct.unpack_from(f"<{np}I", blob, off)
        off += 4 * np
        items.append((t, nm, parents))
    return items, blob[off:]


def patch_package(blob: bytes, icon_names=ICON_NAMES) -> bytes:
    """往 .package 清单中按 (type, name) 升序登记新增自定义图标贴图。
    Stingray 加载 bundle 时按启动包里的 .package 清单注册资源；材质引用了未在清单里登记的新贴图会导致在 logos 阶段直接闪退。"""
    items, tail = parse_package(blob)
    by_key = {(t, nm): ps for t, nm, ps in items}
    ref_parents = by_key.get((TEX_TYPE, REF_PERK_TEX_HASH)) or by_key.get((MAT_TYPE, MENU_MAT_HASH))
    if ref_parents is None:
        raise ValueError("在 .package 清单中找不到参考贴图或菜单总材质")
    for name in icon_names:
        tex_h = murmur64a(("hud/" + name).encode("ascii"))
        by_key[(TEX_TYPE, tex_h)] = ref_parents
    ordered = sorted(by_key.items(), key=lambda kv: kv[0])
    out = [struct.pack("<I", len(ordered))]
    for (t, nm), ps in ordered:
        out.append(struct.pack("<QQI", t, nm, len(ps)))
        if ps:
            out.append(struct.pack(f"<{len(ps)}I", *ps))
    out.append(tail)
    return b"".join(out)


def patch_tesla_package(blob: bytes) -> bytes:
    """往 68e5a323f59aa64c 的 .package 清单中按 (type, name) 升序登记电塔范围圈与敌人光环自定义颜色粒子、配套材质及去色贴图。"""
    items, tail = parse_package(blob)
    by_key = {(t, nm): ps for t, nm, ps in items}
    ref_part = by_key.get((PART_TYPE, TESLA_RING_PART))
    ref_mat = by_key.get((MAT_TYPE, TESLA_RING_PART))
    if ref_part is None or ref_mat is None:
        return blob
    for name in (*TESLA_RING_NAMES, *ENEMY_RING_NAMES):
        h = murmur64a(name.encode("ascii"))
        by_key[(PART_TYPE, h)] = ref_part
        by_key[(MAT_TYPE, h)] = ref_mat
    ref_tex = by_key.get((TEX_TYPE, TESLA_RING_BLUE_TEX))
    if ref_tex is not None:
        by_key[(TEX_TYPE, ENEMY_RING_TEX_HASH)] = ref_tex
    smoke_ref_part = by_key.get((PART_TYPE, GRENADE_SMOKE_SRC_PART)) or ref_part
    smoke_ref_mat = by_key.get((MAT_TYPE, GRENADE_SMOKE_SRC_PART)) or ref_mat
    by_key[(PART_TYPE, GRENADE_SMOKE_CLOUD_HASH)] = smoke_ref_part
    by_key[(MAT_TYPE, GRENADE_SMOKE_CLOUD_HASH)] = smoke_ref_mat
    ordered = sorted(by_key.items(), key=lambda kv: kv[0])
    out = [struct.pack("<I", len(ordered))]
    for (t, nm), ps in ordered:
        out.append(struct.pack("<QQI", t, nm, len(ps)))
        if ps:
            out.append(struct.pack(f"<{len(ps)}I", *ps))
    out.append(tail)
    return b"".join(out)


def package_replacements(raw_boot: bytes, icon_names=ICON_NAMES) -> dict[tuple[int, int], bytes]:
    """扫描启动包解压后的 raw 字节，为 UI_BUNDLES 与 TESLA_BUNDLE 对应的 .package 清单生成补丁后的字节流。"""
    from bundle import parse
    want_ui = {int(bn, 16) for bn in UI_BUNDLES}
    want_tesla = int(TESLA_BUNDLE, 16)
    out = {}
    for t, name, variants in parse(raw_boot):
        if t == PKG_TYPE and variants:
            if name in want_ui:
                _lang, off, size = variants[0]
                out[(t, name)] = patch_package(raw_boot[off:off + size], icon_names)
            elif name == want_tesla:
                _lang, off, size = variants[0]
                out[(t, name)] = patch_tesla_package(raw_boot[off:off + size])
    return out


def stale(contents_dir: str) -> bool:
    """UI 图标补丁或电塔范围圈粒子补丁是否缺失或版本过期。"""
    rec_all = patch_files.load_record()
    for bn in UI_BUNDLES:
        if os.path.exists(os.path.join(contents_dir, bn)):
            if not patch_files.installed(contents_dir, bn):
                return True
            rec = rec_all.get(bn)
            if not rec or rec.get("ver") != ICON_VER:
                return True
    if os.path.exists(os.path.join(contents_dir, TESLA_BUNDLE)):
        if not patch_files.installed(contents_dir, TESLA_BUNDLE):
            return True
        rec = rec_all.get(TESLA_BUNDLE)
        if not rec or rec.get("ver") != tesla_ring_ver():
            return True
    return False


# ---------------------------------------------------------------------------
# 2. 纯 Python DXT5 (BC3) + 7 级 Mipmap DDS 编码器
# ---------------------------------------------------------------------------

def _rgb_to_565(r: int, g: int, b: int) -> int:
    return ((r >> 3) << 11) | ((g >> 2) << 5) | (b >> 3)


def _encode_dxt5_block(rgba_4x4) -> bytes:
    """将一个 4x4 RGBA 像素块编码为 16 字节 BC3/DXT5。
    图标为纯白/浅灰剪影 + 精细 Alpha，这里针对高保真 Alpha 与平滑灰度做了专门优化。"""
    # --- Alpha 8 字节 (BC4 / DXT5 alpha) ---
    alphas = [p[3] for p in rgba_4x4]
    a_min, a_max = min(alphas), max(alphas)
    if a_min == a_max:
        alpha_bytes = struct.pack("<BB", a_max, a_min) + b"\x00" * 6
    else:
        # 8-alpha 线性插值模式 (a0 > a1)
        a0, a1 = a_max, a_min
        if a0 == a1:
            a0 = min(255, a0 + 1)
        pal = [
            a0,
            a1,
            (6 * a0 + 1 * a1) // 7,
            (5 * a0 + 2 * a1) // 7,
            (4 * a0 + 3 * a1) // 7,
            (3 * a0 + 4 * a1) // 7,
            (2 * a0 + 5 * a1) // 7,
            (1 * a0 + 6 * a1) // 7,
        ]
        bits = 0
        for i, a in enumerate(alphas):
            best_j = 0
            best_d = 999
            for j, pv in enumerate(pal):
                d = abs(a - pv)
                if d < best_d:
                    best_d = d
                    best_j = j
            bits |= (best_j & 7) << (3 * i)
        alpha_bytes = struct.pack("<BB", a0, a1) + bits.to_bytes(6, "little")

    # --- Color 8 字节 (BC1 / DXT1 4 色模式) ---
    # 仅考虑非全透明像素计算主色范围，避免透明黑边拉黑边缘颜色
    vis = [p for p in rgba_4x4 if p[3] > 0]
    if not vis:
        c0 = c1 = 0
        cbits = 0
    else:
        lums = [p[0] * 30 + p[1] * 59 + p[2] * 11 for p in vis]
        hi = vis[lums.index(max(lums))]
        lo = vis[lums.index(min(lums))]
        c0 = _rgb_to_565(hi[0], hi[1], hi[2])
        c1 = _rgb_to_565(lo[0], lo[1], lo[2])
        if c0 < c1:
            c0, c1 = c1, c0
            hi, lo = lo, hi
        if c0 == c1:
            cbits = 0
        else:
            r0, g0, b0 = (c0 >> 11) * 255 // 31, ((c0 >> 5) & 63) * 255 // 63, (c0 & 31) * 255 // 31
            r1, g1, b1 = (c1 >> 11) * 255 // 31, ((c1 >> 5) & 63) * 255 // 63, (c1 & 31) * 255 // 31
            cpal = (
                (r0, g0, b0),
                (r1, g1, b1),
                ((2 * r0 + r1) // 3, (2 * g0 + g1) // 3, (2 * b0 + b1) // 3),
                ((r0 + 2 * r1) // 3, (g0 + 2 * g1) // 3, (b0 + 2 * b1) // 3),
            )
            cbits = 0
            for i, p in enumerate(rgba_4x4):
                pr, pg, pb = p[0], p[1], p[2]
                best_j = 0
                best_d = 1 << 30
                for j, (cr, cg, cb) in enumerate(cpal):
                    d = (pr - cr) ** 2 + (pg - cg) ** 2 + (pb - cb) ** 2
                    if d < best_d:
                        best_d = d
                        best_j = j
                cbits |= (best_j & 3) << (2 * i)

    color_bytes = struct.pack("<HHI", c0, c1, cbits)
    return alpha_bytes + color_bytes


# 原版 UI 贴图资源末尾的 4 字节 texture_category IdString32（与 perk_laser_sight_01 完全一致，总长 44532B）
UI_TEX_TRAILER = bytes.fromhex("dd97c02f")


def encode_dds_dxt5(img, mips: int = MIPS) -> bytes:
    """PIL RGBA Image -> 带指定层数 mipmap 与引擎 4B 尾码的标准 DXT5 texture 资源字节流。"""
    from PIL import Image

    img = img.convert("RGBA")
    w, h = img.size
    linear_size = max(1, (w + 3) // 4) * max(1, (h + 3) // 4) * 16

    # DDS Header (128 bytes)
    # flags: CAPS | HEIGHT | WIDTH | PIXELFORMAT | MIPMAPCOUNT | LINEARSIZE = 0x000A1007
    # caps:  COMPLEX | TEXTURE | MIPMAP = 0x00401008
    hdr = bytearray(128)
    hdr[0:4] = b"DDS "
    struct.pack_into("<IIIIIII", hdr, 4, 124, 0x000A1007, h, w, linear_size, 0, mips)
    # PixelFormat at offset 76 (size=32, flags=DDPF_FOURCC=4, fourCC=DXT5)
    struct.pack_into("<II", hdr, 76, 32, 0x4)
    hdr[84:88] = b"DXT5"
    struct.pack_into("<I", hdr, 108, 0x00401008)

    chunks = [bytes(hdr)]
    cur = img
    cw, ch = w, h
    for level in range(mips):
        if level > 0:
            cw = max(1, cw // 2)
            ch = max(1, ch // 2)
            cur = img.resize((cw, ch), Image.Resampling.LANCZOS)
        px = cur.load()
        bw = max(1, (cw + 3) // 4)
        bh = max(1, (ch + 3) // 4)
        lvl_buf = bytearray(bw * bh * 16)
        pos = 0
        for by in range(bh):
            for bx in range(bw):
                block = []
                for dy in range(4):
                    yy = min(ch - 1, by * 4 + dy)
                    for dx in range(4):
                        xx = min(cw - 1, bx * 4 + dx)
                        block.append(px[xx, yy])
                lvl_buf[pos:pos + 16] = _encode_dxt5_block(block)
                pos += 16
        chunks.append(bytes(lvl_buf))
    chunks.append(UI_TEX_TRAILER)
    return b"".join(chunks)


# ---------------------------------------------------------------------------
# 3. 4 张绝地潜兵 1 原版风格图标绘制器（4× 超采样抗锯齿）
# ---------------------------------------------------------------------------

def _canvas():
    from PIL import Image, ImageDraw
    s = 4
    im = Image.new("RGBA", (ICON_W * s, ICON_H * s), (0, 0, 0, 0))
    return im, ImageDraw.Draw(im), s


def _finish(im):
    from PIL import Image
    return im.resize((ICON_W, ICON_H), Image.Resampling.LANCZOS)


def _draw_grenade_body(d, s, col=(218, 218, 218, 255)):
    """与原版 perk_grenade_incendiary_01 左侧完全同构图同比例的横向手雷剪影。"""
    # 左侧拉环/引信帽
    d.rectangle([36 * s, 28 * s, 49 * s, 64 * s], fill=col)
    d.rectangle([49 * s, 39 * s, 60 * s, 53 * s], fill=col)
    # 颈部
    d.polygon([
        (60 * s, 31 * s), (76 * s, 31 * s), (76 * s, 61 * s), (60 * s, 61 * s)
    ], fill=col)
    # 弹体主轮廓（两头凸起、中间略收、右侧切角，还原原版手雷外形）
    d.polygon([
        (76 * s, 19 * s), (109 * s, 19 * s), (114 * s, 23 * s),
        (169 * s, 23 * s), (175 * s, 19 * s), (206 * s, 19 * s),
        (214 * s, 27 * s), (214 * s, 65 * s), (206 * s, 73 * s),
        (175 * s, 73 * s), (169 * s, 69 * s), (114 * s, 69 * s),
        (109 * s, 73 * s), (76 * s, 73 * s),
    ], fill=col)
    # 右端上下小刻槽（透明挖空）
    d.rectangle([198 * s, 18 * s, 202 * s, 23 * s], fill=(0, 0, 0, 0))
    d.rectangle([198 * s, 69 * s, 202 * s, 74 * s], fill=(0, 0, 0, 0))


def draw_perk_grenade_frag():
    """破片手雷：原版横向手雷 + 右侧锐利破片星爆。"""
    im, d, s = _canvas()
    _draw_grenade_body(d, s, (215, 215, 215, 255))

    # 右侧多芒破片星爆（主亮白 + 内部高亮核心 + 飞溅破片）
    cx, cy = 278 * s, 46 * s
    outer_pts = []
    n_rays = 10
    radii_out = [38, 28, 35, 25, 37, 27, 34, 24, 36, 26]
    for i in range(n_rays * 2):
        ang = -math.pi / 2 + i * math.pi / n_rays
        r = (radii_out[i // 2] if i % 2 == 0 else 14) * s
        outer_pts.append((cx + r * math.cos(ang), cy + r * math.sin(ang)))
    d.polygon(outer_pts, fill=(235, 235, 235, 255))

    # 中心亮核
    inner_pts = []
    for i in range(16):
        ang = i * math.pi / 8
        r = (16 if i % 2 == 0 else 8) * s
        inner_pts.append((cx + r * math.cos(ang), cy + r * math.sin(ang)))
    d.polygon(inner_pts, fill=(255, 255, 255, 255))

    # 4 枚外飞破片小菱形
    shards = [(240, 17, 5), (314, 20, 6), (318, 72, 5), (242, 76, 4)]
    for sx, sy, sr in shards:
        d.polygon([
            (sx * s, (sy - sr) * s), ((sx + sr) * s, sy * s),
            (sx * s, (sy + sr) * s), ((sx - sr) * s, sy * s),
        ], fill=(245, 245, 245, 235))
    return _finish(im)


def draw_perk_reload_master():
    """装填大师：三发并排重型弹药/弹匣剪影 + 右侧粗壮双循环装填箭头 + 放射背光。"""
    from PIL import Image, ImageDraw
    im, d, s = _canvas()

    # 柔和放射背光（呼应 perk_strong_arm_01 的风格）
    cx_bg, cy_bg = 178 * s, 54 * s
    for a_deg in (-65, -42, -18, 6, 30, 54):
        a0 = math.radians(a_deg - 7)
        a1 = math.radians(a_deg + 7)
        r = 165 * s
        d.polygon([
            (cx_bg, cy_bg),
            (cx_bg + r * math.cos(a0), cy_bg - r * math.sin(a0)),
            (cx_bg + r * math.cos(a1), cy_bg - r * math.sin(a1)),
        ], fill=(255, 255, 255, 34))

    # 左侧：3 枚斜排重型炮弹/弹匣（从左到右渐亮，营造满弹/扩容感）
    shells = [(74, 150), (104, 200), (134, 255)]
    for x0, alpha in shells:
        col = (242, 242, 242, alpha)
        # 弹头弧顶 + 弹壳主体 + 底缘
        d.polygon([
            ((x0 + 10) * s, 16 * s),
            ((x0 + 18) * s, 30 * s),
            ((x0 + 20) * s, 72 * s),
            ((x0 + 23) * s, 72 * s),
            ((x0 + 23) * s, 78 * s),
            ((x0 - 3) * s, 78 * s),
            ((x0 - 3) * s, 72 * s),
            ((x0 + 0) * s, 72 * s),
            ((x0 + 2) * s, 30 * s),
        ], fill=col)
        # 弹壳颈槽
        d.rectangle([(x0 + 2) * s, 36 * s, (x0 + 18) * s, 39 * s], fill=(0, 0, 0, 0))

    # 右侧：粗壮双圆弧循环装填箭头
    rcx, rcy = 236 * s, 46 * s
    r_out, r_in = 33 * s, 21 * s

    def draw_arc_arrow(start_deg, end_deg, head_deg, col):
        pts_out = []
        pts_in = []
        steps = 28
        for i in range(steps + 1):
            ang = math.radians(start_deg + (end_deg - start_deg) * i / steps)
            pts_out.append((rcx + r_out * math.cos(ang), rcy + r_out * math.sin(ang)))
            pts_in.append((rcx + r_in * math.cos(ang), rcy + r_in * math.sin(ang)))
        d.polygon(pts_out + list(reversed(pts_in)), fill=col)
        # 箭头三角
        ha = math.radians(head_deg)
        r_mid = (r_out + r_in) / 2
        tx, ty = rcx + r_mid * math.cos(ha), rcy + r_mid * math.sin(ha)
        # 切线方向（顺时针）
        tang_x, tang_y = -math.sin(ha), math.cos(ha)
        rad_x, rad_y = math.cos(ha), math.sin(ha)
        tip = (tx + tang_x * 16 * s, ty + tang_y * 16 * s)
        p1 = (tx - tang_x * 4 * s + rad_x * 13 * s, ty - tang_y * 4 * s + rad_y * 13 * s)
        p2 = (tx - tang_x * 4 * s - rad_x * 13 * s, ty - tang_y * 4 * s - rad_y * 13 * s)
        d.polygon([tip, p1, p2], fill=col)

    draw_arc_arrow(-150, -20, -20, (250, 250, 250, 255))
    draw_arc_arrow(30, 160, 160, (250, 250, 250, 255))

    # 循环中心加粗 "+" 号（代表备弹扩容/满弹补给）
    d.rectangle([rcx - 11 * s, rcy - 3.5 * s, rcx + 11 * s, rcy + 3.5 * s], fill=(255, 255, 255, 255))
    d.rectangle([rcx - 3.5 * s, rcy - 11 * s, rcx + 3.5 * s, rcy + 11 * s], fill=(255, 255, 255, 255))
    return _finish(im)


def draw_perk_driver_license():
    """机动车驾驶证：右侧厚重方向盘剪影 + 左侧渐隐残影与高速速度线。"""
    im, d, s = _canvas()

    # 左侧：3 层方向盘残影（呼应心肺加速器的速度残影语言）
    for ox, alpha in ((118, 55), (156, 105), (194, 165)):
        cx, cy = ox * s, 46 * s
        r_o, r_i = 34 * s, 24 * s
        d.ellipse([cx - r_o, cy - r_o, cx + r_o, cy + r_o], fill=(230, 230, 230, alpha))
        d.ellipse([cx - r_i, cy - r_i, cx + r_i, cy + r_i], fill=(0, 0, 0, 0))

    # 高速锐利速度线（斜切贯穿左侧）
    lines = [
        (36, 20, 178, 25, 195),
        (24, 35, 165, 41, 230),
        (46, 51, 175, 57, 230),
        (30, 67, 182, 72, 185),
    ]
    for x0, y0, x1, y1, al in lines:
        d.polygon([
            (x0 * s, (y0 + 2) * s), (x1 * s, y0 * s),
            ((x1 - 6) * s, y1 * s), ((x0 - 4) * s, (y1 - 1) * s),
        ], fill=(240, 240, 240, al))

    # 右侧主方向盘（纯白实心外圈 + 三辐条 + 中心轮毂）
    cx, cy = 248 * s, 46 * s
    r_o, r_i = 36 * s, 25 * s
    d.ellipse([cx - r_o, cy - r_o, cx + r_o, cy + r_o], fill=(250, 250, 250, 255))
    d.ellipse([cx - r_i, cy - r_i, cx + r_i, cy + r_i], fill=(0, 0, 0, 0))
    # 中心轮毂
    d.ellipse([cx - 10 * s, cy - 10 * s, cx + 10 * s, cy + 10 * s], fill=(250, 250, 250, 255))
    # 三辐条（左、右略向下倾 + 正下方）
    for ang_deg in (195, -15, 90):
        ang = math.radians(ang_deg)
        px, py = -math.sin(ang) * 5.2 * s, math.cos(ang) * 5.2 * s
        ex, ey = cx + math.cos(ang) * 29 * s, cy + math.sin(ang) * 29 * s
        d.polygon([
            (cx + px, cy + py), (cx - px, cy - py),
            (ex - px * 0.85, ey - py * 0.85), (ex + px * 0.85, ey + py * 0.85),
        ], fill=(250, 250, 250, 255))
    # 轮毂中心小孔
    d.ellipse([cx - 3.5 * s, cy - 3.5 * s, cx + 3.5 * s, cy + 3.5 * s], fill=(0, 0, 0, 0))

    # 最右侧小双箭头 >>（极速冲刺感）
    for bx, al in ((298, 245), (314, 175)):
        d.polygon([
            (bx * s, 28 * s), ((bx + 14) * s, 46 * s), (bx * s, 64 * s),
            ((bx - 6) * s, 64 * s), ((bx + 8) * s, 46 * s), ((bx - 6) * s, 28 * s),
        ], fill=(255, 255, 255, al))
    return _finish(im)


def draw_perk_mysterious():
    """我很神秘：渐隐潜行潜兵剪影（从实到虚消散）+ 醒目问号与隐匿视线遮断。"""
    im, d, s = _canvas()

    # 从左到右逐渐“隐身”的 5 个简化潜兵剪影（反向心肺：越靠右越透明消失）
    def draw_diver(cx, alpha):
        col = (242, 242, 242, alpha)
        # 头盔
        d.ellipse([(cx - 13) * s, 10 * s, (cx + 13) * s, 36 * s], fill=col)
        # 躯干 + 披风下摆
        d.polygon([
            ((cx - 18) * s, 40 * s), ((cx + 18) * s, 40 * s),
            ((cx + 26) * s, 84 * s), ((cx - 26) * s, 84 * s),
        ], fill=col)
        # 潜兵标志性头盔护目镜横条（半透切口）
        if alpha >= 120:
            d.rectangle([(cx - 9) * s, 20 * s, (cx + 9) * s, 25 * s], fill=(0, 0, 0, 0))

    for cx, al in ((62, 245), (104, 165), (146, 100), (188, 52)):
        draw_diver(cx, al)

    # 右侧：虚线侦察圆环（象征“雷达扫不到”）+ 居中大问号
    qcx, qcy = 258 * s, 46 * s
    r_o, r_i = 36 * s, 31 * s
    for k in range(12):
        a0 = math.radians(k * 30 + 4)
        a1 = math.radians(k * 30 + 21)
        pts = []
        for t in range(7):
            ang = a0 + (a1 - a0) * t / 6
            pts.append((qcx + r_o * math.cos(ang), qcy + r_o * math.sin(ang)))
        for t in range(6, -1, -1):
            ang = a0 + (a1 - a0) * t / 6
            pts.append((qcx + r_i * math.cos(ang), qcy + r_i * math.sin(ang)))
        d.polygon(pts, fill=(235, 235, 235, 165))

    # 锐利几何问号 '?'
    # 问号上半弧
    ar_o, ar_i = 17 * s, 9 * s
    acx, acy = qcx, 33 * s
    pts_o, pts_i = [], []
    for i in range(25):
        ang = math.radians(-190 + 265 * i / 24)
        pts_o.append((acx + ar_o * math.cos(ang), acy + ar_o * math.sin(ang)))
        pts_i.append((acx + ar_i * math.cos(ang), acy + ar_i * math.sin(ang)))
    d.polygon(pts_o + list(reversed(pts_i)), fill=(255, 255, 255, 255))
    # 问号弯钩竖段
    d.polygon([
        (acx + 1 * s, 44 * s), (acx + 9 * s, 44 * s),
        (acx + 4.5 * s, 58 * s), (acx - 4.5 * s, 58 * s),
    ], fill=(255, 255, 255, 255))
    # 问号底点
    d.ellipse([qcx - 5.5 * s, 63 * s, qcx + 5.5 * s, 74 * s], fill=(255, 255, 255, 255))
    return _finish(im)


def draw_perk_fortress_core():
    """阵地核心：左侧自动防御炮台剪影 + 向外扩散的阵地范围波纹 + 右侧厚重防御盾徽与菱形核心强化。"""
    im, d, s = _canvas()

    # 中段：从炮台向外扩散的 3 道同心弧形防区波纹（象征 30m 阵地覆盖圈）
    wx, wy = 112 * s, 48 * s
    for r_mid, thick, a0_deg, a1_deg, al in (
        (68, 4.5, -52, 46, 155),
        (90, 4.0, -46, 40, 105),
        (112, 3.5, -40, 34, 62),
    ):
        ro = (r_mid + thick * 0.5) * s
        ri = (r_mid - thick * 0.5) * s
        pts_o, pts_i = [], []
        steps = 28
        for i in range(steps + 1):
            ang = math.radians(a0_deg + (a1_deg - a0_deg) * i / steps)
            pts_o.append((wx + ro * math.cos(ang), wy + ro * math.sin(ang)))
            pts_i.append((wx + ri * math.cos(ang), wy + ri * math.sin(ang)))
        d.polygon(pts_o + list(reversed(pts_i)), fill=(238, 238, 238, al))

    # 左侧：标志性自动炮台剪影（三脚架底座 + 装甲炮塔机身 + 双联枪管 + 顶部感应雷达）
    col_t = (246, 246, 246, 255)
    # 地面基座与三脚斜撑
    d.polygon([(46 * s, 80 * s), (138 * s, 80 * s), (132 * s, 74 * s), (52 * s, 74 * s)], fill=(215, 215, 215, 230))
    d.polygon([(58 * s, 75 * s), (70 * s, 75 * s), (86 * s, 50 * s), (76 * s, 50 * s)], fill=col_t)
    d.polygon([(114 * s, 75 * s), (126 * s, 75 * s), (108 * s, 50 * s), (98 * s, 50 * s)], fill=col_t)
    d.rectangle([86 * s, 50 * s, 98 * s, 75 * s], fill=col_t)
    # 旋转基座颈环
    d.rectangle([76 * s, 44 * s, 108 * s, 51 * s], fill=(225, 225, 225, 255))
    # 炮塔装甲机匣（带斜切棱角）
    d.polygon([
        (56 * s, 26 * s), (112 * s, 22 * s), (122 * s, 29 * s),
        (122 * s, 43 * s), (64 * s, 45 * s), (56 * s, 39 * s),
    ], fill=col_t)
    # 炮塔机匣侧面镂空装饰缝
    d.rectangle([66 * s, 31 * s, 92 * s, 35 * s], fill=(0, 0, 0, 0))
    # 顶部传感器圆顶与短天线
    d.polygon([(78 * s, 16 * s), (98 * s, 16 * s), (103 * s, 23 * s), (73 * s, 23 * s)], fill=(235, 235, 235, 255))
    d.rectangle([85 * s, 9 * s, 89 * s, 17 * s], fill=(235, 235, 235, 255))
    # 双联粗枪管（向右略微上扬） + 枪口制退器
    d.polygon([(120 * s, 25 * s), (168 * s, 22 * s), (168 * s, 29 * s), (120 * s, 32 * s)], fill=(255, 255, 255, 255))
    d.polygon([(120 * s, 34 * s), (162 * s, 32 * s), (162 * s, 38 * s), (120 * s, 40 * s)], fill=(232, 232, 232, 255))
    d.rectangle([166 * s, 20 * s, 173 * s, 31 * s], fill=(255, 255, 255, 255))

    # 右侧：厚重六边形军事盾徽（象征防御/阵地核心）+ 中心棱晶核
    sx, sy = 266 * s, 47 * s
    d.polygon([
        (sx, sy - 34 * s),
        (sx + 30 * s, sy - 22 * s),
        (sx + 27 * s, sy + 9 * s),
        (sx, sy + 35 * s),
        (sx - 27 * s, sy + 9 * s),
        (sx - 30 * s, sy - 22 * s),
    ], fill=(248, 248, 248, 255))
    # 盾内镂空框（留出厚边框）
    d.polygon([
        (sx, sy - 24 * s),
        (sx + 20 * s, sy - 15 * s),
        (sx + 18 * s, sy + 6 * s),
        (sx, sy + 24 * s),
        (sx - 18 * s, sy + 6 * s),
        (sx - 20 * s, sy - 15 * s),
    ], fill=(0, 0, 0, 0))
    # 盾徽中央高亮菱形「阵地核心」
    d.polygon([
        (sx, sy - 15 * s),
        (sx + 12 * s, sy - 1 * s),
        (sx, sy + 14 * s),
        (sx - 12 * s, sy - 1 * s),
    ], fill=(255, 255, 255, 255))

    # 最右侧双向上强化人字箭头（象征攻/防/速全属性 +25%）
    for ay, al in ((36, 255), (56, 195)):
        ax = 314 * s
        d.polygon([
            (ax, (ay - 12) * s), (ax + 14 * s, (ay + 2) * s), (ax + 14 * s, (ay + 9) * s),
            (ax, (ay - 5) * s), (ax - 14 * s, (ay + 9) * s), (ax - 14 * s, (ay + 2) * s),
        ], fill=(255, 255, 255, al))
    return _finish(im)


def draw_perk_scavenger():
    """拾荒者：3 枚从暗到亮递增的经典研究样本棱晶胶囊 + 右侧阶梯增伤条与爆发上扬箭头。"""
    im, d, s = _canvas()

    # 柔和放射背光（偏右侧爆发点）
    cx_bg, cy_bg = 266 * s, 50 * s
    for a_deg in (-65, -35, -5, 25, 55):
        a0 = math.radians(a_deg - 8)
        a1 = math.radians(a_deg + 8)
        r = 140 * s
        d.polygon([
            (cx_bg, cy_bg),
            (cx_bg + r * math.cos(a0), cy_bg - r * math.sin(a0)),
            (cx_bg + r * math.cos(a1), cy_bg - r * math.sin(a1)),
        ], fill=(255, 255, 255, 30))

    # 左侧：3 枚绝地潜兵经典「研究样本」棱晶剪影（由左到右渐亮递增，象征收集叠加）
    def draw_sample_crystal(cx, cy, scale_h, alpha):
        col = (245, 245, 245, alpha)
        w = 13 * scale_h * s
        h = 30 * scale_h * s
        # 主体六边形棱晶
        d.polygon([
            (cx, cy - h),
            (cx + w, cy - h * 0.42),
            (cx + w, cy + h * 0.42),
            (cx, cy + h),
            (cx - w, cy + h * 0.42),
            (cx - w, cy - h * 0.42),
        ], fill=col)
        # 内部刻面切口（打造样本管/结晶的立体辨识度）
        if alpha >= 140:
            iw = w * 0.46
            ih = h * 0.48
            d.polygon([
                (cx, cy - ih),
                (cx + iw, cy),
                (cx, cy + ih),
                (cx - iw, cy),
            ], fill=(0, 0, 0, 0))
            # 中心亮核点
            cw = w * 0.22
            ch = h * 0.22
            d.polygon([
                (cx, cy - ch),
                (cx + cw, cy),
                (cx, cy + ch),
                (cx - cw, cy),
            ], fill=(255, 255, 255, alpha))
        # 上下样本底座金属环片
        d.rectangle([cx - w * 0.65, cy + h + 2 * s, cx + w * 0.65, cy + h + 5.5 * s], fill=(235, 235, 235, min(255, int(alpha * 0.85))))

    draw_sample_crystal(62 * s, 51 * s, 0.78, 105)
    draw_sample_crystal(106 * s, 48 * s, 0.90, 175)
    draw_sample_crystal(154 * s, 44 * s, 1.04, 255)

    # 中段：3 级阶梯增幅柱（象征每捡一个样本 +5% 叠层成长）
    bars = [(194, 56, 78, 155), (210, 44, 78, 205), (226, 30, 78, 255)]
    for bx, by0, by1, al in bars:
        d.rectangle([bx * s, by0 * s, (bx + 11) * s, by1 * s], fill=(245, 245, 245, al))

    # 右侧：锐利粗壮的向上爆发增伤箭簇 + 箭身内嵌 "+" 号
    ax = 282 * s
    d.polygon([
        (ax, 12 * s),
        (ax + 34 * s, 44 * s),
        (ax + 16 * s, 44 * s),
        (ax + 16 * s, 78 * s),
        (ax - 16 * s, 78 * s),
        (ax - 16 * s, 44 * s),
        (ax - 34 * s, 44 * s),
    ], fill=(252, 252, 252, 255))
    # 箭身内部镂空 "+" 号
    d.rectangle([ax - 10 * s, 53 * s, ax + 10 * s, 59 * s], fill=(0, 0, 0, 0))
    d.rectangle([ax - 3 * s, 46 * s, ax + 3 * s, 66 * s], fill=(0, 0, 0, 0))
    return _finish(im)


def draw_perk_orbital_authority():
    """轨道火力权限：全幅平铺的超级地球轨道指挥权徽（展开三层军事飞翼 + 中央六角指挥星盾 + 底部双层军阶人字）。"""
    im, d, s = _canvas()
    cx, cy = 178 * s, 34 * s

    # 全幅展开的左右对称三层硬朗军事飞翼（横向铺满 356×92）
    for side in (-1, 1):
        # 上翼主刃
        d.polygon([
            (cx + side * 31 * s, cy - 14.5 * s),
            (cx + side * 154 * s, cy - 24.5 * s),
            (cx + side * 140 * s, cy - 10.0 * s),
            (cx + side * 35 * s, cy - 3.5 * s),
        ], fill=(250, 250, 250, 252))

        # 中翼副刃
        d.polygon([
            (cx + side * 34 * s, cy + 1.5 * s),
            (cx + side * 124 * s, cy - 5.5 * s),
            (cx + side * 110 * s, cy + 7.5 * s),
            (cx + side * 32 * s, cy + 11.5 * s),
        ], fill=(240, 240, 240, 210))

        # 下翼短刃
        d.polygon([
            (cx + side * 30 * s, cy + 16.0 * s),
            (cx + side * 90 * s, cy + 12.0 * s),
            (cx + side * 77 * s, cy + 23.0 * s),
            (cx + side * 26 * s, cy + 25.5 * s),
        ], fill=(230, 230, 230, 165))

        # 上翼外段战术分缝镂空（增强军工机械质感）
        d.polygon([
            (cx + side * 106 * s, cy - 22.5 * s),
            (cx + side * 112 * s, cy - 23.0 * s),
            (cx + side * 103 * s, cy - 7.0 * s),
            (cx + side * 97 * s, cy - 6.5 * s),
        ], fill=(0, 0, 0, 0))

    # 中央厚重六边形指挥盾章
    def shield_pts(rx_t, ry_t, rx_b, ry_b):
        return [
            (cx, cy - ry_t),
            (cx + rx_t, cy - ry_t * 0.44),
            (cx + rx_b, cy + ry_b * 0.42),
            (cx, cy + ry_b),
            (cx - rx_b, cy + ry_b * 0.42),
            (cx - rx_t, cy - ry_t * 0.44),
        ]

    # 盾外透明隔离带，确保与两侧飞翼利落分离
    d.polygon(shield_pts(31.5 * s, 29.0 * s, 28.0 * s, 29.0 * s), fill=(0, 0, 0, 0))
    # 盾徽主体厚框与内镂空
    d.polygon(shield_pts(27.0 * s, 25.5 * s, 23.8 * s, 25.5 * s), fill=(252, 252, 252, 255))
    d.polygon(shield_pts(20.0 * s, 19.0 * s, 17.4 * s, 19.0 * s), fill=(0, 0, 0, 0))

    # 盾徽中央锐利五角指挥星（超级地球最高火力权限象征）
    star = []
    for i in range(10):
        ang = -math.pi / 2 + i * math.pi / 5
        r = (15.5 if i % 2 == 0 else 6.4) * s
        star.append((cx + r * math.cos(ang), cy + 0.6 * s + r * math.sin(ang)))
    d.polygon(star, fill=(255, 255, 255, 255))

    # 盾徽正下方：双层加粗向上军阶强化人字（^^）
    for vy, al, hw in ((71.5, 255, 32), (82.5, 195, 24)):
        d.polygon([
            (cx, (vy - 8.2) * s),
            (cx + hw * s, (vy + 1.6) * s),
            (cx + hw * s, (vy + 7.4) * s),
            (cx, (vy - 2.2) * s),
            (cx - hw * s, (vy + 7.4) * s),
            (cx - hw * s, (vy + 1.6) * s),
        ], fill=(255, 255, 255, al))

    return _finish(im)


def draw_perk_hb_custom_01():
    """自定义天赋徽章 01 · 突击矛头：横向突刺矛头 + 双层前冲人字箭头 + 速度线。"""
    im, d, s = _canvas()
    # 左侧速度流线
    for x0, y0, x1, h, al in ((36, 22, 148, 5, 130), (22, 43, 168, 7, 200), (42, 65, 148, 5, 130)):
        d.polygon([
            (x0 * s, y0 * s), (x1 * s, y0 * s),
            ((x1 - 8) * s, (y0 + h) * s), ((x0 - 6) * s, (y0 + h) * s),
        ], fill=(238, 238, 238, al))
    # 中段双层向右冲锋人字
    for bx, al in ((146, 175), (178, 235)):
        d.polygon([
            (bx * s, 16 * s), ((bx + 28) * s, 46 * s), (bx * s, 76 * s),
            ((bx - 12) * s, 76 * s), ((bx + 16) * s, 46 * s), ((bx - 12) * s, 16 * s),
        ], fill=(246, 246, 246, al))
    # 右侧锋利主矛头（带内部镂空锋槽）
    d.polygon([
        (216 * s, 12 * s), (326 * s, 46 * s), (216 * s, 80 * s), (236 * s, 46 * s),
    ], fill=(255, 255, 255, 255))
    d.polygon([
        (246 * s, 38 * s), (298 * s, 46 * s), (246 * s, 54 * s),
    ], fill=(0, 0, 0, 0))
    return _finish(im)


def draw_perk_hb_custom_02():
    """自定义天赋徽章 02 · 重装堡垒：中央重型装甲盾徽 + 两侧倾斜装甲翼板。"""
    im, d, s = _canvas()
    cx, cy = 178 * s, 46 * s
    # 左右对称装甲翼板
    for side in (-1, 1):
        d.polygon([
            (cx + side * 44 * s, 22 * s), (cx + side * 124 * s, 16 * s),
            (cx + side * 112 * s, 42 * s), (cx + side * 46 * s, 42 * s),
        ], fill=(235, 235, 235, 200))
        d.polygon([
            (cx + side * 44 * s, 50 * s), (cx + side * 106 * s, 50 * s),
            (cx + side * 92 * s, 74 * s), (cx + side * 40 * s, 70 * s),
        ], fill=(220, 220, 220, 155))
    # 中央厚重六角盾徽
    d.polygon([
        (cx, 10 * s), (cx + 38 * s, 22 * s), (cx + 34 * s, 56 * s),
        (cx, 84 * s), (cx - 34 * s, 56 * s), (cx - 38 * s, 22 * s),
    ], fill=(255, 255, 255, 255))
    d.polygon([
        (cx, 20 * s), (cx + 27 * s, 29 * s), (cx + 24 * s, 53 * s),
        (cx, 73 * s), (cx - 24 * s, 53 * s), (cx - 27 * s, 29 * s),
    ], fill=(0, 0, 0, 0))
    # 盾芯加固十字装甲块
    d.rectangle([cx - 6 * s, 28 * s, cx + 6 * s, 64 * s], fill=(255, 255, 255, 255))
    d.rectangle([cx - 18 * s, 40 * s, cx + 18 * s, 50 * s], fill=(255, 255, 255, 255))
    return _finish(im)


def draw_perk_hb_custom_03():
    """自定义天赋徽章 03 · 战地医疗：左心电脉搏折线 + 右侧粗壮战地急救十字盾。"""
    im, d, s = _canvas()
    # 左侧心电图脉搏波形（用粗线段多边形拼接）
    pts = [(28, 48), (82, 48), (98, 22), (114, 72), (132, 34), (146, 48), (192, 48)]
    half_w = 4.2 * s
    for (x0, y0), (x1, y1) in zip(pts, pts[1:]):
        dx, dy = (x1 - x0) * s, (y1 - y0) * s
        ln = math.hypot(dx, dy) or 1.0
        px, py = -dy / ln * half_w, dx / ln * half_w
        d.polygon([
            (x0 * s + px, y0 * s + py), (x0 * s - px, y0 * s - py),
            (x1 * s - px, y1 * s - py), (x1 * s + px, y1 * s + py),
        ], fill=(242, 242, 242, 225))
    # 右侧八角急救徽章 + 粗壮医疗十字
    cx, cy = 266 * s, 46 * s
    r_o, r_i = 36 * s, 28 * s
    oct_o = [(cx + r_o * math.cos(math.radians(22.5 + 45 * i)), cy + r_o * math.sin(math.radians(22.5 + 45 * i))) for i in range(8)]
    oct_i = [(cx + r_i * math.cos(math.radians(22.5 + 45 * i)), cy + r_i * math.sin(math.radians(22.5 + 45 * i))) for i in range(8)]
    d.polygon(oct_o, fill=(248, 248, 248, 240))
    d.polygon(oct_i, fill=(0, 0, 0, 0))
    d.rectangle([cx - 8 * s, cy - 22 * s, cx + 8 * s, cy + 22 * s], fill=(255, 255, 255, 255))
    d.rectangle([cx - 22 * s, cy - 8 * s, cx + 22 * s, cy + 8 * s], fill=(255, 255, 255, 255))
    return _finish(im)


def draw_perk_hb_custom_04():
    """自定义天赋徽章 04 · 工程炮台：左侧精密工业齿轮 + 右侧战术扳手与信号波弧。"""
    im, d, s = _canvas()
    # 左侧 8 齿齿轮
    gx, gy = 104 * s, 46 * s
    pts = []
    for i in range(16):
        a0 = math.radians(i * 22.5 - 6)
        a1 = math.radians(i * 22.5 + 6)
        r = (35 if i % 2 == 0 else 26) * s
        pts.append((gx + r * math.cos(a0), gy + r * math.sin(a0)))
        pts.append((gx + r * math.cos(a1), gy + r * math.sin(a1)))
    d.polygon(pts, fill=(246, 246, 246, 255))
    d.ellipse([gx - 14 * s, gy - 14 * s, gx + 14 * s, gy + 14 * s], fill=(0, 0, 0, 0))
    d.ellipse([gx - 6 * s, gy - 6 * s, gx + 6 * s, gy + 6 * s], fill=(255, 255, 255, 255))
    # 中段雷达信号波弧
    for rad, al in ((62, 180), (80, 125)):
        ro, ri = (rad + 3.5) * s, (rad - 3.5) * s
        po, pi = [], []
        for i in range(21):
            ang = math.radians(-38 + 76 * i / 20)
            po.append((gx + ro * math.cos(ang), gy + ro * math.sin(ang)))
            pi.append((gx + ri * math.cos(ang), gy + ri * math.sin(ang)))
        d.polygon(po + list(reversed(pi)), fill=(240, 240, 240, al))
    # 右侧斜置工程扳手
    d.polygon([
        (218 * s, 68 * s), (282 * s, 26 * s), (292 * s, 38 * s), (228 * s, 80 * s),
    ], fill=(252, 252, 252, 255))
    d.ellipse([272 * s, 12 * s, 314 * s, 54 * s], fill=(255, 255, 255, 255))
    d.polygon([(290 * s, 14 * s), (318 * s, 14 * s), (318 * s, 34 * s), (284 * s, 34 * s)], fill=(0, 0, 0, 0))
    return _finish(im)


def draw_perk_hb_custom_05():
    """自定义天赋徽章 05 · 爆破火力：震撼放射星爆 + 外圈冲击波环 + 飞溅破片。"""
    im, d, s = _canvas()
    cx, cy = 178 * s, 46 * s
    # 横向冲击波半弧
    for side in (-1, 1):
        for rad, al in ((66, 175), (96, 115)):
            ro, ri = (rad + 4) * s, (rad - 4) * s
            po, pi = [], []
            for i in range(19):
                ang = math.radians((-34 + 68 * i / 18) if side > 0 else (146 + 68 * i / 18))
                po.append((cx + ro * math.cos(ang), cy + ro * math.sin(ang)))
                pi.append((cx + ri * math.cos(ang), cy + ri * math.sin(ang)))
            d.polygon(po + list(reversed(pi)), fill=(238, 238, 238, al))
    # 中央 12 芒大星爆
    pts = []
    for i in range(24):
        ang = -math.pi / 2 + i * math.pi / 12
        r = (38 if i % 2 == 0 else 17) * s
        pts.append((cx + r * math.cos(ang), cy + r * math.sin(ang)))
    d.polygon(pts, fill=(255, 255, 255, 255))
    # 中心十字准星切口
    d.ellipse([cx - 12 * s, cy - 12 * s, cx + 12 * s, cy + 12 * s], fill=(0, 0, 0, 0))
    d.ellipse([cx - 5 * s, cy - 5 * s, cx + 5 * s, cy + 5 * s], fill=(255, 255, 255, 255))
    return _finish(im)


def draw_perk_hb_custom_06():
    """自定义天赋徽章 06 · 侦察幽灵：左侧渐隐残影 + 右侧高精度狙击十字准镜。"""
    im, d, s = _canvas()
    # 左侧 3 层渐隐三角潜行印记
    for ox, al in ((52, 70), (96, 130), (140, 200)):
        d.polygon([
            ((ox + 28) * s, 46 * s), ((ox - 10) * s, 20 * s),
            ((ox + 4) * s, 46 * s), ((ox - 10) * s, 72 * s),
        ], fill=(240, 240, 240, al))
    # 右侧精准狙击镜圆环 + 四向刻度十字
    cx, cy = 248 * s, 46 * s
    d.ellipse([cx - 35 * s, cy - 35 * s, cx + 35 * s, cy + 35 * s], fill=(250, 250, 250, 255))
    d.ellipse([cx - 28 * s, cy - 28 * s, cx + 28 * s, cy + 28 * s], fill=(0, 0, 0, 0))
    # 十字准线
    d.rectangle([cx - 46 * s, cy - 3 * s, cx - 10 * s, cy + 3 * s], fill=(255, 255, 255, 255))
    d.rectangle([cx + 10 * s, cy - 3 * s, cx + 46 * s, cy + 3 * s], fill=(255, 255, 255, 255))
    d.rectangle([cx - 3 * s, cy - 40 * s, cx + 3 * s, cy - 10 * s], fill=(255, 255, 255, 255))
    d.rectangle([cx - 3 * s, cy + 10 * s, cx + 3 * s, cy + 40 * s], fill=(255, 255, 255, 255))
    d.ellipse([cx - 5 * s, cy - 5 * s, cx + 5 * s, cy + 5 * s], fill=(255, 255, 255, 255))
    return _finish(im)


def draw_perk_hb_custom_07():
    """自定义天赋徽章 07 · 补给支援：战术弹药补给箱 + 顶部双向补给强化箭头。"""
    im, d, s = _canvas()
    # 左侧战术弹药箱剪影
    d.rectangle([60 * s, 24 * s, 194 * s, 78 * s], fill=(248, 248, 248, 255))
    # 箱盖缝与提手
    d.rectangle([54 * s, 18 * s, 200 * s, 28 * s], fill=(255, 255, 255, 255))
    d.rectangle([104 * s, 10 * s, 150 * s, 20 * s], fill=(235, 235, 235, 240))
    d.rectangle([112 * s, 14 * s, 142 * s, 20 * s], fill=(0, 0, 0, 0))
    d.rectangle([60 * s, 28 * s, 194 * s, 32 * s], fill=(0, 0, 0, 0))
    # 箱身内部镂空三枚子弹印记
    for bx in (96, 127, 158):
        d.polygon([
            (bx * s, 40 * s), ((bx + 7) * s, 50 * s), ((bx + 7) * s, 68 * s),
            ((bx - 7) * s, 68 * s), ((bx - 7) * s, 50 * s),
        ], fill=(0, 0, 0, 0))
    # 右侧厚重向上补给箭头 + 旁星点
    ax = 264 * s
    d.polygon([
        (ax, 14 * s), (ax + 34 * s, 46 * s), (ax + 16 * s, 46 * s),
        (ax + 16 * s, 78 * s), (ax - 16 * s, 78 * s),
        (ax - 16 * s, 46 * s), (ax - 34 * s, 46 * s),
    ], fill=(255, 255, 255, 255))
    return _finish(im)


def draw_perk_hb_custom_08():
    """自定义天赋徽章 08 · 狂战异变：双道锐利闪电 + 中央裂变菱晶核 + 放射背光。"""
    im, d, s = _canvas()
    cx, cy = 178 * s, 46 * s
    # 放射背光
    for a_deg in (-70, -35, 0, 35, 70, 110, 145, 180, -145, -110):
        a0, a1 = math.radians(a_deg - 7), math.radians(a_deg + 7)
        r = 148 * s
        d.polygon([
            (cx, cy), (cx + r * math.cos(a0), cy + r * math.sin(a0)),
            (cx + r * math.cos(a1), cy + r * math.sin(a1)),
        ], fill=(255, 255, 255, 28))
    # 左右对称狂暴闪电
    for side in (-1, 1):
        d.polygon([
            (cx + side * 42 * s, 14 * s), (cx + side * 126 * s, 26 * s),
            (cx + side * 88 * s, 46 * s), (cx + side * 140 * s, 64 * s),
            (cx + side * 46 * s, 78 * s), (cx + side * 76 * s, 50 * s),
            (cx + side * 40 * s, 42 * s),
        ], fill=(242, 242, 242, 220))
    # 中央锐利菱晶核（双层镂空）
    d.polygon([(cx, 8 * s), (cx + 34 * s, cy), (cx, 84 * s), (cx - 34 * s, cy)], fill=(255, 255, 255, 255))
    d.polygon([(cx, 22 * s), (cx + 20 * s, cy), (cx, 70 * s), (cx - 20 * s, cy)], fill=(0, 0, 0, 0))
    d.polygon([(cx, 32 * s), (cx + 11 * s, cy), (cx, 60 * s), (cx - 11 * s, cy)], fill=(255, 255, 255, 255))
    return _finish(im)


DRAWERS = {
    "perk_grenade_frag_01": draw_perk_grenade_frag,
    "perk_reload_master_01": draw_perk_reload_master,
    "perk_driver_license_01": draw_perk_driver_license,
    "perk_mysterious_01": draw_perk_mysterious,
    "perk_fortress_core_01": draw_perk_fortress_core,
    "perk_scavenger_01": draw_perk_scavenger,
    "perk_orbital_authority_01": draw_perk_orbital_authority,
    "perk_hb_custom_01": draw_perk_hb_custom_01,
    "perk_hb_custom_02": draw_perk_hb_custom_02,
    "perk_hb_custom_03": draw_perk_hb_custom_03,
    "perk_hb_custom_04": draw_perk_hb_custom_04,
    "perk_hb_custom_05": draw_perk_hb_custom_05,
    "perk_hb_custom_06": draw_perk_hb_custom_06,
    "perk_hb_custom_07": draw_perk_hb_custom_07,
    "perk_hb_custom_08": draw_perk_hb_custom_08,
}


def ensure_pngs(out_dir: str = ASSETS_DIR, force: bool = False) -> dict[str, str]:
    """生成并缓存 4 张 356×92 RGBA PNG，返回 {icon_name: png_path}。"""
    os.makedirs(out_dir, exist_ok=True)
    paths = {}
    for name in ICON_NAMES:
        p = os.path.join(out_dir, name + ".png")
        if force or not os.path.exists(p):
            im = DRAWERS[name]()
            im.save(p)
        paths[name] = p
    return paths


def ensure_dds(out_dir: str = ASSETS_DIR, force: bool = False) -> dict[str, str]:
    """预编译并落盘 4 份 44532B DXT5 DDS 贴图，发行版可直接读取而无需 PIL/Pillow。"""
    os.makedirs(out_dir, exist_ok=True)
    paths = {}
    need = []
    for name in ICON_NAMES:
        p = os.path.join(out_dir, name + ".dds")
        paths[name] = p
        if force or not os.path.exists(p):
            need.append(name)
    if need:
        from PIL import Image
        pngs = ensure_pngs(out_dir, force=force)
        for name in need:
            dds = encode_dds_dxt5(Image.open(pngs[name]), MIPS)
            with open(paths[name], "wb") as f:
                f.write(dds)
    return paths


def build_dds_map(out_dir: str = ASSETS_DIR, force: bool = False) -> dict[str, bytes]:
    """返回 {icon_name: dds_bytes}。优先直接读预编译 .dds（发行版零 PIL 依赖）。"""
    dds_paths = ensure_dds(out_dir, force=force)
    out = {}
    for name, p in dds_paths.items():
        with open(p, "rb") as f:
            out[name] = f.read()
    return out


# ---------------------------------------------------------------------------
# 4. 安装 / 卸载轻量 .patch_N 补丁（3be0bb8b566a8fe0 & 21f858a58ab6cce7）
# ---------------------------------------------------------------------------

def _read_menu_material(contents_dir: str) -> bytes:
    """从 5MB 菜单包 3be0bb8b566a8fe0 读取原版总材质 0xafa98ef66b673ce3。"""
    p = os.path.join(contents_dir, "3be0bb8b566a8fe0")
    _, ents = patch_files.read_entries(p, want={(MAT_TYPE, MENU_MAT_HASH)})
    key = (MAT_TYPE, MENU_MAT_HASH)
    if key not in ents:
        raise RuntimeError("在 3be0bb8b566a8fe0 中找不到原版菜单图标总材质")
    return ents[key][1][0][1]


def _read_bundle_entries_fast(bundle_path: str, want: set[tuple[int, int]]) -> dict[tuple[int, int], tuple[int, list[tuple[int, bytes, int]]]]:
    """按需跳跃解压超大 Stingray bundle（如 1.2GB 的 68e5a323f59aa64c），仅解压包含目标条目头部与数据的 64KB 块。"""
    import zlib
    from bundle import CHUNK
    want = set(want)
    found = {}
    with open(bundle_path, "rb") as f:
        hdr = f.read(12)
        if len(hdr) < 12:
            return found
        chunks = []
        while True:
            ch = f.read(4)
            if len(ch) < 4:
                break
            clen = struct.unpack("<I", ch)[0]
            chunks.append((f.tell(), clen))
            f.seek(clen, 1)

        cache = {}

        def read_at(voff: int, length: int) -> bytes:
            out = bytearray()
            cur, rem = voff, length
            while rem > 0:
                ci, co = cur // CHUNK, cur % CHUNK
                if ci not in cache:
                    if len(cache) > 64:
                        cache.clear()
                    fp, cl = chunks[ci]
                    f.seek(fp)
                    cd = f.read(cl)
                    cache[ci] = zlib.decompress(cd) if cl != CHUNK else cd
                blk = cache[ci]
                take = min(rem, len(blk) - co)
                out.extend(blk[co:co + take])
                cur += take
                rem -= take
            return bytes(out)

        n = struct.unpack("<I", read_at(0, 4))[0]
        off = 4 + 256 + 16 * n
        for _ in range(n):
            t, name, nv, so = struct.unpack("<QQII", read_at(off, 24))
            off += 24
            vraw = read_at(off, 12 * nv)
            off += 12 * nv
            key = (t, name)
            need = key in want
            vs = []
            for j in range(nv):
                lang, size, ss = struct.unpack_from("<III", vraw, 12 * j)
                if need:
                    vs.append((lang, read_at(off, size), ss))
                off += size
            if need:
                found[key] = (so, vs)
                if len(found) == len(want):
                    break
    return found


def _desaturate_bgra_dds(blob: bytes) -> bytes:
    """将无压缩 BGRA8 DDS（含全部 mipmap）转为保留最大通道亮度的纯灰度贴图，供粒子按任意目标 RGB 着色。"""
    if len(blob) < 128 or blob[:4] != b"DDS ":
        return blob
    hdr_sz, _flags, h, w, _pitch, _depth, mips = struct.unpack_from("<7I", blob, 4)
    _pf_sz, _pf_flags, _fourcc, bpp, rm, gm, bm, am = struct.unpack_from("<II4s5I", blob, 76)
    if hdr_sz != 124 or bpp != 32 or (rm, gm, bm, am) != (0x00FF0000, 0x0000FF00, 0x000000FF, 0xFF000000):
        return blob
    n_mips = max(1, mips)
    total_px = sum(max(1, w >> m) * max(1, h >> m) for m in range(n_mips))
    end = 128 + total_px * 4
    if end > len(blob):
        return blob
    buf = bytearray(blob)
    for off in range(128, end, 4):
        b = buf[off]
        g = buf[off + 1]
        r = buf[off + 2]
        v = r if r >= g and r >= b else (g if g >= b else b)
        buf[off] = v
        buf[off + 1] = v
        buf[off + 2] = v
    return bytes(buf)


def _build_tesla_ring_entries(contents_dir: str):
    """构造 68e5a323f59aa64c.patch_N 的轻量资源：
      - 隐藏原版 1d62a50107c7b03e（保留塔身电弧发射器 0..2，仅隐藏硬编码 1x 地面圈发射器 3..4）
      - 隐藏原版 7b3698d32d0419a2（硬编码 1x 充能圈）
      - 新增 effects/hb_tesla_ring_*（原版电塔蓝圈各档粒子 + 配套材质）
      - 新增 effects/hb_enemy_ring_*（敌人光环/冠军怪自定义颜色粒子 + 配套材质 + 去色扩散环贴图 effects/hb_enemy_ring_tex）
    """
    base_path = os.path.join(contents_dir, TESLA_BUNDLE)
    if not os.path.exists(base_path):
        return None
    want = {
        (PART_TYPE, TESLA_IDLE_PART),
        (PART_TYPE, TESLA_RING_PART),
        (MAT_TYPE, TESLA_RING_PART),
        (TEX_TYPE, TESLA_RING_BLUE_TEX),
        (PART_TYPE, GRENADE_SMOKE_SRC_PART),
        (MAT_TYPE, GRENADE_SMOKE_SRC_PART),
    }
    raw_ents = _read_bundle_entries_fast(base_path, want)
    if not all(k in raw_ents for k in (
        (PART_TYPE, TESLA_IDLE_PART),
        (PART_TYPE, TESLA_RING_PART),
        (MAT_TYPE, TESLA_RING_PART),
        (TEX_TYPE, TESLA_RING_BLUE_TEX),
    )):
        return None

    idle_so, idle_vs = raw_ents[(PART_TYPE, TESLA_IDLE_PART)]
    ring_so, ring_vs = raw_ents[(PART_TYPE, TESLA_RING_PART)]
    mat_so, mat_vs = raw_ents[(MAT_TYPE, TESLA_RING_PART)]
    tex_so, tex_vs = raw_ents[(TEX_TYPE, TESLA_RING_BLUE_TEX)]
    idle_lang, idle_blob, idle_ss = idle_vs[0]
    ring_lang, ring_blob, ring_ss = ring_vs[0]
    mat_lang, mat_blob, mat_ss = mat_vs[0]
    tex_lang, tex_blob, tex_ss = tex_vs[0]

    # 1) 隐藏原版常驻特效里的 1x 地面蓝圈（发射器 3、4 初始尺寸 21.0 / 24.75..25.25 -> 0.0）
    idle_buf = bytearray(idle_blob)
    for off, expect in ((3656, 21.0), (3660, 21.0), (4756, 24.75), (4760, 25.25)):
        val = struct.unpack_from("<f", idle_buf, off)[0]
        if abs(val - expect) > 0.5:
            return None
        struct.pack_into("<f", idle_buf, off, 0.0)

    # 2) 隐藏原版充能特效里的 1x 地面蓝圈（发射器 0、1 初始尺寸 -> 0.0）
    ring_zero = bytearray(ring_blob)
    for off, expect in ((248, 24.75), (252, 25.25), (1348, 20.75), (1352, 21.25)):
        val = struct.unpack_from("<f", ring_zero, off)[0]
        if abs(val - expect) > 0.5:
            return None
        struct.pack_into("<f", ring_zero, off, 0.0)

    # 3) 将 7b36（充能爆闪环）的寿命、透明度曲线与 RGB 精确还原为原版 1d62 常驻环参数，
    #    避免过曝泛白并保持与原版完全一致的柔蓝白光泽（e0 对应 1d62 发射器 4，e1 对应 1d62 发射器 3）
    ring_1x = bytearray(ring_blob)
    # e0 (start=108, 材质 d239ec69) <- 1d62 发射器 4 (start=4616)
    for rel in (156, 160, 740, 748, 780, 788, 876, 880, 884):
        ring_1x[108 + rel:108 + rel + 4] = idle_blob[4616 + rel:4616 + rel + 4]
    # e1 (start=1208, 材质 3e0023c7) <- 1d62 发射器 3 (start=3516)
    for rel in (156, 160, 876, 880, 884):
        ring_1x[1208 + rel:1208 + rel + 4] = idle_blob[3516 + rel:3516 + rel + 4]

    # 4) 各档放大 / 缩小版电塔蓝圈粒子（原版画风不变，圈的尺寸和包围球半径一起按倍数改）
    out = {
        (PART_TYPE, TESLA_IDLE_PART): (idle_so, [(idle_lang, bytes(idle_buf), idle_ss)]),
        (PART_TYPE, TESLA_RING_PART): (ring_so, [(ring_lang, bytes(ring_zero), ring_ss)]),
    }
    for name, scale in TESLA_RING_VARIANTS:
        ring_scaled = bytearray(ring_1x)
        if abs(scale - 1.0) > 1e-6:
            for off, expect in (
                (180, 12.625), (248, 24.75), (252, 25.25),
                (1280, 10.625), (1348, 20.75), (1352, 21.25),
            ):
                val = struct.unpack_from("<f", ring_scaled, off)[0]
                if abs(val - expect) > 0.5:
                    return None
                struct.pack_into("<f", ring_scaled, off, val * scale)
        h = murmur64a(name.encode("ascii"))
        out[(PART_TYPE, h)] = (ring_so, [(ring_lang, bytes(ring_scaled), ring_ss)])
        out[(MAT_TYPE, h)] = (mat_so, [(mat_lang, mat_blob, mat_ss)])

    # 5) 敌人光环 / 冠军怪专用光圈（effects/hb_enemy_ring_*）：支持自定义颜色，保持原版柔和发光画风
    #    - 始终打包去色灰度扩散环贴图 effects/hb_enemy_ring_tex（与 .package 清单一致）
    #    - 启用自定义颜色时：
    #        a) 将子材质 0x3e0023c7 贴图从原版青蓝 0xf23254c5ec6f3f33 切换为去色灰度贴图（不改 shader 浮点变量，避免破坏 Vector2+Float 参数）
    #        b) 将两个发射器 (e0=108, e1=1208) 的全部颜色关键帧 (+864/+876/+888/+900/+912) 同步按目标 RGB 着色
    out[(TEX_TYPE, ENEMY_RING_TEX_HASH)] = (tex_so, [(tex_lang, _desaturate_bgra_dds(tex_blob), tex_ss)])
    enemy_ring_1x = bytearray(ring_1x)
    enemy_mat = bytearray(mat_blob)
    try:
        import aura_ring_mod
        acfg = aura_ring_mod.load()
    except Exception:
        acfg = {"on": False}
    if acfg.get("on") and isinstance(acfg.get("color"), (list, tuple)) and len(acfg["color"]) >= 3:
        r, g, b = (max(0, min(255, int(x))) for x in acfg["color"][:3])
        old_tex_bytes = struct.pack("<Q", TESLA_RING_BLUE_TEX)
        new_tex_bytes = struct.pack("<Q", ENEMY_RING_TEX_HASH)
        tex_pos = enemy_mat.find(old_tex_bytes)
        if tex_pos >= 0:
            enemy_mat[tex_pos:tex_pos + 8] = new_tex_bytes
        rf, gf, bf = r / 255.0, g / 255.0, b / 255.0
        for eb in (108, 1208):
            for rel, base_val in ((864, 217.0), (876, 235.0), (888, 255.0), (900, 2.0), (912, 2.0)):
                struct.pack_into("<3f", enemy_ring_1x, eb + rel, base_val * rf, base_val * gf, base_val * bf)
    enemy_mat_bytes = bytes(enemy_mat)
    for name, scale in ENEMY_RING_VARIANTS:
        ring_scaled = bytearray(enemy_ring_1x)
        if abs(scale - 1.0) > 1e-6:
            for off, expect in (
                (180, 12.625), (248, 24.75), (252, 25.25),
                (1280, 10.625), (1348, 20.75), (1352, 21.25),
            ):
                val = struct.unpack_from("<f", ring_scaled, off)[0]
                if abs(val - expect) > 0.5:
                    return None
                struct.pack_into("<f", ring_scaled, off, val * scale)
        h = murmur64a(name.encode("ascii"))
        out[(PART_TYPE, h)] = (ring_so, [(ring_lang, bytes(ring_scaled), ring_ss)])
        out[(MAT_TYPE, h)] = (mat_so, [(mat_lang, enemy_mat_bytes, mat_ss)])

    # 6) 手持烟雾雷 3 秒持续浓烟粒子（effects/hb_grenade_smoke_cloud）：
    #    克隆原版 gameobject_smoke_area 14s 粒子（0xfef263ddb1c8a8a3），原版 E0/E2 主云团透明度曲线在寿命 82%~86% 处开始淡出，
    #    将总时长 14s->3.1s、E0/E2 浓烟主云团寿命 11.5~12.5s->2.55~2.95s、E1 散烟寿命 2~4s->0.55~0.90s：
    #    0.1~2.1s 保持 100% 原版浓烟，2.1s 停发散烟并开始自然淡出，至 3.0s 烟雾效力结束时恰好完全消散。
    smoke_part_ent = raw_ents.get((PART_TYPE, GRENADE_SMOKE_SRC_PART))
    smoke_mat_ent = raw_ents.get((MAT_TYPE, GRENADE_SMOKE_SRC_PART))
    if smoke_part_ent and smoke_mat_ent:
        sp_so, sp_vs = smoke_part_ent
        sm_so, sm_vs = smoke_mat_ent
        sp_lang, sp_blob, sp_ss = sp_vs[0]
        sm_lang, sm_blob, sm_ss = sm_vs[0]
        smoke_3s = bytearray(sp_blob)
        smoke_ok = True
        for off, expect, new_val in (
            (4, 14.0, 3.1),
            (300, 11.5, 2.55),
            (304, 12.5, 2.95),
            (1480, 2.0, 0.55),
            (1484, 4.0, 0.90),
            (2896, 11.5, 2.55),
            (2900, 12.5, 2.95),
        ):
            if off + 4 > len(smoke_3s):
                smoke_ok = False
                break
            cur_v = struct.unpack_from("<f", smoke_3s, off)[0]
            if abs(cur_v - expect) > 0.5:
                smoke_ok = False
                break
            struct.pack_into("<f", smoke_3s, off, new_val)
        if smoke_ok:
            out[(PART_TYPE, GRENADE_SMOKE_CLOUD_HASH)] = (sp_so, [(sp_lang, bytes(smoke_3s), sp_ss)])
            out[(MAT_TYPE, GRENADE_SMOKE_CLOUD_HASH)] = (sm_so, [(sm_lang, sm_blob, sm_ss)])
    return out


def install_tesla_rings(contents_dir: str, still_ok=lambda: True) -> str | None:
    """单独生成并安装电塔与敌人光圈粒子补丁（68e5a323f59aa64c.patch_N）。"""
    tesla_entries = _build_tesla_ring_entries(contents_dir)
    if not tesla_entries:
        return None
    t_base = os.path.join(contents_dir, TESLA_BUNDLE)
    t_props = patch_files.props_of(t_base)
    t_patch = patch_files.make_patch(t_props, tesla_entries)
    slot = patch_files.put(contents_dir, TESLA_BUNDLE, t_patch, what="better_icons",
                           still_ok=still_ok, extra={"ver": tesla_ring_ver()})
    return f"{TESLA_BUNDLE}.patch_{slot} ({max(1, len(t_patch) // 1024)}KB)"


def install_icons(contents_dir: str, still_ok=lambda: True, force_regen: bool = False) -> list[str]:
    """生成并安装 UI 图标补丁（3be0bb8b566a8fe0 / 21f858a58ab6cce7）与电塔范围圈粒子补丁（68e5a323f59aa64c）。"""
    dds_map = build_dds_map(force=force_regen)
    orig_mat = _read_menu_material(contents_dir)
    new_mat = patch_material_v10(orig_mat, ICON_NAMES)

    entries = {
        (MAT_TYPE, MENU_MAT_HASH): (0, [(0, new_mat, 0)]),
    }
    for name, dds in dds_map.items():
        tex_h = murmur64a(("hud/" + name).encode("ascii"))
        entries[(TEX_TYPE, tex_h)] = (0, [(0, dds, 0)])

    installed = []
    for bn in UI_BUNDLES:
        base_path = os.path.join(contents_dir, bn)
        if not os.path.exists(base_path):
            continue
        props = patch_files.props_of(base_path)
        patch_data = patch_files.make_patch(props, entries)
        slot = patch_files.put(contents_dir, bn, patch_data, what="better_icons",
                               still_ok=still_ok, extra={"ver": ICON_VER})
        installed.append(f"{bn}.patch_{slot} ({len(patch_data) // 1024}KB)")

    ring_res = install_tesla_rings(contents_dir, still_ok=still_ok)
    if ring_res:
        installed.append(ring_res)
    return installed


def remove_icons(contents_dir: str, still_ok=lambda: True) -> None:
    for bn in (*UI_BUNDLES, TESLA_BUNDLE):
        try:
            patch_files.take_out(contents_dir, bn, still_ok=still_ok)
        except OSError:
            pass


def _self_test():
    import build
    from PIL import Image

    cdir = os.path.join(build.game_dir(), "contents")
    # 1. 验证材质解析 100% 无损往返
    orig_mat = _read_menu_material(cdir)
    ver, items = parse_material_v10(orig_mat)
    rebuilt = struct.pack("<II", ver, len(items)) + b"".join(r for _, r in items)
    assert rebuilt == orig_mat, "Material v10 往返不一致！"
    patched_mat = patch_material_v10(orig_mat)
    ver2, items2 = parse_material_v10(patched_mat)
    assert ver2 == 10 and len(items2) == len(items) + len(ICON_NAMES)
    h32s = [h for h, _ in items2]
    assert h32s == sorted(h32s), "新材质未按 IdString32 升序排列！"

    # 2. 生成 PNG + DXT5 DDS 并反向解码校验
    dds_map = build_dds_map(force=True)
    for name, dds in dds_map.items():
        assert dds[:4] == b"DDS "
        im = Image.open(io.BytesIO(dds))
        assert im.size == (ICON_W, ICON_H), f"{name} 尺寸不对: {im.size}"
        print(f"  OK {name}: DDS={len(dds)}B decoded={im.size} {im.mode}")
    print(f"Material v10 OK: {len(items)} -> {len(items2)} submaterials ({len(orig_mat)}B -> {len(patched_mat)}B)")


if __name__ == "__main__":
    _self_test()
