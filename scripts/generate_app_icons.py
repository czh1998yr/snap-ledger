#!/usr/bin/env python3
"""
Generate bespoke 'Tidal Ink Sea · 遇见海先生' App Icons for iOS, Web, and Windows.
Renders at 2048x2048 supersampled resolution using Mr. Hai's genuine calligraphy
signature (assets/brand/signature_mrhai.png) paired with warm xuan rice paper,
a rising cinnabar sun, and layered Song-ink tidal waves.
"""

import math
import os
from PIL import Image, ImageDraw, ImageFilter

ROOT = r"F:\code\snap_ledger"
SIG_PATH = os.path.join(ROOT, "assets", "brand", "signature_mrhai.png")
IOS_ICON_DIR = os.path.join(
    ROOT, "ios", "Runner", "Assets.xcassets", "AppIcon.appiconset"
)
WEB_DIR = os.path.join(ROOT, "web")
WIN_ICO_PATH = os.path.join(ROOT, "windows", "runner", "resources", "app_icon.ico")


def lerp(a: float, b: float, t: float) -> float:
    return a + (b - a) * t


def render_master_icon(size: int = 2048) -> Image.Image:
    # 1. Warm xuan rice-paper vertical gradient
    base = Image.new("RGBA", (size, size))
    px = base.load()
    top_rgb = (251, 247, 239)   # #FBF7EF
    mid_rgb = (244, 238, 224)   # #F4EEE0
    bot_rgb = (233, 224, 206)   # #E9E0CE
    for y in range(size):
        t = y / (size - 1)
        if t < 0.55:
            k = t / 0.55
            r = int(lerp(top_rgb[0], mid_rgb[0], k))
            g = int(lerp(top_rgb[1], mid_rgb[1], k))
            b = int(lerp(top_rgb[2], mid_rgb[2], k))
        else:
            k = (t - 0.55) / 0.45
            r = int(lerp(mid_rgb[0], bot_rgb[0], k))
            g = int(lerp(mid_rgb[1], bot_rgb[1], k))
            b = int(lerp(mid_rgb[2], bot_rgb[2], k))
        for x in range(size):
            px[x, y] = (r, g, b, 255)

    # Subtle radial warm paper glow in upper center
    glow = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    gdraw = ImageDraw.Draw(glow)
    gdraw.ellipse(
        [
            int(size * 0.08),
            int(size * 0.04),
            int(size * 0.92),
            int(size * 0.72),
        ],
        fill=(255, 252, 245, 78),
    )
    glow = glow.filter(ImageFilter.GaussianBlur(radius=size * 0.11))
    base = Image.alpha_composite(base, glow)

    # 2. Rising cinnabar sun (nestled serenely above the right tidal horizon)
    sun_cx = int(size * 0.74)
    sun_cy = int(size * 0.585)
    sun_r = int(size * 0.118)

    sun_halo = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    hdraw = ImageDraw.Draw(sun_halo)
    hdraw.ellipse(
        [
            sun_cx - int(sun_r * 1.9),
            sun_cy - int(sun_r * 1.9),
            sun_cx + int(sun_r * 1.9),
            sun_cy + int(sun_r * 1.9),
        ],
        fill=(197, 59, 40, 46),
    )
    sun_halo = sun_halo.filter(ImageFilter.GaussianBlur(radius=size * 0.06))
    base = Image.alpha_composite(base, sun_halo)

    sun_layer = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    sdraw = ImageDraw.Draw(sun_layer)
    # Concentric gradient circles for rich vermilion depth
    for i in range(sun_r, 0, -4):
        k = 1.0 - (i / sun_r)
        cr = int(lerp(181, 224, k))
        cg = int(lerp(51, 86, k))
        cb = int(lerp(34, 64, k))
        sdraw.ellipse(
            [sun_cx - i, sun_cy - i, sun_cx + i, sun_cy + i],
            fill=(cr, cg, cb, 245),
        )
    base = Image.alpha_composite(base, sun_layer)

    # 3. Three layered ink-wash tidal mountains/waves across the bottom
    def draw_wave(y_base_ratio, amp1, freq1, phase1, amp2, freq2, phase2, color):
        layer = Image.new("RGBA", (size, size), (0, 0, 0, 0))
        pts = []
        steps = 256
        for i in range(steps + 1):
            x = int(size * i / steps)
            nx = i / steps
            y = (
                size * y_base_ratio
                + size * amp1 * math.sin(nx * math.pi * freq1 + phase1)
                + size * amp2 * math.sin(nx * math.pi * freq2 + phase2)
            )
            pts.append((x, int(y)))
        pts.append((size, size))
        pts.append((0, size))
        ImageDraw.Draw(layer).polygon(pts, fill=color)
        return layer, pts[:-2]

    # Far misty teal wave
    w_far, _ = draw_wave(
        0.665, -0.055, 1.35, 0.25, 0.018, 2.8, 1.1, (42, 111, 127, 72)
    )
    base = Image.alpha_composite(base, w_far)

    # Mid slate-ink wave
    w_mid, _ = draw_wave(
        0.735, 0.042, 1.55, 2.35, -0.016, 3.1, 0.4, (33, 62, 74, 158)
    )
    base = Image.alpha_composite(base, w_mid)

    # Front deep pine-ink wave with subtle moonlight rim line
    w_front, front_crest = draw_wave(
        0.805, -0.044, 1.45, 0.75, 0.014, 2.7, 2.0, (22, 42, 51, 248)
    )
    base = Image.alpha_composite(base, w_front)

    rim = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    ImageDraw.Draw(rim).line(
        front_crest, fill=(247, 242, 232, 74), width=max(4, size // 340)
    )
    base = Image.alpha_composite(base, rim)

    # 4. Mr. Hai's genuine handwritten calligraphy 「遇见海先生」 in deep pine ink
    sig_src = Image.open(SIG_PATH).convert("RGBA")
    target_w = int(size * 0.80)
    target_h = int(target_w * sig_src.height / sig_src.width)
    sig_resized = sig_src.resize((target_w, target_h), Image.Resampling.LANCZOS)

    # Slightly thicken brush ink softly so strokes stay bold and crisp at 60pt
    alpha = sig_resized.getchannel("A")
    alpha_bold = alpha.filter(ImageFilter.MaxFilter(3))
    blended_alpha = Image.blend(alpha, alpha_bold, 0.55)

    tinted_sig = Image.new("RGBA", sig_resized.size, (20, 34, 42, 255))
    tinted_sig.putalpha(blended_alpha)

    sig_x = (size - target_w) // 2
    sig_y = int(size * 0.225)
    base.alpha_composite(tinted_sig, (sig_x, sig_y))

    # Flatten to opaque RGB (required by Apple App Store & Xcode for iOS AppIcon)
    return base.convert("RGB")


def main():
    master = render_master_icon(2048)

    ios_targets = [
        ("Icon-App-20x20@1x.png", 20),
        ("Icon-App-20x20@2x.png", 40),
        ("Icon-App-20x20@3x.png", 60),
        ("Icon-App-29x29@1x.png", 29),
        ("Icon-App-29x29@2x.png", 58),
        ("Icon-App-29x29@3x.png", 87),
        ("Icon-App-40x40@1x.png", 40),
        ("Icon-App-40x40@2x.png", 80),
        ("Icon-App-40x40@3x.png", 120),
        ("Icon-App-60x60@2x.png", 120),
        ("Icon-App-60x60@3x.png", 180),
        ("Icon-App-76x76@1x.png", 76),
        ("Icon-App-76x76@2x.png", 152),
        ("Icon-App-83.5x83.5@2x.png", 167),
        ("Icon-App-1024x1024@1x.png", 1024),
    ]

    for filename, px_size in ios_targets:
        out_path = os.path.join(IOS_ICON_DIR, filename)
        resized = master.resize((px_size, px_size), Image.Resampling.LANCZOS)
        resized.save(out_path, format="PNG", optimize=True)

    # Web icons & favicon
    web_targets = [
        (os.path.join(WEB_DIR, "favicon.png"), 64),
        (os.path.join(WEB_DIR, "icons", "Icon-192.png"), 192),
        (os.path.join(WEB_DIR, "icons", "Icon-512.png"), 512),
        (os.path.join(WEB_DIR, "icons", "Icon-maskable-192.png"), 192),
        (os.path.join(WEB_DIR, "icons", "Icon-maskable-512.png"), 512),
    ]
    for path, px_size in web_targets:
        os.makedirs(os.path.dirname(path), exist_ok=True)
        master.resize((px_size, px_size), Image.Resampling.LANCZOS).save(
            path, format="PNG", optimize=True
        )

    # Windows multi-size .ico
    os.makedirs(os.path.dirname(WIN_ICO_PATH), exist_ok=True)
    master.resize((256, 256), Image.Resampling.LANCZOS).save(
        WIN_ICO_PATH,
        format="ICO",
        sizes=[(16, 16), (32, 32), (48, 48), (64, 64), (128, 128), (256, 256)],
    )

    print("Generated all iOS (15), Web (5), and Windows (.ico) app icons successfully.")


if __name__ == "__main__":
    main()
