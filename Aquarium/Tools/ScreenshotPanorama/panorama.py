"""App Store screenshots as one continuous picture per platform.

Each set is drawn on one wide canvas — the sea background, the devices, the
headlines — and then cut into the store's own screenshot size, so a person
swiping through the listing sees a single scene that runs from card to card.
Devices that cross a cut are what make the cards read as one picture.

    python3 panorama.py [iphone|watch|duo|tv ...]

Captures come from `captures/` (see README.md for how they were taken) and
the cut screenshots land in `../../AppStore/Screenshots-Panorama/<set>/`,
with `strip.png` (the whole canvas) and `preview.png` (the cards with the
store's gaps between them) beside them for checking the seams.
"""

import math
import os
import random
import re
import sys

from PIL import Image, ImageDraw, ImageFilter, ImageFont

HERE = os.path.dirname(os.path.abspath(__file__))
CAPTURES = os.path.join(HERE, "captures")
OUT = os.path.normpath(os.path.join(HERE, "..", "..", "AppStore", "Screenshots-Panorama"))
FONT = "/System/Library/Fonts/SFNS.ttf"

WHITE = (255, 255, 255)
ACCENT = (196, 176, 255)        # the lavender of "rium"
PILL = (255, 255, 255, 34)
PILL_EDGE = (255, 255, 255, 70)


def font(size, weight="Bold"):
    f = ImageFont.truetype(FONT, size)
    f.set_variation_by_name(weight)
    return f


def capture(name):
    return Image.open(os.path.join(CAPTURES, name)).convert("RGBA")


# ---------------------------------------------------------------- background

def sea(width, height, seed=3):
    """Deep water lit from above: a gradient, light shafts, one ribbon of
    surface light that snakes through every card, and bubbles. Drawn once
    for the whole strip, so it is continuous across the cuts."""
    rnd = random.Random(seed)
    top, bottom = (54, 30, 120), (8, 10, 34)
    grad = Image.new("RGB", (1, height))
    for y in range(height):
        t = (y / height) ** 0.8
        grad.putpixel((0, y), tuple(int(a + (b - a) * t) for a, b in zip(top, bottom)))
    img = grad.resize((width, height)).convert("RGBA")

    # Soft pools of colour, spaced along the strip.
    glow = Image.new("RGBA", (width, height), (0, 0, 0, 0))
    g = ImageDraw.Draw(glow)
    step = height * 0.9
    x = -step * 0.3
    i = 0
    while x < width + step:
        r = height * rnd.uniform(0.35, 0.6)
        cy = height * rnd.uniform(0.15, 0.75)
        col = [(124, 77, 255, 120), (0, 184, 212, 80), (213, 0, 249, 70)][i % 3]
        g.ellipse([x - r, cy - r, x + r, cy + r], fill=col)
        x += step * rnd.uniform(0.7, 1.1)
        i += 1
    img.alpha_composite(glow.filter(ImageFilter.GaussianBlur(height * 0.12)))

    # Light shafts from the surface, all leaning the same way.
    rays = Image.new("RGBA", (width, height), (0, 0, 0, 0))
    r = ImageDraw.Draw(rays)
    x = -height * 0.5
    while x < width:
        w = height * rnd.uniform(0.03, 0.09)
        lean = height * 0.45
        r.polygon([(x, 0), (x + w, 0), (x + w + lean, height), (x + lean, height)],
                  fill=(200, 190, 255, rnd.randint(10, 22)))
        x += height * rnd.uniform(0.12, 0.3)
    img.alpha_composite(rays.filter(ImageFilter.GaussianBlur(height * 0.012)))

    # The ribbon: two sine waves summed, so it never repeats card to card.
    ribbon = Image.new("RGBA", (width, height), (0, 0, 0, 0))
    d = ImageDraw.Draw(ribbon)
    base = height * 0.62
    amp = height * 0.07
    for k, (alpha, thick) in enumerate([(70, 0.05), (110, 0.012), (60, 0.006)]):
        pts = [(x, base + k * height * 0.03 + amp * math.sin(x / (height * 0.32))
                + amp * 0.5 * math.sin(x / (height * 0.11) + 1.3))
               for x in range(-20, width + 20, 6)]
        d.line(pts, fill=(180, 150, 255, alpha), width=max(2, int(height * thick)))
    img.alpha_composite(ribbon.filter(ImageFilter.GaussianBlur(height * 0.004)))

    # Bubbles, rising in loose columns.
    bubbles = Image.new("RGBA", (width, height), (0, 0, 0, 0))
    b = ImageDraw.Draw(bubbles)
    for _ in range(int(width / height * 40)):
        bx = rnd.uniform(0, width)
        by = rnd.uniform(0, height)
        br = height * rnd.choice([0.002, 0.003, 0.005, 0.008, 0.012])
        b.ellipse([bx - br, by - br, bx + br, by + br], outline=(220, 210, 255, 90),
                  width=max(1, int(br * 0.18)))
        b.ellipse([bx - br * 0.45, by - br * 0.6, bx - br * 0.1, by - br * 0.25],
                  fill=(255, 255, 255, 80))
    img.alpha_composite(bubbles)
    return img


# ---------------------------------------------------------------- devices

def rounded_mask(size, radius):
    m = Image.new("L", size, 0)
    ImageDraw.Draw(m).rounded_rectangle([0, 0, size[0] - 1, size[1] - 1], radius=radius, fill=255)
    return m


def framed(screen, width, kind):
    """The screen inside a drawn device, at `width` px of screen."""
    scale = width / screen.width
    sw, sh = width, round(screen.height * scale)
    shot = screen.resize((sw, sh), Image.LANCZOS)
    short = min(sw, sh)
    if kind == "phone":
        bezel, radius = round(short * 0.032), round(short * 0.14)
    elif kind in ("duo", "ipad"):
        bezel, radius = round(short * 0.022), round(short * 0.055)
    elif kind == "watch":
        bezel, radius = round(short * 0.07), round(short * 0.24)
    else:  # tv
        bezel, radius = round(short * 0.012), round(short * 0.018)
    W, H = sw + 2 * bezel, sh + 2 * bezel
    dev = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    d = ImageDraw.Draw(dev)
    outer = radius + bezel
    d.rounded_rectangle([0, 0, W - 1, H - 1], radius=outer, fill=(16, 16, 20, 255))
    rim = max(2, round(bezel * 0.22))
    d.rounded_rectangle([0, 0, W - 1, H - 1], radius=outer, outline=(120, 116, 140, 255), width=rim)
    d.rounded_rectangle([rim, rim, W - 1 - rim, H - 1 - rim], radius=outer - rim,
                        outline=(40, 38, 52, 255), width=rim)
    dev.paste(shot, (bezel, bezel), rounded_mask((sw, sh), radius))
    if kind == "phone":
        # The Dynamic Island: on the short edge the status bar sits on.
        if sh > sw:
            iw, ih = round(sw * 0.29), round(sw * 0.085)
            x0, y0 = bezel + (sw - iw) // 2, bezel + round(sw * 0.028)
        else:
            iw, ih = round(sh * 0.085), round(sh * 0.29)
            x0, y0 = bezel + round(sh * 0.028), bezel + (sh - ih) // 2
        d.rounded_rectangle([x0, y0, x0 + iw, y0 + ih], radius=min(iw, ih) // 2, fill=(0, 0, 0, 255))
    if kind == "duo":
        # The fold: a faint crease down the middle of the open screen.
        cx = bezel + sw // 2
        crease = Image.new("RGBA", (W, H), (0, 0, 0, 0))
        ImageDraw.Draw(crease).line([(cx, bezel), (cx, bezel + sh)], fill=(255, 255, 255, 26),
                                    width=max(2, round(sw * 0.003)))
        dev.alpha_composite(crease)
    if kind == "watch":
        # Digital Crown and side button, standing proud of the right edge.
        cw, ch = round(bezel * 0.9), round(H * 0.16)
        body = Image.new("RGBA", (W + cw, H), (0, 0, 0, 0))
        bd = ImageDraw.Draw(body)
        bd.rounded_rectangle([W - cw, H * 0.24, W + cw - 1, H * 0.24 + ch], radius=cw // 2,
                             fill=(70, 68, 84, 255), outline=(140, 136, 160, 255), width=2)
        bd.rounded_rectangle([W - cw * 0.6, H * 0.52, W + cw * 0.4, H * 0.52 + ch * 1.1],
                             radius=cw // 3, fill=(50, 48, 62, 255))
        body.alpha_composite(dev)
        dev = body
    return dev


class Canvas:
    def __init__(self, card_w, card_h, cards, seed=3):
        self.card_w, self.card_h, self.cards = card_w, card_h, cards
        self.img = sea(card_w * cards, card_h, seed)

    def place(self, device, cx, top, rotate=0.0, shadow=True):
        dev = device.rotate(rotate, resample=Image.BICUBIC, expand=True) if rotate else device
        x, y = round(cx - dev.width / 2), round(top)
        if shadow:
            sh = Image.new("RGBA", dev.size, (0, 0, 0, 0))
            sh.putalpha(dev.getchannel("A").point(lambda v: int(v * 0.6)))
            pad = round(self.card_h * 0.03)
            big = Image.new("RGBA", (dev.width + 2 * pad, dev.height + 2 * pad), (0, 0, 0, 0))
            big.alpha_composite(sh, (pad, pad))
            big = big.filter(ImageFilter.GaussianBlur(pad * 0.5))
            self.img.alpha_composite(big, (x - pad, y - pad + round(pad * 0.6))) if x - pad >= 0 \
                else self._composite(big, x - pad, y - pad + round(pad * 0.6))
        self._composite(dev, x, y)

    def _composite(self, layer, x, y):
        """alpha_composite that tolerates a layer hanging off any edge."""
        W, H = self.img.size
        sx, sy = max(0, -x), max(0, -y)
        ex, ey = min(layer.width, W - x), min(layer.height, H - y)
        if ex <= sx or ey <= sy:
            return
        self.img.alpha_composite(layer.crop((sx, sy, ex, ey)), (x + sx, y + sy))

    def _span(self, card, region):
        """Where text goes: the card, or `region` = (x, width) in strip px."""
        return region if region else (card * self.card_w, self.card_w)

    def headline(self, card, lines, top, size, align="center", region=None, white=1):
        """`white` is how many lines, from the top, are white; the rest are
        the accent colour."""
        d = ImageDraw.Draw(self.img)
        f = font(size)
        x0, width = self._span(card, region)
        y = top
        for i, text in enumerate(lines):
            w = d.textlength(text, font=f)
            x = x0 + (width - w) / 2 if align == "center" else x0
            d.text((x, y), text, font=f, fill=WHITE if i < white else ACCENT)
            y += size * 1.12
        return y

    def pills(self, card, labels, top, size, gap=None, align="center", region=None):
        """Feature chips in rows that fit the card (or the region)."""
        f = font(size, "Semibold")
        layer = Image.new("RGBA", self.img.size, (0, 0, 0, 0))
        d = ImageDraw.Draw(layer)
        padx, h = size * 0.9, size * 2.0
        gap = gap or size * 0.5
        x0, span = self._span(card, region)
        limit = span * 0.86 if region is None else span
        rows, row, width = [], [], 0
        for label in labels:
            w = d.textlength(label, font=f) + 2 * padx
            if row and width + gap + w > limit:
                rows.append((row, width))
                row, width = [], 0
            width += (gap if row else 0) + w
            row.append((label, w))
        rows.append((row, width))
        y = top
        for row, width in rows:
            x = x0 + (span - width) / 2 if align == "center" else x0
            for label, w in row:
                d.rounded_rectangle([x, y, x + w, y + h], radius=h / 2, fill=PILL, outline=PILL_EDGE,
                                    width=max(2, size // 18))
                d.text((x + w / 2, y + h / 2), label, font=f, fill=WHITE, anchor="mm")
                x += w + gap
            y += h + gap
        self.img.alpha_composite(layer)

    def _clear_cards(self, out):
        """Numbered cards beyond this set's count are left over from a
        longer earlier render; remove them so the folder holds only these."""
        for f in os.listdir(out):
            stem, ext = os.path.splitext(f)
            if ext == ".png" and stem.isdigit() and int(stem) > self.cards:
                os.remove(os.path.join(out, f))

    def save(self, name, gap_px):
        out = os.path.join(OUT, name)
        os.makedirs(out, exist_ok=True)
        self._clear_cards(out)
        flat = self.img.convert("RGB")
        flat.save(os.path.join(out, "strip.png"))
        cards = [flat.crop((i * self.card_w, 0, (i + 1) * self.card_w, self.card_h)) for i in range(self.cards)]
        for i, c in enumerate(cards):
            c.save(os.path.join(out, f"{i + 1}.png"))
        prev = Image.new("RGB", (self.cards * self.card_w + (self.cards - 1) * gap_px, self.card_h), (242, 242, 247))
        for i, c in enumerate(cards):
            prev.paste(c, (i * (self.card_w + gap_px), 0))
        scale = 1600 / prev.height if prev.height > 1600 else 1
        prev.resize((round(prev.width * scale / 2), round(prev.height * scale / 2)), Image.LANCZOS) \
            .save(os.path.join(out, "preview.png"))
        print(f"{name}: {self.cards} x {self.card_w}x{self.card_h} -> {out}")

    def save_resized(self, name, size):
        """The same cards at another store size: scaled to cover it, then
        trimmed top and bottom (or a pixel at the sides), card by card."""
        out = os.path.join(OUT, name)
        os.makedirs(out, exist_ok=True)
        self._clear_cards(out)
        tw, th = size
        flat = self.img.convert("RGB")
        s = max(tw / self.card_w, th / self.card_h)
        for i in range(self.cards):
            card = flat.crop((i * self.card_w, 0, (i + 1) * self.card_w, self.card_h))
            card = card.resize((round(self.card_w * s), round(self.card_h * s)), Image.LANCZOS)
            x, y = (card.width - tw) // 2, (card.height - th) // 2
            card.crop((x, y, x + tw, y + th)).save(os.path.join(out, f"{i + 1}.png"))
        print(f"{name}: {self.cards} x {tw}x{th} -> {out}")


# ---------------------------------------------------------------- the sets

def iphone():
    """6.9" iPhone, six cards. The opening line reads across the first two
    cards, over Home and the player held upright; then Live TV, Downloads,
    Music and the Movies library, one per card. Every phone is shown whole."""
    W, H = 1320, 2868
    c = Canvas(W, H, 6, seed=3)
    # Cards 1-2: one statement, its second half on the second card.
    big, top = 138, 200
    c.headline(0, ["A full-featured", "Jellyfin client", "for iOS."], top, big, white=2)
    c.headline(1, ["Transcoding,", "downloads, Seerr,", "Live TV and", "much more."], top, big,
               white=0)
    head, low = 118, 330
    c.headline(2, ["Live TV with a", "full channel guide"], low, head)
    c.headline(3, ["Downloads, original", "or transcoded"], low, head)
    c.headline(4, ["Music with stations", "built from your plays"], low, head)
    c.headline(5, ["Every film in your", "library, at a glance"], low, head)
    phone = lambda name, w: framed(capture(name), w, "phone")
    # Every phone is shown whole, its bottom edge 60 px above the card's,
    # so each is sized to fit the room left under its headline. A framed
    # phone stands 2.237 times its screen width.
    fit = lambda top: round((H - 60 - top) / 2.237)
    # Cards 1-2: Home, then the player upright (portrait), under the opening line.
    c.place(phone("iphone-home.png", fit(900)), 0.5 * W, 900)
    c.place(phone("iphone-player-portrait.png", fit(900)), 1.5 * W, 900)
    # Cards 3-6: one phone each, under a two-line headline.
    for i, name in enumerate(["iphone-livetv.png", "iphone-downloads.png", "iphone-music.png",
                              "iphone-movies.png"]):
        c.place(phone(name, fit(680)), (2.5 + i) * W, 680)
    c.save("iPhone-6.9in", gap_px=60)
    # The other portrait sizes App Store Connect takes for iPhone.
    for name, size in [("iPhone-6.9in-1290x2796", (1290, 2796)), ("iPhone-6.5in-1284x2778", (1284, 2778)),
                       ("iPhone-6.5in-1242x2688", (1242, 2688)), ("iPhone-6.3in-1206x2622", (1206, 2622))]:
        c.save_resized(name, size)


def ipad():
    """13" iPad, landscape, six cards. The opening line reads across the
    first two cards, over Home (sidebar open) and the paused player; then
    Live TV, Downloads, Music and the Movies library. Every screen sits
    straight and centred in its own card."""
    W, H = 2752, 2064
    c = Canvas(W, H, 6, seed=9)
    c.headline(0, ["A full-featured Jellyfin", "client for iPadOS."], 110, 124, white=2)
    c.headline(1, ["Transcoding, downloads, Seerr,", "Live TV and much more."], 110, 124, white=0)
    for i, text in enumerate(["Live TV with a full channel guide", "Downloads, original or transcoded",
                              "Music with stations built from your plays",
                              "Every film in your library, at a glance"]):
        c.headline(2 + i, [text], 120, 104)
    pad = lambda name, w: framed(capture(name), w, "ipad")
    for i, name in enumerate(["ipad-home.png", "ipad-player.png"]):
        c.place(pad(name, 2020), (0.5 + i) * W, 470)
    for i, name in enumerate(["ipad-livetv.png", "ipad-downloads.png", "ipad-music.png",
                              "ipad-movies.png"]):
        c.place(pad(name, 2200), (2.5 + i) * W, 330)
    c.save("iPad-13in", gap_px=60)
    c.save_resized("iPad-12.9in-2732x2048", (2732, 2048))


def watch():
    """Apple Watch 46 mm: the screens as they are, on one continuous sea; the
    crowns reach toward the next card."""
    W, H = 416, 496
    c = Canvas(W, H, 3, seed=11)
    for i, name in enumerate(["watch-home.png", "watch-album.png", "watch-nowplaying.png"]):
        c.place(framed(capture(name), 300, "watch"), i * W + W * 0.5 + 6, 44)
    c.save("AppleWatch-46mm", gap_px=20)


def cascade(c, shots, kind, heads, head_size):
    """Five screens across three landscape cards, alternating high and low so
    every other one crosses a cut: high ones in the middle of a card, low
    ones over the cuts and in front."""
    W, H = c.card_w, c.card_h
    for i, text in enumerate(heads):
        c.headline(i, [text], H * 0.045, head_size)
    aspect = capture(shots[0]).height / capture(shots[0]).width
    if W / H > 1.9:
        # A wide card has no room for two rows: one row, each screen as tall
        # as the card allows, every other one sitting over a cut.
        top = H * 0.135
        width = min(W * 0.58, (H * 0.975 - top) / aspect)
        for i, name in enumerate(shots):
            c.place(framed(capture(name), round(width), kind), (0.3 + 0.6 * i) * W, top,
                    rotate=1.5 if i % 2 else -1.5)
        return
    high_top, low_top = H * 0.15, H * 0.33
    width = min(W * 0.64, (H * 0.985 - low_top) / aspect / 1.05)
    spots = [(0.35, high_top), (1.0, low_top), (1.55, high_top), (2.08, low_top), (2.65, high_top)]
    for i in [0, 2, 4, 1, 3]:
        cx, top = spots[i]
        c.place(framed(capture(shots[i]), round(width), kind), cx * W, top,
                rotate=(-2 if i == 1 else 2) if top == low_top else 0)


def _solve(a, b):
    """Gaussian elimination for the small systems perspective() needs."""
    n = len(b)
    m = [row[:] + [b[i]] for i, row in enumerate(a)]
    for col in range(n):
        piv = max(range(col, n), key=lambda r: abs(m[r][col]))
        m[col], m[piv] = m[piv], m[col]
        for r in range(n):
            if r != col:
                f = m[r][col] / m[col][col]
                m[r] = [x - f * y for x, y in zip(m[r], m[col])]
    return [m[i][n] / m[i][i] for i in range(n)]


def perspective(img, quad, size):
    """`img` drawn into the four corners `quad` (top-left, top-right,
    bottom-right, bottom-left) of a new transparent image of `size`."""
    w, h = img.size
    src = [(0, 0), (w, 0), (w, h), (0, h)]
    a, b = [], []
    for (x, y), (u, v) in zip(quad, src):
        a.append([x, y, 1, 0, 0, 0, -u * x, -u * y]); b.append(u)
        a.append([0, 0, 0, x, y, 1, -v * x, -v * y]); b.append(v)
    return img.transform(size, Image.PERSPECTIVE, _solve(a, b), Image.BICUBIC)


def duo_laptop(screen, width, yaw=30, pitch=34, lean=14):
    """The Duo half folded, standing like a small laptop and seen in three
    quarters: the top half of the inside screen stands (leaning back `lean`
    degrees), the bottom half lies flat toward the viewer, and the whole
    device is turned `yaw` degrees about the vertical axis and seen from
    `pitch` degrees above, in perspective."""
    dev = framed(screen, width, "ipad")
    W, H = dev.size
    mid = H // 2
    lid, base = dev.crop((0, 0, W, mid)), dev.crop((0, mid, W, H))
    h = mid
    a, b, c = math.radians(yaw), math.radians(pitch), math.radians(lean)
    dist = 3.2 * h

    def project(x, y, z):
        # Turn about the vertical axis, then tip toward the camera, then
        # perspective: x right, y up, z toward the viewer.
        x, z = x * math.cos(a) + z * math.sin(a), -x * math.sin(a) + z * math.cos(a)
        y, z = y * math.cos(b) - z * math.sin(b), y * math.sin(b) + z * math.cos(b)
        s = dist / (dist - z)
        return x * s, -y * s

    hw = W / 2
    top = (h * math.cos(c), -h * math.sin(c))
    lid_q = [project(-hw, *top), project(hw, *top), project(hw, 0, 0), project(-hw, 0, 0)]
    base_q = [project(-hw, 0, 0), project(hw, 0, 0), project(hw, 0, h), project(-hw, 0, h)]
    pts = lid_q + base_q
    x0, y0 = min(p[0] for p in pts), min(p[1] for p in pts)
    size = (math.ceil(max(p[0] for p in pts) - x0) + 2, math.ceil(max(p[1] for p in pts) - y0) + 2)
    shift = lambda q: [(x - x0, y - y0) for x, y in q]
    lid_q, base_q = shift(lid_q), shift(base_q)
    base_img = perspective(base, base_q, size)
    # The base faces up and away from the light a little.
    shade = Image.new("RGBA", size, (0, 0, 0, 0))
    shade.putalpha(base_img.getchannel("A").point(lambda v: int(v * 0.22)))
    base_img.alpha_composite(shade)
    out = perspective(lid, lid_q, size)
    out.alpha_composite(base_img)
    ImageDraw.Draw(out).line([lid_q[3], lid_q[2]], fill=(10, 10, 14, 255),
                             width=max(4, round(W * 0.006)))
    return out


def duo_front(name, width):
    """The closed Duo's front screen. A simctl capture has no camera, so the
    lens is painted where the hardware puts it, in the status column."""
    shot = capture(name).copy()
    s = shot.width / 1398
    cx, cy, r = 1254 * s, 143 * s, 55 * s
    ImageDraw.Draw(shot).ellipse([cx - r, cy - r, cx + r, cy + r], fill=(0, 0, 0, 255))
    return framed(shot, width, "ipad")


def duo():
    """iPhone Duo, five cards: the inside screen's Home, the player half
    folded like a laptop (picture and Up Next), the player open flat with
    its Quality menu up under the transcoding line, then
    Music and Home on the front screen. Rendered at the inner display's 2853x2007 and cut again at
    the outer's 2034x1398, the two sizes the store's iPhone Duo entry takes."""
    W, H = 2853, 2007
    c = Canvas(W, H, 5, seed=17)
    c.headline(0, ["A full-featured Jellyfin", "client for iOS."], 100, 118, white=2)
    c.headline(1, ["\u201cLaptop\u201d and \u201ctent\u201d mode ready"], 130, 118)
    c.headline(2, ["Transcoding, downloads, Seerr,", "Live TV and much more."], 100, 118)
    for i, text in enumerate(["Music on the front screen", "Works beautifully, inside and out"]):
        c.headline(3 + i, [text], 130, 118)
    opened = lambda name, w: framed(capture(name), w, "duo")
    c.place(opened("duo-home.png", 2250), 0.5 * W, 450)
    c.place(duo_laptop(capture("duo-laptop-player.png"), 1040), 1.5 * W, 330)
    # The player open flat with its Quality (transcode) menu up, whole,
    # under the two-line transcoding headline.
    c.place(opened("duo-player-quality.png", 2120), 2.5 * W, 400)
    for i, name in enumerate(["duo-out-music.png", "duo-out-home.png"]):
        c.place(duo_front(name, 1100), (3.5 + i) * W, 350)
    c.save("iPhoneDuo-mixed-inner", gap_px=70)
    c.save_resized("iPhoneDuo-mixed-outer", (2034, 1398))


def tv():
    """Apple TV, 1080p, six cards. The opening line reads across the first
    two, over Home and the paused player; then the Quality panel, Live TV,
    the audio delays and the Movies library. Every television is the same
    size at the same height, whole on its card."""
    W, H = 1920, 1080
    c = Canvas(W, H, 6, seed=5)
    c.headline(0, ["A full-featured Jellyfin", "client for tvOS."], 64, 84, white=2)
    c.headline(1, ["Transcoding, Live TV, automatic", "audio delay settings and much more."], 70, 70, white=0)
    for i, text in enumerate(["Original quality, or transcoded to fit your network",
                              "Live TV with a full channel guide",
                              "Audio delay per frame rate, measured by iPhone",
                              "Every film in your library, at a glance"]):
        c.headline(2 + i, [text], 70, 64)
    tv = lambda name: framed(capture(name), 1340, "tv")
    for i, name in enumerate(["tv-home.png", "tvp-player.png", "tvp-quality.png", "tv-livetv.png",
                              "tv-audiodelay.png", "tv-movies.png"]):
        c.place(tv(name), (0.5 + i) * W, 280)
    c.save("AppleTV", gap_px=40)


def header():
    """The product page header (App Store Connect › Header and Search Results
    › Header): one 3840x1646 PNG, 21:9, no alpha. The store crops it per
    device and orientation, and only the centred 1646x661 "art safe area"
    (x 1097, y 493) is sure to show, so the devices sit inside that box and
    the sea fills the rest. No text: the store lays the app's name over it.
    Writes header.png and header-guides.png (safe area outlined)."""
    W, H = 3840, 1646
    sx, sy, sw, sh = 1097, 493, 1646, 661
    c = Canvas(W, H, 1, seed=11)
    # A pool of light behind the devices, so the eye lands in the safe area.
    glow = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    ImageDraw.Draw(glow).ellipse([sx - 150, sy - 120, sx + sw + 150, sy + sh + 160],
                                 fill=(124, 77, 255, 110))
    c.img.alpha_composite(glow.filter(ImageFilter.GaussianBlur(170)))
    c.place(framed(capture("tv-home.png"), 1060, "tv"), sx + sw / 2, sy + 20)
    c.place(framed(capture("ipad-home.png"), 640, "ipad"), sx + 345, sy + sh - 512)
    c.place(framed(capture("iphone-home.png"), 228, "phone"), sx + sw - 170, sy + sh - 522)
    out = c.img.convert("RGB")
    dest = os.path.join(OUT, "Header")
    os.makedirs(dest, exist_ok=True)
    out.save(os.path.join(dest, "header.png"))
    guides = out.copy()
    ImageDraw.Draw(guides).rectangle([sx, sy, sx + sw, sy + sh], outline=(255, 214, 10), width=6)
    guides.save(os.path.join(dest, "header-guides.png"))


# ---------------------------------------------------------------- brand

ICON_SVG = os.path.normpath(os.path.join(HERE, "..", "..", "..", "Linux", "Aquarium.svg"))
ROUNDED = "/System/Library/Fonts/SFNSRounded.ttf"
BRAND = (139, 92, 246)          # #8b5cf6, the wordmark bubble's purple


def _nums(s):
    return [float(v) for v in re.findall(r"-?\d+(?:\.\d+)?", s)]


def _attrs(tag):
    return dict(re.findall(r'([\w-]+)="([^"]*)"', tag))


def _ellipse_pts(cx, cy, rx, ry, deg, n=48):
    a = math.radians(deg)
    return [(cx + rx * math.cos(t) * math.cos(a) - ry * math.sin(t) * math.sin(a),
             cy + rx * math.cos(t) * math.sin(a) + ry * math.sin(t) * math.cos(a))
            for t in (2 * math.pi * i / n for i in range(n))]


def _path_polys(d):
    """M/L/Q/Z path data to polygons (Q sampled), one per subpath."""
    polys, cur, pos = [], [], (0, 0)
    for cmd, args in re.findall(r"([MLQZ])([^MLQZ]*)", d):
        v = _nums(args)
        if cmd == "M":
            if cur:
                polys.append(cur)
            pos = (v[0], v[1]); cur = [pos]
            v = v[2:]; cmd = "L"
        if cmd == "L":
            for i in range(0, len(v), 2):
                pos = (v[i], v[i + 1]); cur.append(pos)
        elif cmd == "Q":
            for i in range(0, len(v), 4):
                (x0, y0), (qx, qy), (x1, y1) = pos, (v[i], v[i + 1]), (v[i + 2], v[i + 3])
                for k in range(1, 17):
                    t = k / 16
                    cur.append(((1 - t) ** 2 * x0 + 2 * (1 - t) * t * qx + t * t * x1,
                                (1 - t) ** 2 * y0 + 2 * (1 - t) * t * qy + t * t * y1))
                pos = (x1, y1)
        elif cmd == "Z" and cur:
            polys.append(cur); cur = []
    if cur:
        polys.append(cur)
    return polys


def icon_art(size):
    """The app icon drawn from Linux/Aquarium.svg (the flattened AppIcon.icon):
    gradient tile, bubbles, the tank ring and the play triangle."""
    svg = open(ICON_SVG).read()
    k = 2048 / 1024                     # draw at 2048, scale down at the end
    S = 2048
    # Gradient (0.2, 0) -> (0.8, 1), #c26bfb -> #2c7ef0, built at 256 and scaled.
    g = Image.new("RGB", (256, 256))
    x1, y1, dx, dy = 51.2, 0.0, 153.6, 256.0
    L2 = dx * dx + dy * dy
    a, b = (194, 107, 251), (44, 126, 240)
    g.putdata([tuple(int(a[c] + (b[c] - a[c]) * min(1, max(0, ((x - x1) * dx + (y - y1) * dy) / L2)))
                     for c in range(3)) for y in range(256) for x in range(256)])
    art = g.resize((S, S), Image.BICUBIC).convert("RGBA")
    over = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    d = ImageDraw.Draw(over)
    sc = lambda pts: [(x * k, y * k) for x, y in pts]
    for tag in re.findall(r"<(?:circle|ellipse)[^>]*/>", svg):
        at = _attrs(tag)
        op = float(at.get("opacity", 1))
        cx, cy = float(at["cx"]) * k, float(at["cy"]) * k
        if tag.startswith("<circle"):
            r = float(at["r"]) * k
            if at.get("fill") == "none":
                w = float(at["stroke-width"]) * k
                d.ellipse([cx - r - w / 2, cy - r - w / 2, cx + r + w / 2, cy + r + w / 2],
                          outline=(255, 255, 255, int(255 * op)), width=round(w))
            else:
                d.ellipse([cx - r, cy - r, cx + r, cy + r], fill=(255, 255, 255, int(255 * op)))
        else:
            deg = _nums(at.get("transform", "rotate(0"))[0]
            d.polygon(_ellipse_pts(cx, cy, float(at["rx"]) * k, float(at["ry"]) * k, deg),
                      fill=(255, 255, 255, int(255 * op)))
    art.alpha_composite(over)
    # Ring (even-odd: outer minus inner) and play, each with the soft "lift" shadow.
    mask = Image.new("L", (S, S), 0)
    md = ImageDraw.Draw(mask)
    paths = re.findall(r'<path d="([^"]+)"', svg)
    ring = _path_polys(paths[0])
    md.polygon(sc(ring[0]), fill=255)
    md.polygon(sc(ring[1]), fill=0)
    for poly in _path_polys(paths[1]):
        md.polygon(sc(poly), fill=255)
    shadow = Image.new("RGBA", (S, S), (28, 16, 80, 0))
    shadow.putalpha(mask.point(lambda v: int(v * 0.32)))
    shadow = shadow.filter(ImageFilter.GaussianBlur(16 * k))
    art.alpha_composite(shadow, (0, round(12 * k)))
    white = Image.new("RGBA", (S, S), (255, 255, 255, 255))
    art.paste(white, (0, 0), mask)
    tile = rounded_mask((S, S), round(230 * k))
    out = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    out.paste(art, (0, 0), tile)
    return out.resize((size, size), Image.LANCZOS)


def bubble(d, ring=(255, 255, 255), ring_a=230, fill_a=40):
    """A bubble in the icon's style: faint fill, ring, highlight top-left."""
    S = max(8, round(d * 3))
    img = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    g = ImageDraw.Draw(img)
    w = max(2, round(S * 0.07))
    g.ellipse([0, 0, S - 1, S - 1], fill=ring + (fill_a,))
    g.ellipse([w / 2, w / 2, S - 1 - w / 2, S - 1 - w / 2], outline=ring + (ring_a,), width=w)
    g.polygon(_ellipse_pts(S * 0.31, S * 0.29, S * 0.13, S * 0.08, -40), fill=(255, 255, 255, 235))
    return img.resize((round(d), round(d)), Image.LANCZOS)


def wordmark_font(size):
    f = ImageFont.truetype(ROUNDED, size)
    f.set_variation_by_name("Heavy")
    return f


def wordmark_art(size, wobble=True):
    """"aquarıum" in heavy SF Rounded, the i's dot a purple bubble, as in
    Shared/Wordmark.swift. With wobble each letter bobs and tips a little,
    as if floating. Returns (image, bubble centre in the image)."""
    f = wordmark_font(size)
    text = "aquarıum"
    asc, desc = f.getmetrics()
    pad = round(size * 0.5)
    widths = [f.getlength(text[:i]) for i in range(len(text) + 1)]
    W = round(widths[-1]) + 2 * pad
    H = asc + desc + 2 * pad
    img = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    base = pad + asc
    bub_c = None
    for i, ch in enumerate(text):
        gw = round(f.getlength(ch)) + 2 * pad
        glyph = Image.new("RGBA", (gw, H), (0, 0, 0, 0))
        ImageDraw.Draw(glyph).text((pad, base), ch, font=f, fill=WHITE, anchor="ls")
        dy, rot = 0, 0
        if wobble:
            dy = round(size * 0.075 * math.sin(i * 1.15 + 0.4))
            rot = 8 * math.sin(i * 1.7 + 1.0)
        if rot:
            glyph = glyph.rotate(rot, resample=Image.BICUBIC, center=(gw / 2, base - size * 0.3))
        img.alpha_composite(glyph, (round(widths[i]), dy))
        if ch == "ı":
            ib = f.getbbox("i", anchor="ls")
            xb = f.getbbox("ı", anchor="ls")
            dot_mid = (ib[1] + xb[1]) / 2           # middle of a real i's dot
            bub_c = (pad + widths[i] + f.getlength(ch) / 2, base + dot_mid - size * 0.07 + dy)
    d = size * 0.34
    b = bubble(d, ring=BRAND, ring_a=255, fill_a=70)
    # The bubble wears a white halo, so the purple ring reads on dark water.
    halo = Image.new("RGBA", b.size, (0, 0, 0, 0))
    ImageDraw.Draw(halo).ellipse([0, 0, b.width - 1, b.height - 1], fill=(255, 255, 255, 235))
    img.alpha_composite(halo, (round(bub_c[0] - d / 2), round(bub_c[1] - d / 2)))
    img.alpha_composite(b, (round(bub_c[0] - d / 2), round(bub_c[1] - d / 2)))
    return img, bub_c


def fish(length, colour, flip=False):
    """A plain little fish: round body, forked tail, an eye."""
    L = round(length)
    H = round(length * 0.62)
    img = Image.new("RGBA", (L, H), (0, 0, 0, 0))
    g = ImageDraw.Draw(img)
    g.ellipse([L * 0.22, H * 0.14, L, H * 0.86], fill=colour)
    g.polygon([(L * 0.30, H * 0.5), (0, H * 0.08), (L * 0.08, H * 0.5), (0, H * 0.92)], fill=colour)
    g.polygon([(L * 0.5, H * 0.2), (L * 0.66, 0), (L * 0.74, H * 0.22)], fill=colour)
    e = L * 0.045
    g.ellipse([L * 0.80 - e, H * 0.42 - e, L * 0.80 + e, H * 0.42 + e], fill=(20, 16, 50, 255))
    g.ellipse([L * 0.80 - e * 0.35, H * 0.42 - e * 0.8, L * 0.80 + e * 0.2, H * 0.42 - e * 0.2],
              fill=(255, 255, 255, 255))
    return img.transpose(Image.FLIP_LEFT_RIGHT) if flip else img


def header_logo():
    """The product page header built around the brand: the icon and the
    wordmark side by side in the art safe area, letters bobbing, a trail of
    bubbles rising off the i, and a few fish in the open water around it.
    Writes Header/header-logo.png and header-logo-guides.png."""
    W, H = 3840, 1646
    sx, sy, sw, sh = 1097, 493, 1646, 661
    cy = sy + sh / 2
    rnd = random.Random(21)
    c = Canvas(W, H, 1, seed=11)
    glow = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    ImageDraw.Draw(glow).ellipse([sx - 200, sy - 160, sx + sw + 200, sy + sh + 200],
                                 fill=(124, 77, 255, 130))
    c.img.alpha_composite(glow.filter(ImageFilter.GaussianBlur(190)))

    # Fish in the open water, outside the safe area, swimming towards the middle.
    for x, y, ln, col, flip in [
            (420, 300, 210, (0, 184, 212, 150), False),
            (700, 1210, 150, (196, 176, 255, 140), False),
            (240, 980, 110, (213, 120, 249, 120), False),
            (3260, 420, 190, (255, 170, 90, 150), True),
            (3020, 1260, 130, (0, 184, 212, 130), True),
            (3540, 900, 100, (196, 176, 255, 120), True)]:
        f = fish(ln, col, flip).rotate(rnd.uniform(-8, 8), resample=Image.BICUBIC, expand=True)
        c._composite(f, round(x - f.width / 2), round(y - f.height / 2))
        # each fish lets out a couple of bubbles ahead of its mouth
        mx = x + (-1 if flip else 1) * ln * 0.55
        for j, r in enumerate((ln * 0.10, ln * 0.07)):
            bb = bubble(r * 2, fill_a=30, ring_a=170)
            c._composite(bb, round(mx + (-1 if flip else 1) * j * ln * 0.12 - r),
                         round(y - ln * 0.3 - j * ln * 0.28 - r))

    # Icon and wordmark, fitted together into the safe area.
    icon_size = 470
    gap = 70
    size = 300
    while True:
        word, _ = wordmark_art(size, wobble=False)
        f = wordmark_font(size)
        word_w = f.getlength("aquarıum")
        if icon_size + gap + word_w <= sw - 120 or size < 120:
            break
        size -= 4
    word, bub_c = wordmark_art(size)
    pad = round(size * 0.5)
    total = icon_size + gap + word_w
    left = sx + (sw - total) / 2
    icon = icon_art(icon_size)
    # The icon tips back a little, with a soft shadow, like it is bobbing.
    tilt = icon.rotate(-7, resample=Image.BICUBIC, expand=True)
    sp = 90                              # room for the blur to spread
    shadow = Image.new("RGBA", (tilt.width + 2 * sp, tilt.height + 2 * sp), (20, 8, 60, 0))
    sa = Image.new("L", shadow.size, 0)
    sa.paste(tilt.getchannel("A").point(lambda v: int(v * 0.55)), (sp, sp))
    shadow.putalpha(sa)
    shadow = shadow.filter(ImageFilter.GaussianBlur(28))
    ix = round(left + icon_size / 2 - tilt.width / 2)
    iy = round(cy - tilt.height / 2)
    c._composite(shadow, ix - sp, iy - sp + 26)
    c._composite(tilt, ix, iy)
    # Wordmark: x-height centred on the icon's middle, with a purple glow.
    asc, _ = f.getmetrics()
    xh = -f.getbbox("x", anchor="ls")[1]
    wx = round(left + icon_size + gap - pad)
    wy = round(cy + xh / 2 - (pad + asc))
    wglow = Image.new("RGBA", word.size, (150, 110, 255, 0))
    wglow.putalpha(word.getchannel("A").point(lambda v: int(v * 0.7)))
    c._composite(wglow.filter(ImageFilter.GaussianBlur(22)), wx, wy + 10)
    c._composite(word, wx, wy)

    # Bubbles rising off the i's bubble, drifting right and up out of the box.
    bx, by = wx + bub_c[0], wy + bub_c[1]
    for j, (ox, oy, d) in enumerate([(40, -120, 46), (95, -205, 34), (70, -290, 26),
                                     (130, -365, 18), (110, -430, 12)]):
        bb = bubble(d * size / 300, fill_a=35)
        c._composite(bb, round(bx + ox * size / 300 - bb.width / 2), round(by + oy * size / 300 - bb.height / 2))
    # And a stream off the top of the icon, like the icon's own.
    tx, ty = ix + tilt.width * 0.78, iy + tilt.height * 0.06
    for ox, oy, d in [(10, -40, 40), (-25, -110, 28), (15, -170, 20), (-5, -225, 14)]:
        bb = bubble(d, fill_a=35)
        c._composite(bb, round(tx + ox - bb.width / 2), round(ty + oy - bb.height / 2))

    out = c.img.convert("RGB")
    dest = os.path.join(OUT, "Header")
    os.makedirs(dest, exist_ok=True)
    out.save(os.path.join(dest, "header-logo.png"))
    guides = out.copy()
    ImageDraw.Draw(guides).rectangle([sx, sy, sx + sw, sy + sh], outline=(255, 214, 10), width=6)
    guides.save(os.path.join(dest, "header-logo-guides.png"))


def search_asset():
    """The search results asset (App Store Connect › Header and Search Results
    › Search Results): 3:2, written at the 3840x2560 maximum. Apple asks for
    the app's purpose at a glance, so this one shows the app itself: the
    closed iPhone Duo, the iPad's Home, the iPhone's player and the Apple
    Watch standing together on one baseline, all inside the centred 2168x1030 safe area (x 836, y 765). The fish
    and bubbles of header_logo() fill the water outside it. Writes
    Search/search.png and search-guides.png."""
    W, H = 3840, 2560
    sx, sy, sw, sh = 836, 765, 2168, 1030
    rnd = random.Random(33)
    c = Canvas(W, H, 1, seed=11)
    glow = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    ImageDraw.Draw(glow).ellipse([sx - 220, sy - 200, sx + sw + 220, sy + sh + 220],
                                 fill=(124, 77, 255, 130))
    c.img.alpha_composite(glow.filter(ImageFilter.GaussianBlur(220)))

    for x, y, ln, col, flip in [
            (380, 420, 260, (0, 184, 212, 150), False),
            (560, 1900, 190, (196, 176, 255, 140), False),
            (260, 1300, 140, (213, 120, 249, 120), False),
            (900, 2330, 150, (255, 170, 90, 140), False),
            (3380, 520, 230, (255, 170, 90, 150), True),
            (3150, 2150, 170, (0, 184, 212, 130), True),
            (3600, 1450, 130, (196, 176, 255, 120), True),
            (2500, 300, 120, (213, 120, 249, 120), True)]:
        f = fish(ln, col, flip).rotate(rnd.uniform(-8, 8), resample=Image.BICUBIC, expand=True)
        c._composite(f, round(x - f.width / 2), round(y - f.height / 2))
        mx = x + (-1 if flip else 1) * ln * 0.55
        for j, r in enumerate((ln * 0.10, ln * 0.07)):
            bb = bubble(r * 2, fill_a=30, ring_a=170)
            c._composite(bb, round(mx + (-1 if flip else 1) * j * ln * 0.12 - r),
                         round(y - ln * 0.3 - j * ln * 0.28 - r))

    # One family on one shelf: every device upright, its bottom on the same
    # baseline, each overlapping the next a little. The iPad in the middle,
    # the closed iPhone Duo on its left, the iPhone (player held upright) on
    # its right, and the Apple Watch in front.
    base = sy + sh - 15
    ipad = framed(capture("ipad-home.png"), 1220, "ipad")
    duo = duo_front("duo-out-home.png", 420)
    phone = framed(capture("iphone-player-portrait.png"), 380, "phone")
    watch = framed(capture("watch-home.png"), 230, "watch")
    lap = 90
    ix = W / 2 - 40
    left_x = ix - ipad.width / 2 + lap - duo.width / 2
    right_x = ix + ipad.width / 2 - lap + phone.width / 2
    c.place(ipad, ix, base - ipad.height)
    c.place(duo, left_x, base - duo.height)
    c.place(phone, right_x, base - phone.height)
    c.place(watch, ix + ipad.width / 2 - lap - watch.width * 0.55, base - watch.height)
    # A stream of bubbles rising off the phone, like the icon's own.
    tx, ty = right_x + phone.width * 0.3, base - phone.height - 60
    for ox, oy, d in [(0, 0, 48), (-30, -85, 34), (12, -160, 24), (-8, -225, 16)]:
        bb = bubble(d, fill_a=35)
        c._composite(bb, round(tx + ox - bb.width / 2), round(ty + oy - bb.height / 2))

    out = c.img.convert("RGB")
    dest = os.path.join(OUT, "Search")
    os.makedirs(dest, exist_ok=True)
    out.save(os.path.join(dest, "search.png"))
    guides = out.copy()
    ImageDraw.Draw(guides).rectangle([sx, sy, sx + sw, sy + sh], outline=(255, 214, 10), width=8)
    guides.save(os.path.join(dest, "search-guides.png"))


SETS = {"iphone": iphone, "ipad": ipad, "watch": watch, "duo": duo, "tv": tv, "header": header,
        "header-logo": header_logo, "search": search_asset}

if __name__ == "__main__":
    for key in sys.argv[1:] or SETS:
        SETS[key]()
