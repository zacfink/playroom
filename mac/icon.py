# Playroom icon (letter-dot): white P + dot over a dark board with scattered component cards in his accent colours.
from PIL import Image, ImageDraw, ImageFont, ImageFilter
import os
S = 1024
img = Image.new("RGBA", (S, S), (0, 0, 0, 0))
bg = Image.new("RGBA", (S, S), (20, 21, 26, 255))
d = ImageDraw.Draw(bg)
for x in range(48, S, 56):  # the board's dot grid
    for y in range(48, S, 56):
        d.ellipse((x - 3, y - 3, x + 3, y + 3), fill=(255, 255, 255, 22))
cards = [((120, 150, 430, 330), (143, 139, 255)), ((560, 120, 900, 260), (255, 122, 217)), ((640, 330, 930, 560), (255, 184, 107)),
         ((90, 640, 360, 900), (124, 184, 255)), ((600, 780, 940, 920), (47, 168, 102))]
for (x0, y0, x1, y1), c in cards:  # components on the board, slightly faded so the P reads first
    sh = Image.new("RGBA", (S, S), (0, 0, 0, 0)); ImageDraw.Draw(sh).rounded_rectangle((x0, y0 + 14, x1, y1 + 14), 36, fill=(0, 0, 0, 120))
    bg.alpha_composite(sh.filter(ImageFilter.GaussianBlur(18)))
    ImageDraw.Draw(bg).rounded_rectangle((x0, y0, x1, y1), 36, fill=c + (95,))
mask = Image.new("L", (S, S), 0); ImageDraw.Draw(mask).rounded_rectangle((0, 0, S - 1, S - 1), 228, fill=255)  # macOS squircle-ish
img.paste(bg, (0, 0), mask)
d = ImageDraw.Draw(img)
font = ImageFont.truetype(os.path.expanduser("~/Library/Fonts/SpaceGrotesk.ttf"), 640)
try: font.set_variation_by_name("Bold")
except Exception: pass
box = d.textbbox((0, 0), "P", font=font)
w, h = box[2] - box[0], box[3] - box[1]
x, y = (S - w) / 2 - box[0] - 60, (S - h) / 2 - box[1] - 10
d.text((x, y), "P", font=font, fill="white")
r = 62; cx, cy = x + box[2] + 70, y + box[3] - r
d.ellipse((cx - r, cy - r, cx + r, cy + r), fill=(255, 79, 182))
here = os.path.dirname(os.path.abspath(__file__))
img.save(os.path.join(here, "icon.png"))
# iOS: full-bleed and opaque (the system rounds the corners)
ios = bg.copy(); ImageDraw.Draw(ios).text((x, y), "P", font=font, fill="white"); ImageDraw.Draw(ios).ellipse((cx - r, cy - r, cx + r, cy + r), fill=(255, 79, 182))
ios.convert("RGB").save(os.path.join(here, "icon-ios.png"))
