"""The LiveRadar lettering and mark: heavy, square, straight cuts, corners taken off at 45 degrees."""
import math, sys
from PIL import Image, ImageDraw
from shapely.geometry import LineString, Polygon, box
from shapely.affinity import affine_transform, translate, scale
from shapely.ops import unary_union
INK, RED = '#101114', '#FF3B4E'
H = 140
def pen(points, w, close=False):
    if close: return LineString(points + [points[0], points[1]]).buffer(w / 2, cap_style=2, join_style=2, mitre_limit=4)
    return LineString(points).buffer(w / 2, cap_style=2, join_style=2, mitre_limit=4)
def letters(w, first='play'):
    t, m, b, c = -H + w / 2, -H / 2, -w / 2, 24
    row = box(-300, -H, 300, 0)
    L = unary_union([pen([(w/2, -H), (w/2, b - c), (w/2 + c, b), (92, b)], w)])
    I = box(0, -H, w, 0)
    V = pen([(8, -H - 30), (60, 8), (112, -H - 30)], w * 1.02).intersection(row); V = translate(V, -V.bounds[0])
    E = unary_union([pen([(94, t), (w/2 + c, t), (w/2, t + c), (w/2, b - c), (w/2 + c, b), (94, b)], w * 0.94), pen([(w/2, m), (84, m)], w * 0.8)])
    R = unary_union([pen([(w/2, 0), (w/2, t), (84 - c, t), (84, t + c), (84, m + 10 - c + 6), (84 - c, m + 16), (w/2, m + 16)], w), pen([(48, m + 10), (96, 24)], w * 1.05).intersection(row)])
    A = pen([(-8, 30), (58, -H + 6), (124, 30)], w * 1.02).intersection(row); A = translate(A, -A.bounds[0])
    D = pen([(w/2, t), (86 - c, t), (86, t + c), (86, b - c), (86 - c, b), (w/2, b)], w, True)
    return [L, I, V, E, R, A, D, A, R]
def word(w=38, gap=13, slant=0.0, blip='play'):
    x, ink, red, seen = 0, [], [], 0
    for n, g in enumerate(letters(w)):
        if n in (2, 5, 7): x -= 7      # slopes sit closer
        if n in (3, 6, 8): x -= 7
        if n == 4: x += 16    # two words
        ink.append(translate(g, x))
        if n == 5:
            mid = x + (g.bounds[2]) / 2
            red.append(Polygon([(mid - 17, 0), (mid + 17, 0), (mid, -36)]) if blip == 'play' else translate(Polygon([(0, 0), (17, -17), (0, -34), (-17, -17)]), mid, 0) if blip == 'diamond' else translate(LineString([(0, 0), (0.01, 0)]).buffer(17), mid, -17))
        x += g.bounds[2] + gap
    k = [1, -slant, 0, 1, 0, 0]
    return affine_transform(unary_union(ink), k), affine_transform(unary_union(red), k)
def mark(r=100, w=40):
    """An eight-sided ring, open where the live dot sits, around a sharp play sign."""
    c = r * (1 - 1 / (1 + math.sqrt(2))) * 1.0
    pts = [(r - c, -r), (-r + c, -r), (-r, -r + c), (-r, r - c), (-r + c, r), (r - c, r), (r, r - c), (r, -r + c)]
    ring = LineString(pts).buffer(w / 2, cap_style=2, join_style=2)
    return unary_union([ring, Polygon([(-34, -58), (-34, 58), (62, 0)])]), translate(LineString([(0, 0), (0.01, 0)]).buffer(27), r - c / 2 + 9, -r + c / 2 - 9)
def paint(shapes, k, pad=20, ink=INK, over=4):
    all_ = unary_union(shapes); x0, y0, x1, y1 = all_.bounds
    im = Image.new('RGBA', (int((x1 - x0) * k + pad * 2) * over, int((y1 - y0) * k + pad * 2) * over), (0, 0, 0, 0))
    for shape, color in zip(shapes, (ink, RED)):
        layer = Image.new('L', im.size, 0); g = ImageDraw.Draw(layer)
        for part in getattr(shape, 'geoms', [shape]):
            q = lambda ring: [(((x - x0) * k + pad) * over, ((y - y0) * k + pad) * over) for x, y in ring.coords]
            g.polygon(q(part.exterior), fill=255)
            for hole in part.interiors: g.polygon(q(hole), fill=0)
        im.paste(color, (0, 0), layer)
    return im.resize((im.width // over, im.height // over), Image.LANCZOS)
def swift(name, shape, y1):
    """A path as Swift source, upright on zero."""
    lines = []
    for part in getattr(shape, 'geoms', [shape]):
        for ring in [part.exterior, *part.interiors]:
            lines.append('        [' + ', '.join(f'({x:.1f}, {y + y1:.1f})' for x, y in list(ring.coords)[:-1]) + '],')
    return f'    static let {name}: [[(CGFloat, CGFloat)]] = [\n' + '\n'.join(lines) + '\n    ]\n'
def icon(back, ink, size=1024, k=3.0):
    m = paint(mark(), k * size / 1024, 0, ink); im = Image.new('RGB', (size, size), back); im.paste(m, ((size - m.width) // 2, (size - m.height) // 2), m); return im
if __name__ == '__main__':
    import os
    root = os.path.join(os.path.dirname(os.path.abspath(__file__)), '../../App/')
    ink, red = word(slant=0.18, blip='dot')
    dx = -ink.bounds[0]; ink, red = translate(ink, dx, H), translate(red, dx, H)
    dot = red.centroid
    with open(root + 'UI/BrandShapes.swift', 'w', encoding='utf8', newline='\n') as f:
        f.write('import CoreGraphics\n\n/// Written by `Support/Logo/word.py`. Change it there.\nenum BrandShapes {\n')
        f.write(f'    static let size = CGSize(width: {ink.bounds[2]:.1f}, height: {H})\n    static let dot = CGPoint(x: {dot.x:.1f}, y: {dot.y:.1f})\n    static let radius: CGFloat = 17\n')
        f.write(swift('letters', ink, 0) + '}\n')
    a = root + 'Assets.xcassets/'
    icon('#F7F7F5', INK).save(a + 'AppIcon.appiconset/icon.png')
    paint(mark(), 1.8, 0).save(a + 'Mark.imageset/mark.png')
    if len(sys.argv) > 1:
        W = Image.new('RGB', (1500, 560), '#C9CCD1'); W.paste('#F6F6F6', (0, 0, 1500, 230)); m = paint(mark(), 0.8); w = paint(word(slant=0.18, blip='dot'), 1.0)
        W.paste(m, (10, 12), m); W.paste(w, (240, 20), w); x = 20
        for back, pen_ in (('#F7F7F5', INK), ('#101114', '#F7F7F5')):
            for s in (240, 120, 60):
                r = Image.new('L', (s * 4, s * 4)); ImageDraw.Draw(r).rounded_rectangle([0, 0, s * 4 - 1, s * 4 - 1], s * 0.9, fill=255); W.paste(icon(back, pen_).resize((s, s), Image.LANCZOS), (x, 270), r.resize((s, s))); x += s + 24
        W.save(sys.argv[1])
