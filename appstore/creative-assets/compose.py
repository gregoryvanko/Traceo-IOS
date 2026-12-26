"""Dessine les images d'en-tête et de résultats de recherche de l'App Store.  Usage : python3 compose.py
Décor repris de l'icône (tente en T, montagnes, lune). Unité : hauteur de la zone sûre d'Apple ; l'essentiel y tient."""
import os, sys
import numpy as np
from PIL import Image, ImageDraw, ImageFilter
HERE = os.path.dirname(os.path.abspath(__file__))
# nom : taille, zone sûre (x, y, largeur, hauteur) selon « Creative assets specifications » d'Apple
SIZES = {'header-3840x1646': ((3840, 1646), (1097, 493, 1646, 661)),
         'search-results-3840x2560': ((3840, 2560), (836, 765, 2168, 1030)),
         'universal-5244x2950': ((5244, 2950), (1921, 660, 1402, 962))}
S = 2  # suréchantillonnage

def ridge(x, base, amp, seed, freq):
    """Crête en lignes brisées, identique quelle que soit la taille de l'image."""
    rng = np.random.default_rng(seed); y = np.zeros_like(x)
    for k in range(5):
        step = 1 / (freq * 2 ** k); knots = np.arange(-4, 4 + step, step)
        y += np.interp(x, knots, rng.uniform(-1, 1, len(knots))) * .52 ** k
    return base - amp * y

def draw(size, safe):
    W, H = size[0] * S, size[1] * S
    u = safe[3] * S; cx = (safe[0] + safe[2] / 2) * S; cy = (safe[1] + safe[3] / 2) * S
    P = lambda x, y: (cx + x * u, cy + y * u)
    ys = (np.arange(H) - cy) / u
    def vertical(stops):
        a = np.stack([np.interp(ys, [s[0] for s in stops], [s[1][c] for s in stops]) for c in range(3)], 1)
        return Image.fromarray(np.repeat(a[:, None].round().astype('uint8'), 1, 1)).resize((W, H))
    def dot(d, x, y, r, fill):
        X, Y = P(x, y); d.ellipse((X - r * u, Y - r * u, X + r * u, Y + r * u), fill=fill)
    def glow(img, x, y, r, color, force):
        w, h = W // 16, H // 16
        yy, xx = np.mgrid[0:h, 0:w]; X, Y = P(x, y)
        g = np.exp(-(((xx * 16 - X) ** 2 + (yy * 16 - Y) ** 2) / (r * u) ** 2)) * force
        img.paste(color, (0, 0, W, H), Image.fromarray((g * 255).astype('uint8')).resize((W, H), Image.BICUBIC))
    img = vertical([(-1.25, (8, 12, 26)), (-.45, (15, 32, 78)), (.1, (44, 98, 214)), (.35, (120, 170, 250))])
    d = ImageDraw.Draw(img); rng = np.random.default_rng(7)
    for _ in range(170):
        dot(d, rng.uniform(-3, 3), rng.uniform(-1.25, -.3), rng.uniform(.002, .0065), (225, 235, 255))
    glow(img, .52, -.36, .3, (150, 190, 255), .45)
    # Lune en croissant
    m = Image.new('L', (W, H)); md = ImageDraw.Draw(m); dot(md, .52, -.36, .085, 255); dot(md, .558, -.385, .075, 0)
    img.paste('white', (0, 0, W, H), m)
    # Montagnes, de la plus lointaine à la plus proche
    px = np.linspace(0, W, 1600); x = (px - cx) / u
    for base, amp, seed, freq, top, low in [(-.02, .20, 21, 1.6, (74, 128, 232), (110, 160, 246)),
                                            (.10, .15, 6, 2.0, (40, 92, 212), (64, 118, 232)),
                                            (.22, .11, 12, 2.4, (24, 66, 172), (32, 80, 196))]:
        y = ridge(x, base, amp, seed, freq)
        m = Image.new('L', (W, H))
        ImageDraw.Draw(m).polygon([(a, cy + b * u) for a, b in zip(px, y)] + [(W, H), (0, H)], fill=255)
        img.paste(vertical([(base - amp, top), (base + .3, low)]), mask=m)
    # Premier plan
    hill = lambda t: .30 + .035 * np.sin(t * 1.7 + .6) + .05 * t ** 2 * -.5
    m = Image.new('L', (W, H))
    ImageDraw.Draw(m).polygon([(a, cy + b * u) for a, b in zip(px, hill(x))] + [(W, H), (0, H)], fill=255)
    img.paste(vertical([(.3, (15, 46, 128)), (.75, (9, 26, 76)), (1.9, (5, 12, 36))]), mask=m)
    d = ImageDraw.Draw(img)
    for _ in range(90):  # sapins, hors du centre
        t = rng.choice([-1, 1]) * rng.uniform(.95, 3); h = rng.uniform(.10, .24); b = float(hill(t)) + rng.uniform(.0, .05)
        for k in range(3):
            top, bot = b - h + k * h * .24, b - h + h * (.45 + k * .26)
            w = h * (.13 + .07 * k); d.polygon([P(t, top), P(t + w, bot), P(t - w, bot)], fill=(8, 25, 74))
    glow(img, 0, .2, .55, (150, 195, 255), .38)
    d = ImageDraw.Draw(img)
    # Trace pointillée : arrive de la gauche, passe à la tente, repart à droite
    t = np.linspace(-3, 3, 6000); path = .40 + .030 * np.sin(t * 2.6) + .10 * np.abs(t) ** 1.5 * .5
    dist = np.concatenate([[0], np.cumsum(np.hypot(np.diff(t), np.diff(path)))])
    for s in np.arange(0, dist[-1], .034):
        dot(d, np.interp(s, dist, t), np.interp(s, dist, path), .0085, 'white')
    for q in (-1.9, -.56, .56, 1.9):  # points d'étape
        v = float(np.interp(q, t, path)); dot(d, q, v, .036, 'white'); dot(d, q, v, .023, (26, 86, 219))
    # Tente de l'icône, porte en T
    k = .72 / 242; T = lambda X, Y: P((X - 256) * k, (Y - 431) * k + .335)
    shadow = Image.new('L', (W // 8, H // 8)); a, b = T(100, 418), T(412, 446)
    ImageDraw.Draw(shadow).ellipse((a[0] / 8, a[1] / 8, b[0] / 8, b[1] / 8), fill=170)
    img.paste((3, 10, 34), (0, 0, W, H), shadow.filter(ImageFilter.GaussianBlur(u * .015 / 8)).resize((W, H)))
    pts = [T(256, 200), T(396, 420), T(116, 420)]; r = 11 * k * u
    d.polygon(pts, fill='white'); d.line(pts + pts[:2], fill='white', width=round(2 * r))
    for X, Y in pts: d.ellipse((X - r, Y - r, X + r, Y + r), fill='white')
    blue, r = (26, 86, 219), 17 * k * u
    (x0, y0), (x1, _) = T(210, 312), T(302, 312)
    d.rounded_rectangle((x0 - r, y0 - r, x1 + r, y0 + r), r, fill=blue)
    X, Y = T(256, 312); d.rectangle((X - r, Y, X + r, T(256, 431)[1]), fill=blue)
    return img.resize(size, Image.LANCZOS)

if __name__ == '__main__':
    for name, (size, safe) in SIZES.items():
        img = draw(size, safe); img.save(os.path.join(HERE, name + '.png'), optimize=True)
        if len(sys.argv) > 1:  # contrôle : zone sûre tracée, dans le dossier donné
            x, y, w, h = safe; ImageDraw.Draw(img).rectangle((x, y, x + w, y + h), outline='red', width=8)
            img.resize((1600, round(1600 * size[1] / size[0]))).save(os.path.join(sys.argv[1], name + '-check.png'))
