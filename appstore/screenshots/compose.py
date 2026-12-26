"""Compose les visuels App Store à partir des captures brutes (dossier raw/).  Usage : python3 compose.py"""
import os
from PIL import Image, ImageDraw, ImageFont, ImageFilter
HERE = os.path.dirname(os.path.abspath(__file__)); RAW = os.path.join(HERE, 'raw')
IPHONE = [('stages', 'Plan your hike,\nday by day'), ('map', 'Trails, water and\nbivouacs on one map'),
          ('edit', 'Draw tracks that\nfollow the trails'), ('follow', 'See how far\nyou have left'),
          ('ready', 'Keep it on your\niPhone, offline'), ('bivouac', 'Choose where\nto spend the night'),
          ('search', 'Find hikes shared\nby others')]
IPAD = [('ipad-hike', 'Plan your hike, day by day'), ('ipad-edit', 'Draw tracks that follow the trails'),
        ('ipad-follow', 'See how far you have left'), ('ipad-ready', 'Keep it on your iPad, offline'),
        ('ipad-bivouac', 'Choose where to spend the night'), ('ipad-search', 'Find hikes shared by others')]
SETS = [('iphone-6.9', (1320, 2868), IPHONE), ('iphone-6.3', (1206, 2622), IPHONE), ('ipad-13', (2064, 2752), IPAD)]

def font(size):
    f = ImageFont.truetype('/System/Library/Fonts/SFNS.ttf', size)
    f.set_variation_by_name('Bold'); return f

def compose(raw, title, size, tablet):
    W, H = size
    top, bottom = (10, 14, 26), (28, 88, 214)
    strip = Image.new('RGB', (1, H))
    for y in range(H): strip.putpixel((0, y), tuple(round(a + (b - a) * (y / H) ** 1.3) for a, b in zip(top, bottom)))
    img = strip.resize((W, H))
    f = font(round(W * (0.054 if tablet else 0.090))); d = ImageDraw.Draw(img)
    box = d.multiline_textbbox((0, 0), title, font=f, align='center', spacing=W * .012)
    head = round(H * (0.105 if tablet else 0.17))
    d.multiline_text(((W - box[2] + box[0]) / 2 - box[0], (head - (box[3] - box[1])) / 2 - box[1] + H * .012), title, font=f, fill='white', align='center', spacing=W * .012)
    shot = Image.open(raw).convert('RGB')
    border = round(W * .010); h = H - head - round(H * .03) - 2 * border; w = round(h * shot.width / shot.height)
    shot = shot.resize((w, h), Image.LANCZOS)
    r = round(w * (0.03 if tablet else 0.125))
    def rounded(sz, rad):
        m = Image.new('L', (sz[0] * 2, sz[1] * 2)); ImageDraw.Draw(m).rounded_rectangle((0, 0, sz[0] * 2 - 1, sz[1] * 2 - 1), rad * 2, fill=255); return m.resize(sz, Image.LANCZOS)
    x, y = (W - w) // 2, head + border
    shadow = Image.new('L', size); ImageDraw.Draw(shadow).rounded_rectangle((x - border, y, x + w + border, y + h + border * 2), r, fill=130)
    img.paste((0, 0, 0), mask=shadow.filter(ImageFilter.GaussianBlur(W * .02)))
    img.paste((8, 8, 10), (x - border, y - border), rounded((w + 2 * border, h + 2 * border), r + border))
    img.paste(shot, (x, y), rounded((w, h), r))
    return img

for name, size, items in SETS:
    out = os.path.join(HERE, name); os.makedirs(out, exist_ok=True)
    for i, (raw, title) in enumerate(items, 1):
        compose(os.path.join(RAW, raw + '.png'), title, size, 'ipad' in name).save(os.path.join(out, f'{i:02d}-{raw.replace("ipad-", "")}.png'))
