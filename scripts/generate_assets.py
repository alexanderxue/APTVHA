#!/usr/bin/env python3
"""
High-craft tvOS Visual Asset Generator for HomeAssistantTV.
Uses only Python 3 standard library (zlib, struct, math, json, os) so it runs
cleanly in GitHub Actions macOS runners and Windows without external deps.

Generates:
  - Resources/Assets.xcassets/Contents.json
  - Resources/Assets.xcassets/AccentColor.colorset/Contents.json
  - Resources/Assets.xcassets/App Icon & Top Shelf Image.brandassets/
      * Contents.json
      * App Icon.imagestack (400x240, Back / Middle / Front parallax layers)
      * App Icon - App Store.imagestack (1280x768, Back / Middle / Front parallax layers)
      * Top Shelf Image.imageset (1920x720)
      * Top Shelf Image Wide.imageset (2320x720)
"""

import json
import math
import os
import struct
import zlib

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
ASSETS_DIR = os.path.join(ROOT, "Resources", "Assets.xcassets")
BRAND_DIR = os.path.join(ASSETS_DIR, "App Icon & Top Shelf Image.brandassets")


# ---------------------------------------------------------------------------
# Pure-stdlib PNG Encoder (RGBA 8-bit)
# ---------------------------------------------------------------------------
def _png_chunk(chunk_type: bytes, data: bytes) -> bytes:
    crc = zlib.crc32(chunk_type + data) & 0xFFFFFFFF
    return struct.pack(">I", len(data)) + chunk_type + data + struct.pack(">I", crc)


def write_png(path: str, width: int, height: int, rgba: bytearray) -> None:
    os.makedirs(os.path.dirname(path), exist_ok=True)
    stride = width * 4
    raw = bytearray((stride + 1) * height)
    for y in range(height):
        dst_off = y * (stride + 1)
        src_off = y * stride
        raw[dst_off] = 0  # Filter type 0 (None)
        raw[dst_off + 1 : dst_off + 1 + stride] = rgba[src_off : src_off + stride]

    ihdr = struct.pack(">IIBBBBB", width, height, 8, 6, 0, 0, 0)
    idat = zlib.compress(bytes(raw), level=6)
    png = (
        b"\x89PNG\r\n\x1a\n"
        + _png_chunk(b"IHDR", ihdr)
        + _png_chunk(b"IDAT", idat)
        + _png_chunk(b"IEND", b"")
    )
    with open(path, "wb") as f:
        f.write(png)


def write_json(path: str, obj: dict) -> None:
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w", encoding="utf-8") as f:
        json.dump(obj, f, indent=2, ensure_ascii=False)
        f.write("\n")


# ---------------------------------------------------------------------------
# Smooth Anti-Aliased Vector-like Raster Primitives
# ---------------------------------------------------------------------------
def clamp(v: float, lo: float = 0.0, hi: float = 1.0) -> float:
    return lo if v < lo else (hi if v > hi else v)


def lerp(a: float, b: float, t: float) -> float:
    return a + (b - a) * t


def blend_pixel(buf: bytearray, idx: int, r: int, g: int, b: int, a: float) -> None:
    if a <= 0.0:
        return
    if a >= 1.0:
        buf[idx] = r
        buf[idx + 1] = g
        buf[idx + 2] = b
        buf[idx + 3] = 255
        return
    da = buf[idx + 3] / 255.0
    out_a = a + da * (1.0 - a)
    if out_a <= 1e-6:
        return
    buf[idx] = int((r * a + buf[idx] * da * (1.0 - a)) / out_a)
    buf[idx + 1] = int((g * a + buf[idx + 1] * da * (1.0 - a)) / out_a)
    buf[idx + 2] = int((b * a + buf[idx + 2] * da * (1.0 - a)) / out_a)
    buf[idx + 3] = int(clamp(out_a) * 255.0)


def draw_backdrop(width: int, height: int, is_wide: bool = False) -> bytearray:
    """Rich Home Assistant midnight-to-cyan cinema gradient with ambient top glow."""
    buf = bytearray(width * height * 4)
    # Center of ambient cyan glow
    gx = width * (0.28 if is_wide else 0.50)
    gy = height * (0.45 if is_wide else 0.25)
    gr = min(width, height) * (1.15 if is_wide else 1.25)
    inv_gr2 = 1.0 / (gr * gr)

    # Secondary warm-indigo glow at bottom-right
    g2x = width * 0.85
    g2y = height * 0.88
    g2r = min(width, height) * 1.1
    inv_g2r2 = 1.0 / (g2r * g2r)

    for y in range(height):
        ty = y / max(1, height - 1)
        # Base vertical deep navy -> rich cobalt gradient
        base_r = lerp(8, 13, ty)
        base_g = lerp(22, 46, ty)
        base_b = lerp(52, 92, ty)
        dy = y - gy
        dy2 = dy * dy
        dyb = y - g2y
        dyb2 = dyb * dyb
        row_off = y * width * 4
        for x in range(width):
            dx = x - gx
            d2 = (dx * dx + dy2) * inv_gr2
            glow = math.exp(-2.1 * d2)

            dxb = x - g2x
            d2b = (dxb * dxb + dyb2) * inv_g2r2
            glow2 = math.exp(-2.4 * d2b)

            r = int(clamp(base_r + glow * 26 + glow2 * 18, 0, 255))
            g = int(clamp(base_g + glow * 138 + glow2 * 36, 0, 255))
            b = int(clamp(base_b + glow * 176 + glow2 * 96, 0, 255))

            idx = row_off + x * 4
            buf[idx] = r
            buf[idx + 1] = g
            buf[idx + 2] = b
            buf[idx + 3] = 255
    return buf


def draw_circle(
    buf: bytearray,
    w: int,
    h: int,
    cx: float,
    cy: float,
    radius: float,
    color: tuple,
    alpha: float = 1.0,
) -> None:
    x0 = max(0, int(cx - radius - 2))
    x1 = min(w - 1, int(cx + radius + 2))
    y0 = max(0, int(cy - radius - 2))
    y1 = min(h - 1, int(cy + radius + 2))
    r, g, b = color
    for y in range(y0, y1 + 1):
        dy = y + 0.5 - cy
        row = y * w * 4
        for x in range(x0, x1 + 1):
            dx = x + 0.5 - cx
            dist = math.hypot(dx, dy)
            cov = clamp(radius + 0.75 - dist)
            if cov > 0.0:
                blend_pixel(buf, row + x * 4, r, g, b, cov * alpha)


def draw_ring(
    buf: bytearray,
    w: int,
    h: int,
    cx: float,
    cy: float,
    radius: float,
    thickness: float,
    color: tuple,
    alpha: float = 1.0,
) -> None:
    half_t = thickness * 0.5
    outer = radius + half_t
    x0 = max(0, int(cx - outer - 2))
    x1 = min(w - 1, int(cx + outer + 2))
    y0 = max(0, int(cy - outer - 2))
    y1 = min(h - 1, int(cy + outer + 2))
    r, g, b = color
    for y in range(y0, y1 + 1):
        dy = y + 0.5 - cy
        row = y * w * 4
        for x in range(x0, x1 + 1):
            dx = x + 0.5 - cx
            dist = abs(math.hypot(dx, dy) - radius)
            cov = clamp(half_t + 0.75 - dist)
            if cov > 0.0:
                blend_pixel(buf, row + x * 4, r, g, b, cov * alpha)


def draw_capsule(
    buf: bytearray,
    w: int,
    h: int,
    ax: float,
    ay: float,
    bx: float,
    by: float,
    radius: float,
    color: tuple,
    alpha: float = 1.0,
) -> None:
    """Anti-aliased thick line segment with round endcaps."""
    x0 = max(0, int(min(ax, bx) - radius - 2))
    x1 = min(w - 1, int(max(ax, bx) + radius + 2))
    y0 = max(0, int(min(ay, by) - radius - 2))
    y1 = min(h - 1, int(max(ay, by) + radius + 2))
    vx, vy = bx - ax, by - ay
    seg_len2 = vx * vx + vy * vy
    r, g, b = color
    for y in range(y0, y1 + 1):
        py = y + 0.5
        row = y * w * 4
        for x in range(x0, x1 + 1):
            px = x + 0.5
            if seg_len2 > 1e-6:
                t = clamp(((px - ax) * vx + (py - ay) * vy) / seg_len2)
                cx = ax + t * vx
                cy = ay + t * vy
            else:
                cx, cy = ax, ay
            dist = math.hypot(px - cx, py - cy)
            cov = clamp(radius + 0.75 - dist)
            if cov > 0.0:
                blend_pixel(buf, row + x * 4, r, g, b, cov * alpha)


def draw_rounded_rect(
    buf: bytearray,
    w: int,
    h: int,
    x0: float,
    y0: float,
    x1: float,
    y1: float,
    rad: float,
    color: tuple,
    alpha: float = 1.0,
) -> None:
    ix0 = max(0, int(x0 - 2))
    ix1 = min(w - 1, int(x1 + 2))
    iy0 = max(0, int(y0 - 2))
    iy1 = min(h - 1, int(y1 + 2))
    cx = (x0 + x1) * 0.5
    cy = (y0 + y1) * 0.5
    hx = (x1 - x0) * 0.5 - rad
    hy = (y1 - y0) * 0.5 - rad
    r, g, b = color
    for y in range(iy0, iy1 + 1):
        py = abs(y + 0.5 - cy) - hy
        row = y * w * 4
        for x in range(ix0, ix1 + 1):
            px = abs(x + 0.5 - cx) - hx
            dx = max(px, 0.0)
            dy = max(py, 0.0)
            dist = math.hypot(dx, dy) + min(max(px, py), 0.0) - rad
            cov = clamp(0.75 - dist)
            if cov > 0.0:
                blend_pixel(buf, row + x * 4, r, g, b, cov * alpha)


def draw_ha_house_front(
    buf: bytearray, w: int, h: int, cx: float, cy: float, size: float
) -> None:
    """
    Draw a sharp, iconic Home Assistant house silhouette + connected-node circuit
    motif on a transparent RGBA buffer (Front parallax layer).
    """
    white = (255, 255, 255)
    ha_cyan = (24, 188, 242)
    deep_navy = (10, 42, 86)

    # House dimensions
    roof_w = size * 0.96
    roof_h = size * 0.44
    body_w = size * 0.72
    body_h = size * 0.50
    top_y = cy - size * 0.47
    eave_y = top_y + roof_h
    bot_y = eave_y + body_h
    stroke = max(2.0, size * 0.065)

    # 1) House filled body (rounded bottom corners)
    draw_rounded_rect(
        buf,
        w,
        h,
        cx - body_w * 0.5,
        eave_y - size * 0.03,
        cx + body_w * 0.5,
        bot_y,
        size * 0.075,
        white,
        1.0,
    )

    # 2) Filled triangular roof with clean anti-aliased edges
    ax, ay = cx, top_y
    lx, ly = cx - roof_w * 0.5, eave_y + size * 0.03
    rx, ry = cx + roof_w * 0.5, eave_y + size * 0.03
    min_x = max(0, int(lx - 2))
    max_x = min(w - 1, int(rx + 2))
    min_y = max(0, int(ay - 2))
    max_y = min(h - 1, int(ly + 2))
    slope_half = (rx - ax) / max(1e-6, (ly - ay))
    for y in range(min_y, max_y + 1):
        py = y + 0.5
        if py < ay - 1.0 or py > ly + 1.0:
            continue
        span = max(0.0, (py - ay) * slope_half)
        row = y * w * 4
        for x in range(min_x, max_x + 1):
            px = x + 0.5
            dx = abs(px - cx)
            edge_dist = (span - dx) / math.hypot(1.0, slope_half)
            bot_dist = ly - py
            cov = clamp(min(edge_dist, bot_dist) + 0.75)
            if cov > 0.0:
                blend_pixel(buf, row + x * 4, 255, 255, 255, cov)

    # Round roof apex & eaves smoothly
    draw_capsule(buf, w, h, ax, ay + stroke * 0.2, lx + stroke * 0.15, ly, stroke * 0.32, white, 1.0)
    draw_capsule(buf, w, h, ax, ay + stroke * 0.2, rx - stroke * 0.15, ry, stroke * 0.32, white, 1.0)

    # 3) Home Assistant signature 3-node connected smart-home tree inside the house
    stem_x = cx
    stem_bot = bot_y - size * 0.02
    stem_top = cy - size * 0.06
    branch_y = bot_y - body_h * 0.42
    node_r = size * 0.072
    line_r = size * 0.034

    # Center trunk
    draw_capsule(buf, w, h, stem_x, stem_bot, stem_x, stem_top, line_r, deep_navy, 1.0)
    # Left diagonal branch
    left_nx = cx - body_w * 0.24
    left_ny = cy + size * 0.08
    draw_capsule(buf, w, h, stem_x, branch_y, left_nx, left_ny, line_r, deep_navy, 1.0)
    # Right diagonal branch
    right_nx = cx + body_w * 0.24
    right_ny = cy + size * 0.08
    draw_capsule(buf, w, h, stem_x, branch_y, right_nx, right_ny, line_r, deep_navy, 1.0)

    # Nodes (deep navy ring + luminous HA cyan core)
    for (nx, ny) in [(stem_x, stem_top), (left_nx, left_ny), (right_nx, right_ny)]:
        draw_circle(buf, w, h, nx, ny, node_r, deep_navy, 1.0)
        draw_circle(buf, w, h, nx, ny, node_r * 0.48, ha_cyan, 1.0)


def draw_middle_halo(w: int, h: int) -> bytearray:
    """Subtle glowing geometric radar rings on Middle parallax layer for Apple TV 3D depth."""
    buf = bytearray(w * h * 4)
    cx, cy = w * 0.5, h * 0.5
    base = min(w, h)
    draw_ring(buf, w, h, cx, cy, base * 0.36, max(1.5, base * 0.008), (110, 224, 255), 0.28)
    draw_ring(buf, w, h, cx, cy, base * 0.46, max(1.5, base * 0.006), (110, 224, 255), 0.14)
    return buf


def draw_top_shelf(w: int, h: int) -> bytearray:
    """Cinema-grade Top Shelf banner featuring the Home Assistant emblem and subtle room cards."""
    buf = draw_backdrop(w, h, is_wide=True)
    # Subtle frosted decorative dashboard preview cards on the right side
    card_w = w * 0.165
    card_h = h * 0.26
    gap = w * 0.022
    start_x = w * 0.43
    start_y = h * 0.20

    card_specs = [
        (0, 0, (255, 194, 72), 0.24),   # Warm light card
        (1, 0, (56, 209, 250), 0.22),   # Climate cool card
        (2, 0, (255, 255, 255), 0.10),  # Switch card
        (0, 1, (168, 122, 255), 0.22),  # Media card
        (1, 1, (61, 217, 138), 0.20),   # Vacuum / eco card
        (2, 1, (255, 255, 255), 0.10),  # Camera card
    ]
    for col, row, tint, alpha in card_specs:
        x0 = start_x + col * (card_w + gap)
        y0 = start_y + row * (card_h + gap)
        x1 = x0 + card_w
        y1 = y0 + card_h
        draw_rounded_rect(buf, w, h, x0, y0, x1, y1, 26.0, tint, alpha)
        # Small indicator dot + pill bar inside each decorative card
        draw_circle(buf, w, h, x0 + 36, y0 + 38, 13.0, tint, min(1.0, alpha + 0.55))
        draw_rounded_rect(
            buf, w, h, x0 + 24, y1 - 48, x0 + card_w * 0.62, y1 - 32, 8.0, (255, 255, 255), 0.35
        )
        draw_rounded_rect(
            buf, w, h, x0 + 24, y1 - 24, x0 + card_w * 0.38, y1 - 14, 5.0, (255, 255, 255), 0.20
        )

    # Ambient rings and large HA emblem on the left hero third
    emblem_cx = w * 0.23
    emblem_cy = h * 0.50
    draw_ring(buf, w, h, emblem_cx, emblem_cy, h * 0.34, 3.0, (110, 224, 255), 0.24)
    draw_ring(buf, w, h, emblem_cx, emblem_cy, h * 0.43, 2.0, (110, 224, 255), 0.12)
    draw_ha_house_front(buf, w, h, emblem_cx, emblem_cy, h * 0.48)
    return buf


# ---------------------------------------------------------------------------
# Asset Catalog Builders
# ---------------------------------------------------------------------------
def build_imagestack(stack_dir: str, width: int, height: int) -> None:
    os.makedirs(stack_dir, exist_ok=True)
    layers = ["Front", "Middle", "Back"]
    write_json(
        os.path.join(stack_dir, "Contents.json"),
        {
            "info": {"author": "xcode", "version": 1},
            "layers": [{"filename": f"{name}.imagestacklayer"} for name in layers],
        },
    )

    # Back: rich gradient
    back_buf = draw_backdrop(width, height, is_wide=False)
    # Middle: subtle glowing rings
    mid_buf = draw_middle_halo(width, height)
    # Front: crisp HA house with connected nodes
    front_buf = bytearray(width * height * 4)
    draw_ha_house_front(front_buf, width, height, width * 0.5, height * 0.5, min(width, height) * 0.62)

    layer_data = {
        "Back": back_buf,
        "Middle": mid_buf,
        "Front": front_buf,
    }
    for name, rgba in layer_data.items():
        layer_dir = os.path.join(stack_dir, f"{name}.imagestacklayer")
        imgset_dir = os.path.join(layer_dir, "Content.imageset")
        os.makedirs(imgset_dir, exist_ok=True)
        write_json(
            os.path.join(layer_dir, "Contents.json"),
            {"info": {"author": "xcode", "version": 1}},
        )
        png_name = f"{name}.png"
        write_png(os.path.join(imgset_dir, png_name), width, height, rgba)
        write_json(
            os.path.join(imgset_dir, "Contents.json"),
            {
                "images": [{"filename": png_name, "idiom": "tv", "scale": "1x"}],
                "info": {"author": "xcode", "version": 1},
            },
        )


def build_imageset(imgset_dir: str, png_name: str, width: int, height: int) -> None:
    os.makedirs(imgset_dir, exist_ok=True)
    rgba = draw_top_shelf(width, height)
    write_png(os.path.join(imgset_dir, png_name), width, height, rgba)
    write_json(
        os.path.join(imgset_dir, "Contents.json"),
        {
            "images": [{"filename": png_name, "idiom": "tv", "scale": "1x"}],
            "info": {"author": "xcode", "version": 1},
        },
    )


def main() -> None:
    os.makedirs(ASSETS_DIR, exist_ok=True)
    write_json(
        os.path.join(ASSETS_DIR, "Contents.json"),
        {"info": {"author": "xcode", "version": 1}},
    )

    # AccentColor.colorset (matches project.yml ASSETCATALOG_COMPILER_GLOBAL_ACCENT_COLOR_NAME)
    write_json(
        os.path.join(ASSETS_DIR, "AccentColor.colorset", "Contents.json"),
        {
            "colors": [
                {
                    "color": {
                        "color-space": "srgb",
                        "components": {
                            "alpha": "1.000",
                            "blue": "0.961",
                            "green": "0.737",
                            "red": "0.094",
                        },
                    },
                    "idiom": "universal",
                }
            ],
            "info": {"author": "xcode", "version": 1},
        },
    )

    # tvOS Brand Assets catalog
    os.makedirs(BRAND_DIR, exist_ok=True)
    write_json(
        os.path.join(BRAND_DIR, "Contents.json"),
        {
            "assets": [
                {
                    "filename": "App Icon - App Store.imagestack",
                    "idiom": "tv",
                    "role": "primary-app-icon",
                    "size": "1280x768",
                },
                {
                    "filename": "App Icon.imagestack",
                    "idiom": "tv",
                    "role": "primary-app-icon",
                    "size": "400x240",
                },
                {
                    "filename": "Top Shelf Image Wide.imageset",
                    "idiom": "tv",
                    "role": "top-shelf-image-wide",
                    "size": "2320x720",
                },
                {
                    "filename": "Top Shelf Image.imageset",
                    "idiom": "tv",
                    "role": "top-shelf-image",
                    "size": "1920x720",
                },
            ],
            "info": {"author": "xcode", "version": 1},
        },
    )

    build_imagestack(os.path.join(BRAND_DIR, "App Icon.imagestack"), 400, 240)
    build_imagestack(os.path.join(BRAND_DIR, "App Icon - App Store.imagestack"), 1280, 768)
    build_imageset(os.path.join(BRAND_DIR, "Top Shelf Image.imageset"), "Top Shelf Image.png", 1920, 720)
    build_imageset(
        os.path.join(BRAND_DIR, "Top Shelf Image Wide.imageset"),
        "Top Shelf Image Wide.png",
        2320,
        720,
    )
    print("Generated all tvOS visual assets successfully.")


if __name__ == "__main__":
    main()
