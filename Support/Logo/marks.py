"""Cuts the middle out of every platform's icon, for places where it stands without its tile.
Reads App/Resources/logo-*.png, writes App/Assets.xcassets/Mark-*.imageset with a light and a dark version, and Edged-* with a rim."""
import json, os, sys
from collections import deque
from PIL import Image, ImageChops, ImageDraw, ImageFilter
HERE = os.path.dirname(os.path.abspath(__file__)); APP = os.path.join(HERE, '..', '..', 'App')
UP = 4

def source(name): return Image.open(f'{APP}/Resources/logo-{name}.png').convert('RGB')
def hexed(c): return tuple(int(c[i:i + 2], 16) for i in (0, 2, 4))

def outside(im, is_back):
    """Everything that can be reached from the edge without crossing the drawing."""
    w, h = im.size; px = im.load(); seen = bytearray(w * h); todo = deque()
    for x in range(w): todo += [(x, 0), (x, h - 1)]
    for y in range(h): todo += [(0, y), (w - 1, y)]
    while todo:
        x, y = todo.popleft()
        if not (0 <= x < w and 0 <= y < h) or seen[y * w + x] or not is_back(px[x, y]): continue
        seen[y * w + x] = 1; todo += [(x + 1, y), (x - 1, y), (x, y + 1), (x, y - 1)]
    return Image.frombytes('L', (w, h), bytes(0 if s else 255 for s in seen))

def cut(name, is_back, trim=5):
    """Keeps the drawing's own colours. Worked out large, so that the edge comes out smooth."""
    im = source(name); big = im.resize((im.width * UP, im.height * UP), Image.LANCZOS)
    mask = outside(big, is_back).filter(ImageFilter.MinFilter(trim)).filter(ImageFilter.GaussianBlur(1.2))
    big.putalpha(mask); return big.resize(im.size, Image.LANCZOS)

def ink(name, back, front, color, boost=1):
    """One colour on another: how far a pixel is on its way from one to the other is how solid it gets."""
    im = source(name); b, f = hexed(back), hexed(front); d = [f[i] - b[i] for i in range(3)]; n = sum(v * v for v in d)
    alpha = Image.new('L', im.size); alpha.putdata([max(0, min(255, round(255 * sum((p[i] - b[i]) * d[i] for i in range(3)) / n))) for p in im.get_flattened_data()])
    alpha = alpha.point(lambda v: 0 if v < 14 else min(255, round(v * boost)))
    out = Image.new('RGBA', im.size, hexed(color) + (255,)); out.putalpha(alpha); return out

def lit(name, night):
    """A glowing drawing on black. By day its white turns to ink."""
    im = source(name); out = Image.new('RGBA', im.size); data = []
    for r, g, b in im.get_flattened_data():
        top = max(r, g, b)
        if top < 60: data.append((0, 0, 0, 0)); continue
        a = min(255, round((top - 45) * 255 / 195)); c = [min(255, v * 255 // top) for v in (r, g, b)]
        if not night:
            white = min(c) / 255; white = max(0, min(1, (white - .25) / .6))
            c = [round(v * (1 - white) + k * white) for v, k in zip(c, (17, 18, 24))]
        data.append((*c, a))
    out.putdata(data)
    # The icon's own round corners are lighter than its black.
    for x in (0, im.width - 14):
        for y in (0, im.height - 14): out.paste((0, 0, 0, 0), (x, y, x + 14, y + 14))
    return out

white = lambda p: min(p) > 226
def twitch():
    im = cut('twitch', lambda p: p[2] > 190 and p[0] < 190 and p[1] < 120)
    alpha = im.getchannel('A'); im = im.convert('RGB')
    grey = im.convert('L'); purple = Image.new('RGB', im.size, hexed('9146FF')); out = Image.composite(Image.new('RGB', im.size, 'white'), purple, grey.point(lambda v: 0 if v < 110 else 255 if v > 200 else round((v - 110) * 255 / 90)))
    out.putalpha(alpha); return out
def ball():
    im = source('qqsports'); box = ImageChops.difference(im, Image.new('RGB', im.size, 'white')).convert('L').point(lambda v: 255 if v > 60 else 0).getbbox()
    mask = Image.new('L', (im.width * UP, im.height * UP)); ImageDraw.Draw(mask).ellipse([v * UP + (3 if i < 2 else -3) for i, v in enumerate(box)], fill=255)
    im.putalpha(mask.resize(im.size, Image.LANCZOS)); return im
def both(im): return im, im

MARKS = {
    'acfun': lambda: both(cut('acfun', lambda p: p[0] > 120 and p[1] < 110 and p[2] < 115)),
    'bilibili': lambda: both(ink('bilibili', 'EC5D85', 'FFFFFF', 'FB7299', 1.7)),
    'cctv': lambda: (ink('cctv', 'BF0916', 'FFFFFF', 'C8102E'), ink('cctv', 'BF0916', 'FFFFFF', 'FF4B55')),
    'douyin': lambda: (lit('douyin', False), lit('douyin', True)),
    'tiktok': lambda: (lit('tiktok', False), lit('tiktok', True)),
    'douyu': lambda: both(cut('douyu', lambda p: p[0] > 200 and 70 < p[1] < 175 and p[2] < 75)),
    'espn': lambda: both(cut('espn', white)), 'huya': lambda: both(cut('huya', white)), 'migu': lambda: both(cut('migu', white)),
    'rumble': lambda: both(cut('rumble', white)), 'youtube': lambda: both(cut('youtube', white)), 'qqsports': lambda: both(ball()),
    'kick': lambda: (ink('kick', '000000', '53FC18', '25B500'), ink('kick', '000000', '53FC18', '53FC18')),
    'kuaishou': lambda: both(ink('kuaishou', 'FF4907', 'FFFFFF', 'FF4907')),
    'twitch': lambda: both(twitch()),
    'xiaohongshu': lambda: both(ink('xiaohongshu', 'FF2442', 'FFFFFF', 'FF2442')),
    'yy': lambda: (ink('yy', 'FFDD00', '14142A', '14142A'), ink('yy', 'FFDD00', '14142A', 'FFDD00')),
}

def rim(im, color):
    """A thin edge all round, for lying on a picture. Small gaps close, so that nothing shows through."""
    w = round(max(im.height, im.width / 1.9) * .075); page = Image.new('RGBA', (im.width + 2 * w + 2, im.height + 2 * w + 2)); page.paste(im, (w + 1, w + 1))
    solid = page.getchannel('A').point(lambda v: 255 if v > 60 else 0); big = Image.new('L', page.size); draw = ImageDraw.Draw(big)
    for y in range(solid.height):
        for x in range(solid.width):
            if solid.getpixel((x, y)): draw.ellipse([x - w, y - w, x + w, y + w], fill=255)
    back = Image.new('RGBA', page.size, color); back.putalpha(big.filter(ImageFilter.GaussianBlur(.8))); return Image.alpha_composite(back, page)

def save(kind, name, pair):
    folder = f'{APP}/Assets.xcassets/{kind}-{name}.imageset'; os.makedirs(folder, exist_ok=True); images = []
    for im, tail in zip(pair, ('', '-dark')):
        file = f'{kind.lower()}-{name}{tail}.png'; im.save(f'{folder}/{file}', optimize=True)
        images.append({'filename': file, 'idiom': 'universal', **({'appearances': [{'appearance': 'luminosity', 'value': 'dark'}]} if tail else {})})
    json.dump({'images': images, 'info': {'author': 'xcode', 'version': 1}}, open(f'{folder}/Contents.json', 'w', newline='\n'), indent=2)

for name, make in MARKS.items():
    day, night = make(); box = day.getchannel('A').point(lambda v: 255 if v > 24 else 0).getbbox()
    plain = [im.crop(box) for im in (day, night)]; save('Mark', name, plain)
    save('Edged', name, [rim(im, c) for im, c in zip(plain, ('white', '#1c1c1e'))])

if len(sys.argv) > 1:
    page = Image.new('RGB', (9 * 150, 4 * 110), '#ffffff'); ImageDraw.Draw(page).rectangle([0, 220, 1350, 440], fill='#1c1c1e')
    for i, name in enumerate(MARKS):
        for k, tail in enumerate(('', '-dark')):
            im = Image.open(f'{APP}/Assets.xcassets/Mark-{name}.imageset/mark-{name}{tail}.png'); im.thumbnail((130, 66)); page.paste(im, (i % 9 * 150 + 5, i // 9 * 110 + 5 + k * 220), im)
            im = Image.open(f'{APP}/Assets.xcassets/Edged-{name}.imageset/edged-{name}{tail}.png'); im.thumbnail((64, 34)); at = (i % 9 * 150 + 80, i // 9 * 110 + 70 + k * 220); ImageDraw.Draw(page).ellipse([at[0] - 34, at[1] - 34, at[0] + 24, at[1] + 24], fill='#c98f6a'); page.paste(im, at, im)
    page.save(sys.argv[1])
