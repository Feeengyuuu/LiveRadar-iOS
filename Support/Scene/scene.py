"""Draws the three quiet patterns behind the favourites: live, recorded and resting. Each repeats without a seam."""
import json, os, random
from PIL import Image, ImageChops, ImageDraw, ImageFilter
from pieces import pieces
OUT = os.path.join(os.path.dirname(__file__), '../../App/Assets.xcassets/Comic/')
P = pieces()

def drawn(size, paint):
    big = Image.new('L', (size[0] * 4, size[1] * 4), 0)
    paint(ImageDraw.Draw(big), lambda *v: [round(x * 4) for x in v])
    return big.resize(size, Image.LANCZOS)
def moon(d, s):
    d.ellipse(s(4, 4, 96, 96), fill=255); d.ellipse(s(36, -6, 112, 72), fill=0)
def outlined(im, width):
    inner = im
    for _ in range(width // 2): inner = inner.filter(ImageFilter.MinFilter(3))
    return ImageChops.subtract(im, inner)
def zzz(d, s):
    for x, y, k in ((4, 58, 34), (42, 28, 27), (72, 4, 20)):
        d.line(s(x, y, x + k, y, x, y + k, x + k, y + k), fill=255, width=36, joint='curve')
        for px, py in ((x, y), (x + k, y), (x, y + k), (x + k, y + k)): d.ellipse(s(px - 4.5, py - 4.5, px + 4.5, py + 4.5), fill=255)
def cloud(d, s):
    for box in ((2, 34, 52, 80), (30, 8, 86, 66), (66, 28, 118, 80)): d.ellipse(s(*box), fill=255)
    d.rounded_rectangle(s(8, 46, 112, 80), 60, fill=255)
def mug(d, s):
    d.ellipse(s(70, 46, 108, 84), fill=255); d.ellipse(s(80, 56, 98, 74), fill=0)
    d.rounded_rectangle(s(12, 38, 86, 104), 60, fill=255); d.rounded_rectangle(s(22, 48, 76, 94), 34, fill=0)
    for x in (30, 48, 66): d.arc(s(x - 8, 4, x + 6, 20), 90, 270, fill=255, width=26); d.arc(s(x - 8, 16, x + 6, 32), 270, 90, fill=255, width=26)
P['moon'] = outlined(drawn((100, 100), moon), 10); P['zzz'] = drawn((104, 100), zzz)
P['cloud'] = outlined(drawn((120, 88), cloud), 10); P['mug'] = drawn((112, 110), mug)

SETS = {
    'live': 'kick33 twitch7 kick4 twitch15 kick16 douyu23 kick8 kick22 twitch22 kick10 douyu9 twitch10 bilibili14'.split(),
    'replay': 'bilibili10 douyin7 bilibili6 douyin6 douyin14 douyin2 douyin3 bilibili9 twitch9 douyin8'.split(),
    'rest': 'moon bilibili6 zzz cloud mug douyu8 bilibili19 douyu10 moon zzz bilibili39'.split(),
}
SMALL = 'douyin4 kick3 kick17 twitch8 douyin39'.split()
SIDE, COLS, ROWS = 1200, 5, 6          # 600 points across at @2x

def tile(names, seed):
    dice = random.Random(seed); canvas = Image.new('L', (SIDE, SIDE), 0)
    def put(im, x, y, longest, turn):
        k = longest / max(im.size); im = im.resize((round(im.width * k), round(im.height * k)), Image.LANCZOS).rotate(turn, Image.BICUBIC, expand=True)
        for dx in (-SIDE, 0, SIDE):
            for dy in (-SIDE, 0, SIDE): canvas.paste(255, (round(x - im.width / 2 + dx), round(y - im.height / 2 + dy)), im)
    w, h, order = SIDE / COLS, SIDE / ROWS, []
    for row in range(ROWS):
        for col in range(COLS):
            if not order: order = dice.sample(names, len(names))
            x, y = (col + 0.5 + (0.5 if row % 2 else 0)) * w + dice.uniform(-14, 14), (row + 0.5) * h + dice.uniform(-14, 14)
            put(P[order.pop()], x, y, dice.uniform(92, 112), dice.uniform(-14, 14))
            put(P[dice.choice(SMALL)], x + w / 2, y + dice.uniform(-26, 26), 38, 0)
    return canvas

if __name__ == '__main__':
    for i, (name, names) in enumerate(SETS.items()):
        d = f'{OUT}scene-{name}.imageset/'; os.makedirs(d, exist_ok=True)
        ink = tile(names, 7 + i); im = Image.new('LA', ink.size, 0); im.putalpha(ink); im.save(f'{d}scene-{name}@2x.png', optimize=True)
        json.dump({"images": [{"idiom": "universal", "scale": "2x", "filename": f"scene-{name}@2x.png"}, {"idiom": "universal", "scale": "3x"}], "info": {"author": "xcode", "version": 1}, "properties": {"template-rendering-intent": "template"}}, open(d + 'Contents.json', 'w'))
        print(name, os.path.getsize(f'{d}scene-{name}@2x.png') // 1024, 'KB')
