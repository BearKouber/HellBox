r"""「更好的战略配备」自定义天赋/手雷图标生成与 UI 贴图补丁器（方案 B）。

原版天赋图标位于菜单包 3be0bb8b566a8fe0（及大包 21f858a58ab6cce7）：
  - 每张图标是一份独立 texture 资源（356×92，DXT5 / BC3，7 级 mipmap，资源名 hud/<icon>）；
  - 由总材质 0xafa98ef66b673ce3（Stingray Material v10，按 IdString32 升序排列）绑定。

本模块负责：
  1. 用 4× 超采样绘制 4 张与原版绝地潜兵 1 统一风格的纯白/浅灰扁平军事剪影图标（356×92 RGBA）：
       - perk_grenade_frag_01     破片手雷
       - perk_reload_master_01    装填大师
       - perk_driver_license_01   机动车驾驶证
       - perk_mysterious_01       我很神秘
  2. 将 RGBA PNG 编码为带 7 级 mipmap 的标准 DXT5 (BC3) DDS 纹理字节（纯 Python，零外部工具依赖）；
  3. 精确解析材质 0xafa98ef66b673ce3，按 IdString32 升序插入 4 条 52 字节子材质记录；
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
TESLA_RING_NAMES = ("effects/hb_tesla_ring_1x", "effects/hb_tesla_ring_125x")
TESLA_RING_SCALE = 1.25
TESLA_RING_VER = "1.25x"
ASSETS_DIR = os.path.join(HERE, "assets", "icons")

ICON_NAMES = (
    "perk_grenade_frag_01",
    "perk_reload_master_01",
    "perk_driver_license_01",
    "perk_mysterious_01",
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
    """往 68e5a323f59aa64c 的 .package 清单中按 (type, name) 升序登记 1x / 3x 电塔范围圈粒子及配套材质。"""
    items, tail = parse_package(blob)
    by_key = {(t, nm): ps for t, nm, ps in items}
    ref_part = by_key.get((PART_TYPE, TESLA_RING_PART))
    ref_mat = by_key.get((MAT_TYPE, TESLA_RING_PART))
    if ref_part is None or ref_mat is None:
        return blob
    for name in TESLA_RING_NAMES:
        h = murmur64a(name.encode("ascii"))
        by_key[(PART_TYPE, h)] = ref_part
        by_key[(MAT_TYPE, h)] = ref_mat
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
    for bn in UI_BUNDLES:
        if os.path.exists(os.path.join(contents_dir, bn)) and not patch_files.installed(contents_dir, bn):
            return True
    if os.path.exists(os.path.join(contents_dir, TESLA_BUNDLE)):
        if not patch_files.installed(contents_dir, TESLA_BUNDLE):
            return True
        rec = patch_files.load_record().get(TESLA_BUNDLE)
        if not rec or rec.get("ver") != TESLA_RING_VER:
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


DRAWERS = {
    "perk_grenade_frag_01": draw_perk_grenade_frag,
    "perk_reload_master_01": draw_perk_reload_master,
    "perk_driver_license_01": draw_perk_driver_license,
    "perk_mysterious_01": draw_perk_mysterious,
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


def _build_tesla_ring_entries(contents_dir: str):
    """构造 68e5a323f59aa64c.patch_N 的 6 条轻量资源：
      - 隐藏原版 1d62a50107c7b03e（保留塔身电弧发射器 0..2，仅隐藏硬编码 1x 地面圈发射器 3..4）
      - 隐藏原版 7b3698d32d0419a2（硬编码 1x 充能圈）
      - 新增 effects/hb_tesla_ring_1x（原版 1x 蓝圈粒子 + 配套材质）
      - 新增 effects/hb_tesla_ring_3x（3x 放大蓝圈粒子 + 同步放大包围球半径 + 配套材质）
    """
    base_path = os.path.join(contents_dir, TESLA_BUNDLE)
    if not os.path.exists(base_path):
        return None
    want = {
        (PART_TYPE, TESLA_IDLE_PART),
        (PART_TYPE, TESLA_RING_PART),
        (MAT_TYPE, TESLA_RING_PART),
    }
    raw_ents = _read_bundle_entries_fast(base_path, want)
    if len(raw_ents) != 3:
        return None

    idle_so, idle_vs = raw_ents[(PART_TYPE, TESLA_IDLE_PART)]
    ring_so, ring_vs = raw_ents[(PART_TYPE, TESLA_RING_PART)]
    mat_so, mat_vs = raw_ents[(MAT_TYPE, TESLA_RING_PART)]
    idle_lang, idle_blob, idle_ss = idle_vs[0]
    ring_lang, ring_blob, ring_ss = ring_vs[0]
    mat_lang, mat_blob, mat_ss = mat_vs[0]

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

    # 4) 1.25x 放大版蓝圈粒子（与「更好的战略配备」电塔射程 ×1.25 严格对齐：8m -> 10m；同步放大包围球半径避免视锥裁剪）
    ring_scaled = bytearray(ring_1x)
    for off, expect in (
        (180, 12.625), (248, 24.75), (252, 25.25),
        (1280, 10.625), (1348, 20.75), (1352, 21.25),
    ):
        val = struct.unpack_from("<f", ring_scaled, off)[0]
        if abs(val - expect) > 0.5:
            return None
        struct.pack_into("<f", ring_scaled, off, val * TESLA_RING_SCALE)

    h1x = murmur64a(TESLA_RING_NAMES[0].encode("ascii"))
    h_scaled = murmur64a(TESLA_RING_NAMES[1].encode("ascii"))
    return {
        (PART_TYPE, TESLA_IDLE_PART): (idle_so, [(idle_lang, bytes(idle_buf), idle_ss)]),
        (PART_TYPE, TESLA_RING_PART): (ring_so, [(ring_lang, bytes(ring_zero), ring_ss)]),
        (PART_TYPE, h1x): (ring_so, [(ring_lang, bytes(ring_1x), ring_ss)]),
        (MAT_TYPE, h1x): (mat_so, [(mat_lang, mat_blob, mat_ss)]),
        (PART_TYPE, h_scaled): (ring_so, [(ring_lang, bytes(ring_scaled), ring_ss)]),
        (MAT_TYPE, h_scaled): (mat_so, [(mat_lang, mat_blob, mat_ss)]),
    }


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
        slot = patch_files.put(contents_dir, bn, patch_data, what="better_icons", still_ok=still_ok)
        installed.append(f"{bn}.patch_{slot} ({len(patch_data) // 1024}KB)")

    tesla_entries = _build_tesla_ring_entries(contents_dir)
    if tesla_entries:
        t_base = os.path.join(contents_dir, TESLA_BUNDLE)
        t_props = patch_files.props_of(t_base)
        t_patch = patch_files.make_patch(t_props, tesla_entries)
        slot = patch_files.put(contents_dir, TESLA_BUNDLE, t_patch, what="better_icons",
                               still_ok=still_ok, extra={"ver": TESLA_RING_VER})
        installed.append(f"{TESLA_BUNDLE}.patch_{slot} ({max(1, len(t_patch) // 1024)}KB)")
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
