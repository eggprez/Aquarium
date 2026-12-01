"""App Store preview videos: real app footage that springs in and out over
the panorama's sea, with the header's fish and bubbles swimming around it
and the wordmark bouncing in at both ends. On the iPhone Duo the footage
plays on a drawn Duo that unfolds like a book, folds up into laptop mode and
closes again.

    /usr/bin/python3 preview.py clips <set> <folder of raw simctl takes>
    /usr/bin/python3 preview.py [iphone|ipad|duo|tv ...]

`clips` trims the raw `simctl io recordVideo` takes into the short,
constant-frame-rate clips in `captures/video/<set>/` (see README.md for how
the takes were made). Rendering writes `preview.mp4` and `preview-sheet.jpg`
(a frame every second) into the set's folder under `AppStore/App Previews/`:
H.264 High, 30 fps, with a silent stereo AAC track.

Needs Pillow (the macOS /usr/bin/python3 has it) and ffmpeg.
"""

import math
import os
import random
import shutil
import subprocess
import sys
import tempfile

from PIL import Image, ImageChops, ImageDraw, ImageFilter, ImageFont

import music
import panorama as P

FPS = 60                    # master; the App Store file is derived at 30
STORE_FPS = 30
W, H = 886, 1920            # set per render
VIDEO = os.path.join(P.CAPTURES, "video")
PREVIEWS = os.path.normpath(os.path.join(P.HERE, "..", "..", "AppStore", "App Previews"))

# ------------------------------------------------------------------- sets
# Each clip: parts [(take, in, out)], seconds on screen, rotate ("ccw" turns a
# landscape player the take holds on its side), card size in px, corner ratio.
SETS = {
    "iphone": {
        "size": (886, 1920), "out": "iPhone-6.9in",
        "clips": {
            "home":    ([("home.mov", 4.3, 12.6)], 3.7, None, (672, 1460), 0.085),
            "title":   ([("title.mov", 1.2, 1.8), ("title.mov", 2.45, 7.4)], 3.6, None, (672, 1460), 0.085),
            "livetv":  ([("livetv.mov", 6.8, 9.6)], 2.8, None, (672, 1460), 0.085),
            "player":  ([("player.mov", 13.4, 17.8)], 4.4, "ccw", (846, 389), 0.12),
            "library": ([("library.mov", 9.2, 15.6), ("library.mov", 21.2, 23.0)], 3.9, None,
                        (672, 1460), 0.085),
            "music":   ([("music.mov", 3.4, 5.5), ("music.mov", 21.2, 24.6)], 4.2, None,
                        (672, 1460), 0.085),
        },
        "caption": {"cx": 443, "cy": 205, "size": 74},
        "card": {"cy": 1135, "land_cy": 1060},
        "scenes": [
            ("home",    2.25, ["All your media,", "beautifully"],    ("beautifully",), 1),
            ("title",   5.85, ["Rich details", "for every title"],   ("Rich",), -1),
            ("livetv",  9.35, ["Live TV with", "a full guide"],      ("Live", "TV"), 1),
            ("player", 12.05, ["A player that", "loves your films"], ("loves",), -1),
            ("library", 16.35, ["Browse it all,", "download for later"], ("download",), 1),
            ("music",  20.15, ["And all your", "music, too"],        ("music,",), -1),
        ],
        "brand": {"cy": 820, "icon": 300, "letters": 150, "tag_gap": 330, "tag_size": 74},
        "intro": (0.0, 2.45, ["Jellyfin, beautifully."]),
        "outro": (24.25, ["Your Jellyfin,", "everywhere."]),
        "end": 27.6,
        "school_y": 1450,
    },
    "ipad": {
        "size": (1600, 1200), "out": "iPad-13in",
        "clips": {
            "home":    ([("home.mov", 1.5, 8.2)], 3.7, None, (1240, 930), 0.035),
            "title":   ([("title.mov", 1.0, 5.8), ("livetv.mov", 0.0, 1.7)], 3.6, None, (1240, 930), 0.035),
            "livetv":  ([("livetv.mov", 3.0, 7.9)], 2.8, None, (1240, 930), 0.035),
            "player":  ([("livetv.mov", 26.5, 30.2)], 4.4, None, (1240, 930), 0.035),
            # Browse Home on the demo server, then download on the QA server,
            # which (unlike the demo) allows downloads: Big Buck Bunny's size
            # menu, Original quality picked, the bar filling, done.
            "library": ([("download.mov", 0.3, 1.4, 1.5), ("download.mov", 9.0, 10.4, 1.5),
                         ("dlqa2.mov", 12.8, 15.4, 1.7), ("dlqa2.mov", 15.4, 17.4, 2.0),
                         ("dlqa2.mov", 50.0, 53.0, 3.0), ("dl-done.png", 0.0, 0.6, 1.0)],
                        5.8, None, (1240, 930), 0.035),
            "music":   ([("music.mov", 3.3, 7.5), ("music.mov", 15.0, 19.5)], 4.2, None, (1240, 930), 0.035),
        },
        "caption": {"cx": 800, "cy": 118, "size": 66, "one_line": True},
        "card": {"cy": 700, "land_cy": 700},
        "scenes": [
            ("home",    2.25, ["All your media, beautifully"],       ("beautifully",), 1),
            ("title",   5.85, ["Rich details for every title"],      ("Rich",), -1),
            ("livetv",  9.35, ["Live TV with a full guide"],         ("Live", "TV"), 1),
            ("player", 12.05, ["A player that loves your films"],    ("loves",), -1),
            ("library", 16.35, ["Browse it all, download for later"], ("download",), 1),
            ("music",  22.05, ["And all your music, too"],           ("music,",), -1),
        ],
        "brand": {"cy": 470, "icon": 260, "letters": 140, "tag_gap": 300, "tag_size": 66},
        "intro": (0.0, 2.45, ["Jellyfin, beautifully."]),
        "outro": (26.15, ["Your Jellyfin, everywhere."]),
        "end": 29.5,
        "school_y": 1000,
    },
    "tv": {
        # Apple TV takes 1920x1080 previews. Five scenes, no Music or
        # Downloads: tvOS has neither tab.
        "size": (1920, 1080), "out": "AppleTV",
        "clips": {
            # Home's hero slides from Night of the Living Dead to Sahara, then
            # focus drops into Continue Watching.
            "home":    ([("home.mov", 2.5, 6.2), ("home.mov", 16.3, 17.9)], 3.7, None, (1280, 720), 0.03),
            "title":   ([("title.mov", 3.0, 7.9)], 3.6, None, (1280, 720), 0.03),
            "livetv":  ([("livetv.mov", 2.0, 6.0)], 2.8, None, (1280, 720), 0.03),
            # Caminandes: Llamigos, the demo's 1080p 7.4 Mbps title, so the
            # Quality tab lists every step (Auto, Original, 1080p 16 and 10,
            # 720p 5, 480p 2.5 Mbps): playing with the controls up, then the tab.
            "player":  ([("player.mov", 22.8, 25.8, 1.5), ("player.mov", 26.2, 32.5, 2.4)], 4.8, None,
                        (1280, 720), 0.03),
            "library": ([("library.mov", 2.6, 6.5)], 3.9, None, (1280, 720), 0.03),
        },
        "caption": {"cx": 960, "cy": 132, "size": 66, "one_line": True},
        "card": {"cy": 655, "land_cy": 655},
        "scenes": [
            ("home",    2.25, ["All your media, beautifully"],    ("beautifully",), 1),
            ("title",   5.85, ["Rich details for every title"],   ("Rich",), -1),
            ("livetv",  9.35, ["Live TV with a full guide"],      ("Live", "TV"), 1),
            ("player", 12.05, ["A player that loves your films"], ("loves",), -1),
            ("library", 16.75, ["Your whole library, a click away"], ("whole",), 1),
        ],
        "brand": {"cy": 420, "icon": 240, "letters": 130, "tag_gap": 275, "tag_size": 64},
        "intro": (0.0, 2.45, ["Jellyfin, beautifully."]),
        "outro": (20.55, ["Your Jellyfin, on the big screen."]),
        "end": 23.9,
        "school_y": 900,
    },
    "duo": {
        "size": (1920, 886), "out": "iPhoneDuo",
        "clips": {
            # The front screen is portrait 1398x2034, the inside 2853x2007, and
            # the laptop pose is the inside screen turned upright, 2007x2853.
            "front":   ([("front.mov", 9.6, 14.5)], 3.6, None, (430, 626), 0.0),
            "inner":   ([("inner.mov", 0.0, 3.0), ("inner.mov", 11.7, 13.5)], 3.4, None, (960, 675), 0.0),
            "player":  ([("player.mov", 15.0, 21.0)], 3.6, None, (960, 675), 0.0),
            "laptop":  ([("laptop.mov", 23.5, 27.2)], 4.6, "ccw", (675, 960), 0.0),
            "music":   ([("front.mov", 20.5, 22.5), ("front.mov", 34.1, 38.5)], 3.4, None, (430, 626), 0.0),
        },
        "caption": {"cx": 470, "cy": 443, "size": 66},
        "brand": {"cy": 290, "icon": 200, "letters": 112, "tag_gap": 275, "tag_size": 62},
        "intro": (0.0, 2.4, ["Jellyfin, beautifully."]),
        "outro": (24.6, ["Your Jellyfin, everywhere."]),
        "end": 27.8,
        "school_y": 700,
    },
}
CFG = SETS["iphone"]


def make_clips(name, takes):
    """Trim, speed up and rotate the raw takes into captures/video/<set>/*.mp4."""
    out_dir = os.path.join(VIDEO, name)
    os.makedirs(out_dir, exist_ok=True)
    for clip, (parts, secs, rot, size, _) in SETS[name]["clips"].items():
        # A part may carry its own speed as a fourth value; the others share
        # whatever time is left of `secs`.
        fixed = sum((p[2] - p[1]) / p[3] for p in parts if len(p) > 3)
        free = sum(p[2] - p[1] for p in parts if len(p) == 3)
        speed = free / max(0.01, secs - fixed) if free else 1.0
        total = sum(p[2] - p[1] for p in parts)
        takes_used = sorted({p[0] for p in parts})
        inputs = []
        for t in takes_used:
            if t.endswith(".png"):
                # A still (a screenshot of a page that had finished loading
                # after the take ended), held for as long as its parts need.
                hold = max(p[2] for p in parts if p[0] == t) + 0.5
                inputs += ["-loop", "1", "-framerate", str(FPS), "-t", f"{hold}", "-i", os.path.join(takes, t)]
            else:
                inputs += ["-i", os.path.join(takes, t)]
        chains, labels = [], []
        for i, part in enumerate(parts):
            t, a, b = part[:3]
            sp = part[3] if len(part) > 3 else speed
            # simctl only writes a frame when the screen changes, so fill the
            # still stretches in before trimming.
            f = f"[{takes_used.index(t)}:v]fps={FPS},trim={a}:{b},setpts=(PTS-STARTPTS)/{sp:.4f}"
            if rot == "ccw":
                f += ",transpose=2"
            # Every part to the clip's own aspect, so parts from different
            # takes concat cleanly.
            f += f",scale={size[0] * 2}:{size[1] * 2}:flags=lanczos,setsar=1"
            chains.append(f + f"[p{i}]")
            labels.append(f"[p{i}]")
        graph = ";".join(chains) + ";" + "".join(labels) + \
            f"concat=n={len(parts)}:v=1:a=0,fps={FPS}[v]"
        out = os.path.join(out_dir, clip + ".mp4")
        subprocess.run(["ffmpeg", "-v", "error", "-y", *inputs, "-filter_complex", graph,
                        "-map", "[v]", "-c:v", "libx264", "-crf", "16", "-preset", "slow",
                        "-pix_fmt", "yuv420p", "-an", out], check=True)
        print("clip", name, clip, f"{total:.1f}s -> {secs}s")


class Clip:
    """A clip's frames, decoded once to JPEGs and read on demand. With a
    corner ratio the frames come back as rounded cards with a glass edge;
    with 0 they come back square (the Duo draws its own device)."""

    def __init__(self, set_name, name, tmp):
        parts, secs, rot, size, radius = CFG["clips"][name]
        self.size, self.land = size, size[0] > size[1] and set_name == "iphone"
        self.radius = round(min(size) * radius)
        self.dir = os.path.join(tmp, name)
        os.makedirs(self.dir)
        subprocess.run(["ffmpeg", "-v", "error", "-i", os.path.join(VIDEO, set_name, name + ".mp4"),
                        "-vf", f"scale={size[0]}:{size[1]}:flags=lanczos",
                        "-q:v", "2", os.path.join(self.dir, "%04d.jpg")], check=True)
        self.n = len(os.listdir(self.dir))
        self.mask = P.rounded_mask(size, self.radius) if self.radius else None
        self.cache = {}

    def frame(self, t):
        i = min(self.n, max(1, int(t * FPS) + 1))
        if i not in self.cache:
            if len(self.cache) > 4:
                self.cache.clear()
            im = Image.open(os.path.join(self.dir, f"{i:04d}.jpg")).convert("RGBA")
            if self.mask:
                card = Image.new("RGBA", self.size, (0, 0, 0, 0))
                card.paste(im, (0, 0), self.mask)
                ImageDraw.Draw(card).rounded_rectangle(
                    [1, 1, self.size[0] - 2, self.size[1] - 2], radius=self.radius,
                    outline=(255, 255, 255, 70), width=3)
                im = card
            self.cache[i] = im
        return self.cache[i]

    def last(self):
        return self.frame(self.n / FPS)


def paste_f(img, im, x, y):
    """alpha_composite at a fractional position: the fraction is taken up
    by resampling, so slow drifts glide instead of stepping a pixel at a
    time."""
    ix, iy = math.floor(x), math.floor(y)
    fx, fy = x - ix, y - iy
    if fx > 0.02 or fy > 0.02:
        im = im.transform((im.width + 1, im.height + 1), Image.AFFINE, (1, 0, -fx, 0, 1, -fy), Image.BILINEAR)
    img.alpha_composite(im, (ix, iy))


# ------------------------------------------------------------------ motion

def clamp(x, a=0.0, b=1.0):
    return max(a, min(b, x))


def spring(t, freq=2.2, damp=6.0):
    """0 -> 1 with a bouncy overshoot."""
    if t <= 0:
        return 0.0
    return 1 - math.exp(-damp * t) * math.cos(2 * math.pi * freq * t)


def ease_in(t):
    t = clamp(t)
    return t * t * t


def ease_io(t):
    t = clamp(t)
    return t * t * (3 - 2 * t)


def lerp(a, b, t):
    return a + (b - a) * t


def swing(u, dur):
    """A hinge move: eased over `dur`, then a little settling bounce
    (returned separately, for a squash)."""
    p = ease_io(u / dur)
    bounce = 0.05 * math.exp(-6 * (u - dur)) * math.sin(16 * (u - dur)) if u > dur else 0.0
    return p, bounce


# ------------------------------------------------------------------- fish

def fish(length, colour, flip=False, wag=0.0):
    """panorama.fish with a tail that wags (wag -1..1)."""
    L = round(length)
    Hh = round(length * 0.62)
    img = Image.new("RGBA", (L, Hh), (0, 0, 0, 0))
    g = ImageDraw.Draw(img)
    g.ellipse([L * 0.22, Hh * 0.14, L, Hh * 0.86], fill=colour)
    s = wag * Hh * 0.16
    g.polygon([(L * 0.30, Hh * 0.5), (0, Hh * 0.08 + s), (L * 0.08, Hh * 0.5 + s * 0.6),
               (0, Hh * 0.92 + s)], fill=colour)
    g.polygon([(L * 0.5, Hh * 0.2), (L * 0.66, 0), (L * 0.74, Hh * 0.22)], fill=colour)
    e = L * 0.045
    g.ellipse([L * 0.80 - e, Hh * 0.42 - e, L * 0.80 + e, Hh * 0.42 + e], fill=(20, 16, 50, 255))
    g.ellipse([L * 0.80 - e * 0.35, Hh * 0.42 - e * 0.8, L * 0.80 + e * 0.2, Hh * 0.42 - e * 0.2],
              fill=(255, 255, 255, 255))
    return img.transpose(Image.FLIP_LEFT_RIGHT) if flip else img


FISH_COLOURS = [(0, 184, 212), (196, 176, 255), (213, 120, 249), (255, 170, 90), (120, 220, 190)]


class Swimmer:
    """One fish crossing the frame on a wavy path, tail wagging."""

    def __init__(self, rnd, t0, y=None, length=None, school=False):
        self.t0 = t0
        self.dir = rnd.choice([1, -1])
        k = min(W, H) / 886
        self.length = (length or rnd.uniform(70, 150)) * k
        self.speed = rnd.uniform(220, 360) * (1.4 if school else 1.0) * max(1, W / 1200)
        self.y = y if y is not None else rnd.uniform(H * 0.06, H * 0.94)
        self.amp = rnd.uniform(14, 40) * k
        self.wob = rnd.uniform(0.6, 1.2)
        self.phase = rnd.uniform(0, 6.28)
        self.col = rnd.choice(FISH_COLOURS) + (rnd.randint(150, 220),)
        self.frames = [fish(self.length, self.col, flip=self.dir < 0, wag=math.sin(i / 8 * 2 * math.pi))
                       for i in range(8)]

    def draw(self, img, t):
        u = t - self.t0
        if u < 0:
            return
        x = -self.length - 20 + u * self.speed if self.dir > 0 else W + 20 - u * self.speed
        if x < -self.length - 40 or x > W + 40:
            return
        y = self.y + self.amp * math.sin(u * self.wob * 2 + self.phase)
        tilt = math.degrees(math.atan(self.amp * self.wob * 2 * math.cos(u * self.wob * 2 + self.phase)
                                      / self.speed)) * -self.dir
        f = self.frames[int(u * 10) % 8].rotate(tilt, resample=Image.BICUBIC, expand=True)
        paste_f(img, f, x, y - f.height / 2)


# ----------------------------------------------------------------- bubbles

class Bubbles:
    """Ambient bubbles rising all the time, plus bursts at the changeovers."""

    def __init__(self, rnd):
        self.rnd = rnd
        self.sprites = {}
        k = min(W, H) / 886
        n = int(34 * W * H / (886 * 1920))
        self.ambient = [(rnd.uniform(0, W), rnd.uniform(0, H + 400), rnd.choice([10, 14, 18, 24, 32]) * k,
                         rnd.uniform(50, 120), rnd.uniform(0, 6.28)) for _ in range(max(24, n))]
        self.bursts = []
        self.burst_times = []       # for the soundtrack's bloops
        self.k = k

    def sprite(self, d):
        d = max(6, int(d))
        if d not in self.sprites:
            self.sprites[d] = P.bubble(d)
        return self.sprites[d]

    def burst(self, t0, cx, cy, n=26, spread=1.0):
        rnd = self.rnd
        self.burst_times.append(t0)
        for _ in range(n):
            a = rnd.uniform(0, 2 * math.pi)
            v = rnd.uniform(250, 900) * spread * max(self.k, 0.8)
            self.bursts.append((t0 + rnd.uniform(0, 0.12), cx, cy, math.cos(a) * v, math.sin(a) * v - 200,
                                rnd.choice([14, 20, 28, 38, 52]) * max(self.k, 0.8), rnd.uniform(0.7, 1.3)))

    def draw(self, img, t, layer):
        if layer == "back":
            for x, y, d, v, ph in self.ambient:
                yy = (y - t * v) % (H + 400) - 200
                xx = x + 12 * math.sin(t * 1.6 + ph)
                s = self.sprite(d)
                paste_f(img, s, xx - d / 2, yy - d / 2)
            return
        for t0, cx, cy, vx, vy, d, life in self.bursts:
            u = t - t0
            if u < 0 or u > life:
                continue
            k = 1 - math.exp(-3 * u)
            x = cx + vx * k / 3 + 10 * math.sin(u * 9)
            y = cy + vy * k / 3 - 260 * u * u
            grow = clamp(u / 0.12)
            fade = 1 - clamp((u - life * 0.7) / (life * 0.3))
            dd = d * (0.4 + 0.6 * grow) * (1 + 0.35 * clamp((u - life * 0.85) / 0.15))
            s = self.sprite(dd)
            if fade < 1:
                s = s.copy()
                s.putalpha(s.getchannel("A").point(lambda a: int(a * fade)))
            paste_f(img, s, x - s.width / 2, y - s.height / 2)


# ----------------------------------------------------------------- captions

def rounded_font(size):
    f = ImageFont.truetype(P.ROUNDED, size)
    f.set_variation_by_name("Heavy")
    return f


class Caption:
    """Words that pop in one after another on springs; highlighted words in
    the wordmark's lavender."""

    def __init__(self, lines, hot=(), cx=None, cy=None, size=None, white=None):
        c = CFG["caption"]
        cx = c["cx"] if cx is None else cx
        cy = c["cy"] if cy is None else cy
        size = size or c["size"]
        f = rounded_font(size)
        self.words = []          # (image, cx, cy, index)
        lh = size * 1.16
        top = cy - lh * (len(lines) - 1) / 2
        k = 0
        for li, line in enumerate(lines):
            ws = line.split(" ")
            gap = f.getlength(" ")
            widths = [f.getlength(w) for w in ws]
            x = cx - (sum(widths) + gap * (len(ws) - 1)) / 2
            for w, wd in zip(ws, widths):
                pad = round(size * 0.4)
                im = Image.new("RGBA", (round(wd) + 2 * pad, size + 2 * pad), (0, 0, 0, 0))
                lavender = w.strip(",.!") in hot or (white is not None and li >= white)
                col = P.ACCENT if lavender else P.WHITE
                sh = Image.new("RGBA", im.size, (0, 0, 0, 0))
                ImageDraw.Draw(sh).text((pad, pad + size * 0.82), w, font=f, fill=(20, 8, 60, 150), anchor="ls")
                im.alpha_composite(sh.filter(ImageFilter.GaussianBlur(size / 10)), (0, round(size / 14)))
                ImageDraw.Draw(im).text((pad, pad + size * 0.82), w, font=f, fill=col, anchor="ls")
                self.words.append((im, x + wd / 2, top + li * lh, k))
                x += wd + gap
                k += 1

    def draw(self, img, u, dur):
        out = clamp((u - (dur - 0.28)) / 0.28)
        for im, cx, cy, k in self.words:
            # Overshoot kept small so neighbouring words never collide.
            s = min(1.06, spring(u - k * 0.07, freq=1.9, damp=8.0))
            s *= 1 - ease_in(out)
            if s <= 0.02:
                continue
            w, h = max(1, round(im.width * s)), max(1, round(im.height * s))
            wi = im.resize((w, h), Image.BILINEAR)
            rot = 7 * math.exp(-5 * max(0, u - k * 0.07)) * math.sin(14 * (u - k * 0.07))
            if abs(rot) > 0.3:
                wi = wi.rotate(rot, resample=Image.BICUBIC, expand=True)
            bob = 4 * math.sin(u * 3 + k)
            paste_f(img, wi, cx - wi.width / 2, cy - wi.height / 2 + bob)


# -------------------------------------------------------------- brand

def letters(size):
    """The wordmark's letters one by one, with the bubble for the i's dot."""
    f = P.wordmark_font(size)
    text = "aquarıum"
    pad = round(size * 0.27)
    widths = [f.getlength(text[:i]) for i in range(len(text) + 1)]
    out = []
    asc, desc = f.getmetrics()
    for i, ch in enumerate(text):
        gw = round(f.getlength(ch)) + 2 * pad
        im = Image.new("RGBA", (gw, asc + desc + 2 * pad), (0, 0, 0, 0))
        ImageDraw.Draw(im).text((pad, pad + asc), ch, font=f, fill=P.WHITE, anchor="ls")
        out.append((im, widths[i] + f.getlength(ch) / 2, ch))
    ib = f.getbbox("i", anchor="ls")
    xb = f.getbbox("ı", anchor="ls")
    dot_y = (ib[1] + xb[1]) / 2 - size * 0.07          # from the baseline
    d = size * 0.34
    b = P.bubble(d, ring=P.BRAND, ring_a=255, fill_a=70)
    halo = Image.new("RGBA", b.size, (0, 0, 0, 0))
    ImageDraw.Draw(halo).ellipse([0, 0, b.width - 1, b.height - 1], fill=(255, 255, 255, 235))
    halo.alpha_composite(b)
    return out, widths[-1], asc, pad, dot_y, halo


class Brand:
    """Icon pops in, the letters drop in and bounce, the bubble lands on the
    i last, and a tagline springs up underneath."""

    def __init__(self, tagline):
        b = CFG["brand"]
        self.cx, self.cy = W / 2, b["cy"]
        self.isz = b["icon"]
        self.icon = P.icon_art(self.isz)
        g = round(self.isz * 2.3)
        self.glow = Image.new("RGBA", (g, g), (0, 0, 0, 0))
        ImageDraw.Draw(self.glow).ellipse([g * 0.15, g * 0.15, g * 0.85, g * 0.85], fill=(124, 77, 255, 150))
        self.glow = self.glow.filter(ImageFilter.GaussianBlur(g * 0.13))
        self.lsz = b["letters"]
        self.letters, self.total, self.asc, self.pad, self.dot_y, self.dot = letters(self.lsz)
        self.tag = Caption(tagline, hot=("Jellyfin,", "Jellyfin"), cx=W / 2,
                           cy=self.cy + b["tag_gap"], size=b["tag_size"])

    def draw(self, img, u, dur):
        out = ease_in(clamp((u - (dur - 0.32)) / 0.32))
        cx = self.cx
        icy = self.cy - self.isz * 0.57
        s = spring(u, freq=1.8, damp=5) * (1 - out)
        if s > 0.02:
            g = self.glow.resize((max(1, round(self.glow.width * s)),) * 2)
            paste_f(img, g, cx - g.width / 2, icy - g.height / 2)
            ic = self.icon.resize((max(1, round(self.isz * s)),) * 2, Image.BICUBIC)
            ic = ic.rotate(10 * math.exp(-4 * u) * math.sin(12 * u), resample=Image.BICUBIC, expand=True)
            bob = self.isz / 30 * math.sin(u * 2.4)
            paste_f(img, ic, cx - ic.width / 2, icy - ic.height / 2 + bob)
        base = self.cy + self.lsz
        left = cx - self.total / 2
        for i, (im, mid, ch) in enumerate(self.letters):
            t = u - 0.25 - i * 0.06
            if t <= 0:
                continue
            drop = 1 - spring(t, freq=2.4, damp=6.5)
            y = base - self.asc - self.pad - drop * H * 0.4 + self.lsz / 12 * math.sin(u * 3 + i * 1.15) * (1 - out)
            squash = 1 + 0.18 * math.exp(-7 * t) * math.sin(2 * math.pi * 2.4 * t)
            hh = round(im.height / squash)
            li = im.resize((max(1, round(im.width * squash)), max(1, hh)), Image.BILINEAR)
            li = li.rotate(6 * math.sin(u * 2 + i * 1.7) * (1 - out), resample=Image.BICUBIC, expand=True)
            sc = 1 - out
            if sc < 1:
                li = li.resize((max(1, round(li.width * sc)), max(1, round(li.height * sc))))
            paste_f(img, li, left + mid - li.width / 2, y + im.height - hh + (im.height - li.height) / 2)
            if ch == "ı":
                tb = u - 0.25 - len(self.letters) * 0.06 - 0.1
                if tb > 0:
                    bs = spring(tb, freq=2.6, damp=5) * (1 - out)
                    d = max(1, round(self.dot.width * bs))
                    di = self.dot.resize((d, d), Image.BICUBIC)
                    by = base + self.dot_y - (1 - min(1, tb * 4)) * self.lsz * 0.5
                    paste_f(img, di, left + mid - d / 2, by - d / 2)
        if u > 0.9:
            self.tag.draw(img, u - 0.9, dur - 0.9)


# ------------------------------------------------------------- card scenes

def draw_card(img, clip, u, dur, side, cy):
    """The footage card: springs in from one side with a tilt, settles with
    a little bob, and flicks out the other way. A landscape card on the
    iPhone arrives on its side and swings level, like turning the phone."""
    t_out = clamp((u - (dur - 0.36)) / 0.36)
    s_in = spring(u, freq=1.7, damp=5.2)
    x_off = (1 - s_in) * side * W * 1.05 - ease_in(t_out) * side * W * 1.15
    rot = (1 - s_in) * side * -14 + ease_in(t_out) * side * 12
    scale = 0.9 + 0.1 * s_in - 0.08 * ease_in(t_out)
    bob = 6 * math.sin(u * 2.2)
    frame = clip.frame(u)
    if clip.land:
        turn = spring(u - 0.35, freq=1.6, damp=5.5)
        rot += 90 * (1 - turn) * -side
        scale *= 0.78 + 0.22 * turn
    w, h = frame.size
    sw, sh = max(1, round(w * scale)), max(1, round(h * scale))
    card = frame.resize((sw, sh), Image.BILINEAR) if (sw, sh) != (w, h) else frame
    if abs(rot) > 0.05:
        card = card.rotate(rot, resample=Image.BICUBIC, expand=True)
    place(img, card, W / 2 + x_off, cy + bob)


def place(img, thing, cx, cy, shadow=True):
    """Draw `thing` centred on (cx, cy) with a soft shadow under it."""
    if shadow:
        a = thing.getchannel("A").resize((max(1, thing.width // 4), max(1, thing.height // 4)))
        sh = Image.new("RGBA", a.size, (10, 4, 40, 0))
        sh.putalpha(a.point(lambda v: int(v * 0.6)))
        pad = 12
        big = Image.new("RGBA", (a.width + 2 * pad, a.height + 2 * pad), (0, 0, 0, 0))
        big.alpha_composite(sh, (pad, pad))
        big = big.filter(ImageFilter.GaussianBlur(7)).resize((thing.width + 8 * pad, thing.height + 8 * pad))
        paste_f(img, big, cx - big.width / 2, cy - big.height / 2 + thing.height * 0.03)
    paste_f(img, thing, cx - thing.width / 2, cy - thing.height / 2)


# -------------------------------------------------------------- the Duo

def duo_book(inner, front, theta, yaw=0.0, pitch=0.0):
    """The Duo as a book: the inside screen's right half lies facing us and
    the left half swings about the vertical hinge, the way the hardware
    opens (closed, the front screen is on the left half's back with the
    hinge down its left edge). theta is the fold, 0 open flat to 180
    closed; past 90 the moving half shows the front screen. The device
    stays centred as it opens."""
    dev = P.framed(inner, inner.width, "duo")
    Wd, Hd = dev.size
    hw = Wd / 2
    L = dev.crop((0, 0, round(hw), Hd))
    R = dev.crop((round(hw), 0, Wd, Hd))
    th = math.radians(theta)
    closed = clamp(theta / 180)
    shift = -hw / 2 * closed
    a, b = math.radians(yaw), math.radians(pitch)
    dist = 3.4 * Hd

    def project(x, y, z):
        x += shift
        x, z = x * math.cos(a) + z * math.sin(a), -x * math.sin(a) + z * math.cos(a)
        y, z = y * math.cos(b) - z * math.sin(b), y * math.sin(b) + z * math.cos(b)
        s = dist / (dist - z)
        return x * s, -y * s

    top, bot = Hd / 2, -Hd / 2
    fx, fz = -hw * math.cos(th), hw * math.sin(th) + 2         # far edge of the moving half
    fixed_q = [project(0, top, 0), project(hw, top, 0), project(hw, bot, 0), project(0, bot, 0)]
    if theta < 90:
        pane, pq = L, [project(fx, top, fz), project(0, top, 0), project(0, bot, 0), project(fx, bot, fz)]
    else:
        f = P.framed(front, front.width, "ipad")
        pane, pq = f, [project(0, top, 0), project(fx, top, fz), project(fx, bot, fz), project(0, bot, 0)]
    shade = 0.35 * math.sin(th)
    pts = fixed_q + pq
    x0, y0 = min(p[0] for p in pts), min(p[1] for p in pts)
    size = (math.ceil(max(p[0] for p in pts) - x0) + 2, math.ceil(max(p[1] for p in pts) - y0) + 2)
    sh = lambda q: [(x - x0, y - y0) for x, y in q]
    if theta > 90:
        # Folded, the inside half sits behind the cover. Its corners at the
        # fold are square (it was cut from the open screen), so round them
        # like the cover's or they poke out past its curve.
        rad = round(min(R.size) * 0.09)
        m = P.rounded_mask((R.width + 2 * rad, R.height), rad).crop((0, 0, R.width, R.height))
        R = R.copy()
        R.putalpha(ImageChops.multiply(R.getchannel("A"), m))
    out = P.perspective(R, sh(fixed_q), size)
    if theta > 92:
        # The inside goes dark as it closes.
        dim = Image.new("RGBA", size, (0, 0, 0, 0))
        dim.putalpha(out.getchannel("A").point(lambda v: int(v * clamp((theta - 92) / 60) * 0.9)))
        out.alpha_composite(dim)
    p = P.perspective(pane, sh(pq), size)
    if shade > 0.01:
        d = Image.new("RGBA", size, (0, 0, 0, 0))
        d.putalpha(p.getchannel("A").point(lambda v: int(v * shade)))
        p.alpha_composite(d)
    out.alpha_composite(p)
    return out


def duo_laptop(screen, yaw, pitch, lean):
    """panorama.duo_laptop at the screen's own width."""
    return P.duo_laptop(screen, screen.width, yaw=yaw, pitch=pitch, lean=lean)


def render_duo(img, t, clips, captions, bubbles_bursts):
    """The Duo's whole performance, by time."""
    cx, cy = 1350, 455
    tl = DUO_TIMELINE
    front, inner, player, laptop, music = (clips[k] for k in ("front", "inner", "player", "laptop", "music"))

    def enter(u):
        return (1 - spring(u, freq=1.6, damp=5)) * 700

    if tl["front"] <= t < tl["unfold"]:
        u = t - tl["front"]
        dev = duo_book(inner.frame(0), front.frame(u), 180, yaw=-6 * math.sin(u * 1.3), pitch=0)
        dev = dev.rotate((1 - spring(u, 1.6, 5)) * 12, resample=Image.BICUBIC, expand=True)
        place(img, dev, cx, cy + enter(u) + 6 * math.sin(u * 2.2))
    elif tl["unfold"] <= t < tl["open"]:
        u = t - tl["unfold"]
        p, b = swing(u, 0.85)
        th = 180 * (1 - p)
        dev = duo_book(inner.frame(0), front.last(), th, yaw=12 * math.sin(math.radians(th)),
                       pitch=4 * math.sin(math.radians(th)))
        if b:
            dev = dev.resize((round(dev.width * (1 + b)), round(dev.height * (1 - b))), Image.BILINEAR)
        place(img, dev, cx, cy + 6 * math.sin(t * 2.2))
    elif tl["open"] <= t < tl["player"]:
        u = t - tl["open"]
        dev = duo_book(inner.frame(u), front.last(), 0)
        place(img, dev, cx, cy + 6 * math.sin(t * 2.2))
    elif tl["player"] <= t < tl["turn"]:
        u = t - tl["player"]
        # The film card swaps in with a squash.
        sq = 1 + 0.05 * math.exp(-6 * u) * math.sin(14 * u)
        dev = duo_book(player.frame(u), front.last(), 0)
        dev = dev.resize((round(dev.width * sq), round(dev.height / sq)), Image.BILINEAR)
        place(img, dev, cx, cy + 6 * math.sin(t * 2.2))
    elif tl["turn"] <= t < tl["laptop"]:
        # Turn the open Duo upright, shrinking a little, as the inside screen
        # becomes the laptop layout.
        u = (t - tl["turn"]) / (tl["laptop"] - tl["turn"])
        k = spring(u * 1.4, freq=1.2, damp=5.5)
        flat = P.framed(player.last(), player.size[0], "duo")
        up = P.framed(laptop.frame(0), laptop.size[0], "ipad")
        mix = clamp((u - 0.3) / 0.4)
        a = 90 * k
        s = lerp(1, 0.8, k)
        A = flat.rotate(a, resample=Image.BICUBIC, expand=True)
        B = up.rotate(a - 90, resample=Image.BICUBIC, expand=True)
        A = A.resize((round(A.width * s), round(A.height * s)), Image.BILINEAR)
        B = B.resize((round(B.width * s), round(B.height * s)), Image.BILINEAR)
        if mix < 1:
            place(img, A, cx, cy + 6 * math.sin(t * 2.2))
        if mix > 0:
            Bm = B.copy()
            Bm.putalpha(B.getchannel("A").point(lambda v: int(v * mix)))
            paste_f(img, Bm, cx - B.width / 2, cy + 6 * math.sin(t * 2.2) - B.height / 2)
    elif tl["laptop"] <= t < tl["unlaptop"]:
        u = t - tl["laptop"]
        k = spring(u, freq=1.0, damp=3.6)
        scr = laptop.frame(u).resize((round(laptop.size[0] * 0.8), round(laptop.size[1] * 0.8)), Image.BILINEAR)
        dev = duo_laptop(scr, yaw=lerp(0, 28, k), pitch=lerp(90, 30, k), lean=lerp(90, 12, k))
        place(img, dev, cx, cy + lerp(0, 40, k) + 6 * math.sin(t * 2.2))
    elif tl["unlaptop"] <= t < tl["unturn"]:
        u = (t - tl["unlaptop"]) / (tl["unturn"] - tl["unlaptop"])
        k = 1 - ease_io(u * 1.15)
        scr = laptop.last().resize((round(laptop.size[0] * 0.8), round(laptop.size[1] * 0.8)), Image.BILINEAR)
        dev = duo_laptop(scr, yaw=lerp(0, 28, k), pitch=lerp(90, 30, k), lean=lerp(90, 12, k))
        place(img, dev, cx, cy + lerp(0, 40, k) + 6 * math.sin(t * 2.2))
    elif tl["unturn"] <= t < tl["close"]:
        u = (t - tl["unturn"]) / (tl["close"] - tl["unturn"])
        k = 1 - ease_io(u)
        up = P.framed(laptop.last(), laptop.size[0], "ipad")
        flat = P.framed(inner.frame(0), inner.size[0], "duo")
        a = 90 * k
        s = lerp(1, 0.8, k)
        mix = clamp((u - 0.3) / 0.4)
        B = up.rotate(a - 90, resample=Image.BICUBIC, expand=True)
        A = flat.rotate(a, resample=Image.BICUBIC, expand=True)
        A = A.resize((round(A.width * s), round(A.height * s)), Image.BILINEAR)
        B = B.resize((round(B.width * s), round(B.height * s)), Image.BILINEAR)
        place(img, B if mix < 0.5 else A, cx, cy + 6 * math.sin(t * 2.2))
    elif tl["close"] <= t < tl["music"]:
        u = t - tl["close"]
        p, b = swing(u, 0.75)
        th = 180 * p
        dev = duo_book(inner.frame(0), music.frame(0), th, yaw=12 * math.sin(math.radians(th)),
                       pitch=4 * math.sin(math.radians(th)))
        if b:
            dev = dev.resize((round(dev.width * (1 - b)), round(dev.height * (1 + b))), Image.BILINEAR)
        place(img, dev, cx, cy + 6 * math.sin(t * 2.2))
    elif tl["music"] <= t < tl["exit"]:
        u = t - tl["music"]
        out = ease_in(clamp((u - (tl["exit"] - tl["music"] - 0.4)) / 0.4))
        dev = duo_book(inner.frame(0), music.frame(u), 180, yaw=-6 * math.sin(u * 1.3))
        if out > 0:
            dev = dev.rotate(out * 20, resample=Image.BICUBIC, expand=True)
        place(img, dev, cx + out * 900, cy + 6 * math.sin(t * 2.2) - out * 200)

    for name, start, end in DUO_CAPTIONS:
        if start <= t < end:
            captions[name].draw(img, t - start, end - start)


DUO_TIMELINE = {
    "front": 2.2, "unfold": 5.8, "open": 7.0, "player": 10.4, "turn": 14.0, "laptop": 14.9,
    "unlaptop": 19.6, "unturn": 20.4, "close": 20.9, "music": 21.9, "exit": 24.8,
}
# The Duo screenshot cards' lines (panorama.duo), white lines first and the
# rest in lavender as on the cards.
DUO_CAPTION_TEXT = {
    "front":  (["Works beautifully,", "inside and out"], (), 1),
    "open":   (["A full-featured", "Jellyfin client", "for iOS."], (), 3),
    "player": (["Transcoding,", "downloads, Seerr,", "Live TV and", "much more."], (), 2),
    "laptop": (["\u201cLaptop\u201d and", "\u201ctent\u201d mode", "ready"], (), 3),
    "music":  (["Your music files", "in your pocket"], (), 1),
}
DUO_CAPTIONS = [("front", 2.3, 5.9), ("open", 5.9, 10.4), ("player", 10.4, 14.4), ("laptop", 14.4, 20.6),
                ("music", 21.4, 24.8)]


# ------------------------------------------------------------------- render

def render(set_name):
    global W, H, CFG
    CFG = SETS[set_name]
    W, H = CFG["size"]
    out_dir = os.path.join(PREVIEWS, CFG["out"])
    os.makedirs(out_dir, exist_ok=True)
    out_path = os.path.join(out_dir, "preview.mp4")              # App Store, 30 fps
    master_path = os.path.join(out_dir, "preview-60fps.mp4")     # smooth master
    rnd = random.Random(7)
    tmp = tempfile.mkdtemp(prefix="aqpreview-")
    try:
        clips = {name: Clip(set_name, name, tmp) for name in CFG["clips"]}
        sea = P.sea(W + 400, H, seed=11)
        bubbles = Bubbles(rnd)
        i_start, i_end, i_tag = CFG["intro"]
        o_start, o_tag = CFG["outro"]
        END = CFG["end"]
        intro, outro = Brand(i_tag), Brand(o_tag)

        swimmers = []
        sy = CFG["school_y"]
        gap = min(W, H) * 0.038
        for k in range(5):
            swimmers.append(Swimmer(rnd, 0.1 + k * 0.08, y=sy + k * gap * (-1) ** k, length=90, school=True))
        for t0 in [i * 0.9 + rnd.uniform(0, 0.5) for i in range(int(END / 0.9) + 1)]:
            swimmers.append(Swimmer(rnd, t0))
        for k in range(6):
            swimmers.append(Swimmer(rnd, o_start + 0.2 + k * 0.1, y=sy + 50 + (k % 3) * gap * 1.6,
                                    length=80 + 12 * (k % 2), school=True))
        bubbles.burst(i_end - 0.25, W / 2, CFG["brand"]["cy"], n=34, spread=1.3)
        bubbles.burst(o_start + 0.05, W / 2, CFG["brand"]["cy"] - 100, n=30, spread=1.2)

        if set_name == "duo":
            captions = {k: Caption(v[0], v[1], white=v[2]) for k, v in DUO_CAPTION_TEXT.items()}
            for key in ("unfold", "turn", "close", "exit"):
                bubbles.burst(DUO_TIMELINE[key] + 0.1, 1350, 455, n=24)
        else:
            captions = {name: Caption(lines, hot) for name, _, lines, hot, _ in CFG["scenes"]}
            for name, start, *_ in CFG["scenes"]:
                dur = CFG["clips"][name][1]
                bubbles.burst(start + dur - 0.3, W / 2 + rnd.uniform(-120, 120),
                              CFG["card"]["cy"] - CFG["clips"][name][3][1] * 0.15, n=22)

        # The soundtrack: original music with a bloop at every bubble burst.
        song = music.track(END, sorted(bubbles.burst_times), os.path.join(tmp, "music.wav"))

        frames = int(END * FPS)
        enc = subprocess.Popen([
            "ffmpeg", "-v", "error", "-y",
            "-f", "rawvideo", "-pix_fmt", "rgb24", "-s", f"{W}x{H}", "-r", str(FPS), "-i", "-",
            "-i", song,
            "-map", "0:v", "-map", "1:a", "-shortest",
            "-c:v", "libx264", "-profile:v", "high", "-level", "4.2", "-pix_fmt", "yuv420p",
            "-preset", "slow", "-crf", "14", "-maxrate", "40M", "-bufsize", "60M",
            "-r", str(FPS), "-af", "loudnorm=I=-16:TP=-1.5:LRA=11",
            "-c:a", "aac", "-b:a", "256k", "-ar", "48000", "-ac", "2",
            "-movflags", "+faststart", master_path], stdin=subprocess.PIPE)
        sheet = []
        for n in range(frames):
            t = n / FPS
            pan = 200 + 200 * math.sin(t * 0.25)
            img = sea.crop((round(pan), 0, round(pan) + W, H))
            bubbles.draw(img, t, "back")
            for f in swimmers:
                f.draw(img, t)
            if i_start <= t < i_end:
                intro.draw(img, t - i_start, i_end - i_start)
            if set_name == "duo":
                render_duo(img, t, clips, captions, bubbles)
            else:
                for name, start, lines, hot, side in CFG["scenes"]:
                    dur = CFG["clips"][name][1]
                    u = t - start
                    if 0 <= u < dur:
                        c = clips[name]
                        draw_card(img, c, u, dur, side, CFG["card"]["land_cy" if c.land else "cy"])
                        captions[name].draw(img, u - 0.12, dur - 0.12)
            if t >= o_start:
                outro.draw(img, t - o_start, 99)
            bubbles.draw(img, t, "front")
            enc.stdin.write(img.convert("RGB").tobytes())
            if n % FPS == FPS // 2:
                sheet.append(img.convert("RGB").resize((W // 4, H // 4)))
            if n % 90 == 0:
                print(f"  {set_name} {t:5.1f}s / {END}s", flush=True)
        enc.stdin.close()
        if enc.wait():
            raise SystemExit("ffmpeg failed")
        cols = 7 if W < H else 5
        rows = (len(sheet) + cols - 1) // cols
        s = Image.new("RGB", (cols * (W // 4), rows * (H // 4)), "white")
        for i, im in enumerate(sheet):
            s.paste(im, ((i % cols) * (W // 4), (i // cols) * (H // 4)))
        s.save(os.path.join(out_dir, "preview-sheet.jpg"), quality=85)
        # The App Store takes at most 30 fps: blend each pair of master
        # frames, so the 30 fps file keeps the master's motion (a touch of
        # motion blur) instead of dropping every other frame.
        subprocess.run([
            "ffmpeg", "-v", "error", "-y", "-i", master_path,
            "-vf", f"tmix=frames=2:weights='1 1',fps={STORE_FPS}",
            "-c:v", "libx264", "-profile:v", "high", "-level", "4.0", "-pix_fmt", "yuv420p",
            "-preset", "slow", "-b:v", "11M", "-maxrate", "12M", "-bufsize", "20M",
            "-r", str(STORE_FPS), "-af", "loudnorm=I=-16:TP=-1.5:LRA=11",
            "-c:a", "aac", "-b:a", "256k", "-ar", "48000", "-ac", "2",
            "-movflags", "+faststart", out_path], check=True)
        print("wrote", out_path, "and", master_path)
    finally:
        shutil.rmtree(tmp, ignore_errors=True)


if __name__ == "__main__":
    if sys.argv[1:2] == ["clips"]:
        make_clips(sys.argv[2], sys.argv[3])
    else:
        for name in sys.argv[1:] or ["iphone", "ipad", "duo", "tv"]:
            render(name)
