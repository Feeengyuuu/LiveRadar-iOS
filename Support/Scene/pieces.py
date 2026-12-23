"""Cuts the plugin's platform doodle tiles into single drawings."""
import numpy as np
from PIL import Image, ImageOps
from scipy import ndimage
R = 'G:/PersonalProjects/EpaperSystem/inkypi-weather/package/InkyPi/src/plugins/live_radar/platform_doodles/'
def pieces(grow=3.4):
    out = {}
    for name in ('bilibili', 'douyin', 'douyu', 'kick', 'twitch', 'youtube'):
        ink = np.asarray(ImageOps.invert(Image.open(R + name + '.png').convert('L')))
        marks, n = ndimage.label(ndimage.binary_dilation(ink > 60, iterations=3))
        for i, (ys, xs) in enumerate(ndimage.find_objects(marks), 1):
            h, w = ys.stop - ys.start, xs.stop - xs.start
            if min(h, w) < 20 or ys.start == 0 or xs.start == 0 or ys.stop == 360 or xs.stop == 360: continue
            part = Image.fromarray((ink[ys, xs] * (marks[ys, xs] == i)).astype('uint8'))
            part = part.resize((round(w * grow), round(h * grow)), Image.BICUBIC)
            # Growing blurs the lines: steepen the edge again.
            out[f'{name}{i}'] = part.point(lambda v: max(0, min(255, int((v - 95) * 3.2))))
    return out
if __name__ == '__main__':
    import sys
    from PIL import ImageDraw
    p = pieces(); W = Image.new('L', (1680, 1500), 255); d = ImageDraw.Draw(W); x = y = 0
    for k, im in p.items():
        W.paste(0, (x + 5, y + 14), im); d.text((x + 4, y), k, fill=90); x += 140
        if x > 1560: x, y = 0, y + 140
    W.crop((0, 0, 1680, y + 145)).save(sys.argv[1]); print(len(p))
