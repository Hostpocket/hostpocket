#!/usr/bin/env python3
"""Tether app logo — metallic 3D interlocking link on a dark field.

Motif: two interlocking rounded-rect links (a "tether"/bond), rendered with a
vertical chrome gradient, a bright top bevel and dark bottom edge for the 3D
metal read, plus a soft green key-light glow (brand signal color). Pure PIL so
it runs anywhere. Emits a 1024 master + all iOS/macOS/Android icon sizes.
"""
import math
import os
from PIL import Image, ImageDraw, ImageFilter

S = 1024
BG_TOP = (22, 24, 30)
BG_BOT = (8, 9, 12)
SIGNAL = (98, 232, 139)


def vgrad(w, h, top, bot):
    img = Image.new("RGB", (w, h))
    px = img.load()
    for y in range(h):
        t = y / max(1, h - 1)
        px_row = tuple(round(top[i] + (bot[i] - top[i]) * t) for i in range(3))
        for x in range(w):
            px[x, y] = px_row
    return img


def rounded_ring_mask(size, box, radius, thickness):
    """Mask (L) of a rounded-rect ring (link) outline."""
    m = Image.new("L", (size, size), 0)
    d = ImageDraw.Draw(m)
    d.rounded_rectangle(box, radius=radius, fill=255)
    inner = [box[0] + thickness, box[1] + thickness,
             box[2] - thickness, box[3] - thickness]
    d.rounded_rectangle(inner, radius=max(1, radius - thickness), fill=0)
    return m


def chrome_fill(size, mask):
    """Vertical brushed-chrome gradient clipped to mask, with bevel."""
    grad = Image.new("RGB", (size, size))
    px = grad.load()
    stops = [(0.00, (245, 247, 250)), (0.28, (150, 158, 170)),
             (0.5, (206, 212, 222)), (0.52, (120, 126, 138)),
             (0.75, (70, 74, 84)), (1.0, (168, 176, 188))]
    for y in range(size):
        t = y / (size - 1)
        for i in range(len(stops) - 1):
            a, ca = stops[i]
            b, cb = stops[i + 1]
            if a <= t <= b:
                k = (t - a) / (b - a)
                col = tuple(round(ca[j] + (cb[j] - ca[j]) * k) for j in range(3))
                break
        else:
            col = stops[-1][1]
        for x in range(size):
            px[x, y] = col
    out = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    out.paste(grad, (0, 0), mask)
    return out


def bevel(size, mask):
    """Top-light / bottom-shadow edge from the mask gradient."""
    blur = mask.filter(ImageFilter.GaussianBlur(6))
    up = blur.transform(size and (size, size), Image.AFFINE, (1, 0, 0, 0, 1, -6))
    dn = blur.transform((size, size), Image.AFFINE, (1, 0, 0, 0, 1, 6))
    import PIL.ImageChops as C
    hi = C.subtract(mask, dn)  # top rim
    lo = C.subtract(mask, up)  # bottom rim
    layer = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    layer.paste(Image.new("RGBA", (size, size), (255, 255, 255, 200)), (0, 0), hi)
    layer.paste(Image.new("RGBA", (size, size), (0, 0, 0, 170)), (0, 0), lo)
    return layer


def build_master():
    base = vgrad(S, S, BG_TOP, BG_BOT).convert("RGBA")

    # radial vignette + green key light top-left
    glow = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    gd = ImageDraw.Draw(glow)
    gd.ellipse([-S * 0.2, -S * 0.3, S * 0.7, S * 0.6],
               fill=(SIGNAL[0], SIGNAL[1], SIGNAL[2], 42))
    glow = glow.filter(ImageFilter.GaussianBlur(120))
    base = Image.alpha_composite(base, glow)

    th = int(S * 0.125)
    r = int(S * 0.17)
    # two centered interlocking links (chain), slight overlap in the middle
    boxA = [int(S*0.205), int(S*0.29), int(S*0.545), int(S*0.71)]
    boxB = [int(S*0.455), int(S*0.29), int(S*0.795), int(S*0.71)]
    maskA = rounded_ring_mask(S, boxA, r, th)
    maskB = rounded_ring_mask(S, boxB, r, th)

    def draw_link(canvas, mask):
        sh = Image.new("RGBA", (S, S), (0, 0, 0, 0))
        sh.paste(Image.new("RGBA", (S, S), (0, 0, 0, 150)), (0, 0), mask)
        sh = sh.filter(ImageFilter.GaussianBlur(20))
        canvas = Image.alpha_composite(canvas, sh.transform(
            (S, S), Image.AFFINE, (1, 0, -12, 0, 1, 18)))
        canvas = Image.alpha_composite(canvas, chrome_fill(S, mask))
        canvas = Image.alpha_composite(canvas, bevel(S, mask))
        # specular streak
        spec = Image.new("RGBA", (S, S), (0, 0, 0, 0))
        sd = ImageDraw.Draw(spec)
        sd.line([(0, int(S*0.4)), (S, int(S*0.33))], fill=(255, 255, 255, 90),
                width=int(S*0.02))
        spec = spec.filter(ImageFilter.GaussianBlur(10))
        clip = Image.new("RGBA", (S, S), (0, 0, 0, 0))
        clip.paste(spec, (0, 0), mask)
        return Image.alpha_composite(canvas, clip)

    # weave: link A fully, link B fully, then re-stamp the LEFT arc of link A
    # over B so the chain reads as interlocked, not stacked.
    base = draw_link(base, maskA)
    base = draw_link(base, maskB)
    import PIL.ImageChops as C
    left_gate = Image.new("L", (S, S), 0)
    ImageDraw.Draw(left_gate).rectangle(
        [0, 0, int(S*0.5), S], fill=255)
    weave = C.multiply(maskA, left_gate)
    base = Image.alpha_composite(base, chrome_fill(S, weave))
    base = Image.alpha_composite(base, bevel(S, weave))

    return base.convert("RGB")


def main():
    out = os.path.join(os.path.dirname(__file__), "..", "brand")
    os.makedirs(out, exist_ok=True)
    master = build_master()
    master.save(os.path.join(out, "tether-logo-1024.png"))
    print("wrote brand/tether-logo-1024.png")


if __name__ == "__main__":
    main()
