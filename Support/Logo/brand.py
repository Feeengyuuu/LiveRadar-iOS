"""LiveRadar's brand: a recording lamp in the middle, the platforms as satellites on two orbits, the name in Outfit.
python Support/Logo/brand.py   writes the icon, the mark, the galaxy, the launch picture and BrandShapes.swift.
Outfit is under the SIL Open Font License (OFL.txt). Only its outlines get into the app. The logo before this one is in old/."""
import math, os, re, subprocess, sys, tempfile
from fontTools.ttLib import TTFont
from fontTools.varLib.instancer import instantiateVariableFont
from fontTools.pens.recordingPen import DecomposingRecordingPen
from shapely.geometry import Polygon
from shapely.ops import unary_union
from PIL import Image
HERE = os.path.dirname(os.path.abspath(__file__)); APP = os.path.join(HERE, '..', '..', 'App'); ART = os.path.join(APP, 'Assets.xcassets')
K, W = '#101114', '#fff'; PAPER, NIGHT = '#F7F7F5', '#101114'
RED, PINK, ORANGE, PURPLE, GREEN = '#FF3B4E', '#FF6699', '#FF7A00', '#9146FF', '#3DDC4B'
C = dict(youtube=RED, douyu=ORANGE, kick=GREEN, twitch=PURPLE, bilibili=PINK)
P = lambda a, r, cx=512, cy=512: (cx + r * math.cos(math.radians(a)), cy + r * math.sin(math.radians(a)))
def arc(a0, a1, r):
    (x0, y0), (x1, y1) = P(a0, r), P(a1, r); return f'M{x0:.1f} {y0:.1f}A{r} {r} 0 {1 if (a1 - a0) % 360 > 180 else 0} 1 {x1:.1f} {y1:.1f}'
def solid(r, q, c, extra=''):
    """A play sign with round corners, its centre of mass on the centre of everything."""
    return '<path d="M' + 'L'.join('%.1f %.1f' % P(a, r - q) for a in (0, 120, 240)) + f'Z" fill="{c}" stroke="{c}" stroke-width="{2 * q}" stroke-linejoin="round" {extra}/>'

# Every platform in a box from -50 to 50.
def eyes(y=4,d=15,r=5.5,c=W): return f'<circle cx="{-d}" cy="{y}" r="{r}" fill="{c}"/><circle cx="{d}" cy="{y}" r="{r}" fill="{c}"/>'
S={ # each in a box from -50 to 50, drawn from its platform's own idea, not its trademark
'bilibili':'<path d="M-24 -46L-10 -28M24 -46L10 -28" stroke="#FF6699" stroke-width="9" stroke-linecap="round"/><rect x="-46" y="-30" width="92" height="72" rx="20" fill="#FF6699"/><rect x="-32" y="-16" width="64" height="44" rx="10" fill="#fff"/><path d="M-19 -2V9M19 -2V9" stroke="#FF6699" stroke-width="8" stroke-linecap="round"/>',
'douyu':'<path d="M-48 6C-34 -30 8 -40 28 -8L49 -28C45 -8 45 10 50 32L28 14C8 44 -34 38 -48 6Z" fill="#FF7A00"/><path d="M-14 -24C-6 -46 12 -44 20 -40C14 -34 14 -26 16 -20Z" fill="#FF7A00"/><circle cx="-23" cy="-1" r="8" fill="#fff"/><circle cx="-24" cy="-1" r="4" fill="#101114"/><path d="M-2 -14Q8 4 -2 20" stroke="#fff" stroke-width="6" fill="none" stroke-linecap="round"/>',
'huya':'<path d="M-44 -40L-18 -34Q0 -40 18 -34L44 -40L42 -8Q48 44 0 46Q-48 44 -42 -8Z" fill="#FFB400" stroke="#FFB400" stroke-width="6" stroke-linejoin="round"/><path d="M0 -36V-16M-15 -33L-11 -18M15 -33L11 -18" stroke="#101114" stroke-width="7" stroke-linecap="round"/>'+eyes(4,18,7,K)+'<path d="M-9 20H9L0 29Z" fill="#101114" stroke="#101114" stroke-width="4" stroke-linejoin="round"/>',
'douyin':'<circle r="46" fill="#17181C" stroke="#8A8D99" stroke-width="4"/>'+''.join(f'<g transform="translate({x} {y})"><circle cx="-10" cy="16" r="11" fill="none" stroke="{c}" stroke-width="10"/><path d="M1 16V-28Q5 -10 24 -9" stroke="{c}" stroke-width="10" fill="none"/></g>' for x,y,c in[(-4,-2,'#25F4EE'),(4,3,'#FE2C55'),(0,0,'#fff')]),
'twitch':'<path d="M-40 -46H44V14L20 38H4L-12 50V38H-40Z" fill="#9146FF" stroke="#9146FF" stroke-width="4" stroke-linejoin="round"/><path d="M-4 -24V2M20 -24V2" stroke="#fff" stroke-width="10"/>',
'kick':'<path d="M-44 -44H-12V-22H0V-34H12V-46H46V-14H34V-2H22V4H34V16H46V46H12V34H0V24H-12V44H-44Z" fill="#53FC18" stroke="#101114" stroke-width="0"/>',
'youtube':'<rect x="-50" y="-36" width="100" height="72" rx="21" fill="#FF1F3D"/><path d="M-13 -18L20 0L-13 18Z" fill="#fff" stroke="#fff" stroke-width="5" stroke-linejoin="round"/>',
'acfun':'<path d="M0 -40L46 38H-46Z" fill="#FD4C5D" stroke="#FD4C5D" stroke-width="14" stroke-linejoin="round"/><path d="M0 -14L18 24H-18Z" fill="#fff" stroke="#fff" stroke-width="4" stroke-linejoin="round"/>',
'kuaishou':'<circle cx="-20" cy="-26" r="17" fill="none" stroke="#FF5A1F" stroke-width="11"/><circle cx="20" cy="-22" r="21" fill="none" stroke="#FF5A1F" stroke-width="11"/><rect x="-24" y="4" width="68" height="42" rx="14" fill="#FF5A1F"/><path d="M-24 18L-46 8V44L-24 33Z" fill="#FF5A1F" stroke="#FF5A1F" stroke-width="6" stroke-linejoin="round"/>',
'yy':'<circle cx="-30" cy="-30" r="17" fill="#FFD400"/><circle cx="30" cy="-30" r="17" fill="#FFD400"/><circle r="44" fill="#FFD400"/>'+eyes(-4,16,6.5,K)+'<path d="M-14 16Q0 30 14 16" stroke="#101114" stroke-width="7" fill="none" stroke-linecap="round"/>',
'tiktok':'<rect x="-46" y="-46" width="92" height="92" rx="28" fill="#0FD8D2"/><path d="M-46 18V18A28 28 0 0 0 -18 46H18A28 28 0 0 0 46 18V-18Z" fill="#FE2C55"/><circle cx="-8" cy="15" r="11" fill="none" stroke="#fff" stroke-width="10"/><path d="M3 15V-28Q7 -11 25 -9" stroke="#fff" stroke-width="10" fill="none"/>',
'rumble':'<path d="M-32 -42Q-14 -50 26 -22Q60 0 26 22Q-14 50 -32 42Q-46 0 -32 -42Z" fill="#74C43C"/><path d="M-12 -18L20 0L-12 18Z" fill="#fff" stroke="#fff" stroke-width="6" stroke-linejoin="round"/>',
'cctv':'<path d="M0 -50V-30M-32 46L0 -30L32 46M-20 16H20" stroke="#D9001B" stroke-width="10" fill="none" stroke-linecap="round" stroke-linejoin="round"/><circle cy="-8" r="16" fill="#D9001B"/><path d="M-26 -44Q-38 -30 -26 -16M26 -44Q38 -30 26 -16" stroke="#D9001B" stroke-width="7" fill="none" stroke-linecap="round"/>',
'migu':'<circle r="47" fill="#F0278A"/><path d="M-24 20V-14Q-12 -26 0 -4Q12 -26 24 -14V20" stroke="#fff" stroke-width="12" fill="none" stroke-linecap="round" stroke-linejoin="round"/>',
'xiaohongshu':'<path d="M0 -26Q-22 -44 -48 -34V30Q-22 22 0 40Q22 22 48 30V-34Q22 -44 0 -26Z" fill="#FF2442"/><path d="M0 -20V32M-34 -16Q-22 -18 -14 -12M-34 4Q-22 2 -14 8M34 -16Q22 -18 14 -12M34 4Q22 2 14 8" stroke="#fff" stroke-width="6" stroke-linecap="round" fill="none"/>',
'qqsports':'<circle r="47" fill="#1E80FF"/><path d="M-47 0H47M0 -47V47M-32 -34Q-6 0 -32 34M32 -34Q6 0 32 34" stroke="#fff" stroke-width="6.5" fill="none"/>',
'espn':'<path d="M-34 -44H48L44 -24H-10L-13 -9H40L31 44H-48L-44 24H8L11 9H-42Z" fill="#E0142C"/>'}
def body(n,c):
    return {'youtube':f'<rect x="-50" y="-38" width="100" height="76" rx="24" fill="{c}"/>',
    'douyu':f'<path d="M-50 0C-40 -36 8 -44 27 -9L41 -25C48 -32 56 -27 53 -18Q48 0 53 18C56 27 48 32 41 25L27 9C8 44 -40 36 -50 0Z" fill="{c}"/><path d="M-22 -22C-16 -46 4 -52 16 -47C11 -40 12 -30 14 -20Z" fill="{c}" stroke="{c}" stroke-width="5" stroke-linejoin="round"/>',
    'kick':f'<path d="M-40 -46H-14V-20H0V-33H13V-46H44V-15H31V-2H25V2H31V15H44V46H13V33H0V20H-14V46H-40Z" fill="{c}" stroke="{c}" stroke-width="8" stroke-linejoin="round"/>',
    'bilibili':f'<path d="M-22 -46L-11 -30M22 -46L11 -30" stroke="{c}" stroke-width="11" stroke-linecap="round"/><rect x="-49" y="-33" width="98" height="78" rx="23" fill="{c}"/>',
    'twitch':f'<path d="M-38 -44H42V10L18 34H2L-14 48V34H-38Z" fill="{c}" stroke="{c}" stroke-width="10" stroke-linejoin="round"/>'}[n]
def plain(n,h):
    return {'youtube':f'<path d="M-12 -18L20 0L-12 18Z" fill="{h}" stroke="{h}" stroke-width="7" stroke-linejoin="round"/>',
    'douyu':f'<circle cx="-22" cy="-4" r="8.5" fill="{h}"/>','kick':'',
    'bilibili':f'<path d="M-20 -3V13M20 -3V13" stroke="{h}" stroke-width="12" stroke-linecap="round"/>',
    'twitch':f'<path d="M-6 -22V4M20 -22V4" stroke="{h}" stroke-width="12" stroke-linecap="round"/>'}[n]

# Where the middle of a shape really is, so that it sits on its orbit.
MID = dict(youtube=(0, 0), douyu=(-2, 5), kick=(-2, 0), bilibili=(0, 3), twitch=(-2, -1))
def moon(n, a, r, q, tilt, hole):
    x, y = P(a, r); art = f'<g transform="translate({MID[n][0]} {MID[n][1]})">{body(n, C[n])}{plain(n, hole)}</g>' if n in C else S[n]
    return f'<g transform="translate({x:.1f} {y:.1f}) rotate({tilt}) scale({q / 50:.3f})" fill="none">{art}</g>'
def orbit(r, w, moons, ink, hole, air=18, only=None):
    """A ring that opens for each of its moons: (name, angle, size, tilt). `only='ring'` leaves the moons out."""
    s = sorted((a % 360, n, q, t) for n, a, q, t in moons); out = ''
    for k, (a, _, q, _) in enumerate(s):
        b, _, p, _ = s[(k + 1) % len(s)]; b += 0 if k + 1 < len(s) else 360; gap = lambda q: math.degrees((q + w / 2 + air) / r)
        out += f'<path d="{arc(a + gap(q), b - gap(p), r)}" fill="none" stroke="{ink}" stroke-width="{w}" stroke-linecap="round"/>'
    return out if only else out + ''.join(moon(n, a, r, q, t, hole) for a, n, q, t in s)
def lamp(dark, k=1.0):
    blur = lambda i, s: f'<filter id="b{i}" x="-150%" y="-150%" width="400%" height="400%"><feGaussianBlur stdDeviation="{s}"/></filter>'
    R = 152; f = lambda i: f'filter="url(#b{i})"'
    glow = solid(112, 32, '#C4000F', f(1)) + solid(92, 22, '#FF1F2D', f(2) + ' opacity=".95"') + solid(75, 12, '#FF5A5F', f(3))
    edge = f'<circle cx="512" cy="512" r="{R - 6}" fill="none" stroke="#fff" stroke-width="12"/>' if dark else ''
    return f'<g transform="translate(512 512) scale({k}) translate(-512 -512)"><defs>{blur(1, 36)}{blur(2, 17)}{blur(3, 6)}<clipPath id="p"><circle cx="512" cy="512" r="{R - (6 if dark else 0)}"/></clipPath></defs><circle cx="512" cy="512" r="{R}" fill="#0C0C0F"/><g clip-path="url(#p)">{glow}</g>{edge}{solid(68, 9, W)}</g>'
def mark(dark, hole=None):
    ink = W if dark else K; hole = hole or (NIGHT if dark else W)
    return orbit(392, 42, [('youtube', -52, 94, 10), ('douyu', 150, 96, 34)], ink, hole) + orbit(262, 26, [('kick', 200, 62, -10), ('bilibili', 20, 70, 12), ('twitch', 95, 60, 8)], ink, hole) + lamp(dark)
# The mark that moves, at the head of a page. The orbits turn at their own speed, so the moons are a little smaller than in the
# icon and the inner orbit is closer: any two can pass each other.
MOVING = [(392, 42, [('youtube', -52, 79, 10), ('douyu', 150, 82, 34)]), (240, 26, [('kick', 200, 55, -10), ('bilibili', 20, 66, 12), ('twitch', 95, 56, 8)])]
def galaxy(dark):
    ink = W if dark else K; hole = NIGHT if dark else W
    put = lambda names, q, start: [(n, start + k * 360 / len(names), q, 0) for k, n in enumerate(names)]
    return (orbit(226, 15, put(['bilibili', 'twitch', 'douyu', 'huya', 'kick'], 46, -50), ink, hole, 12) + orbit(332, 15, put(['youtube', 'douyin', 'acfun', 'yy', 'tiktok'], 44, -84), ink, hole, 12)
            + orbit(438, 15, put(['kuaishou', 'cctv', 'xiaohongshu', 'migu', 'rumble', 'qqsports', 'espn'], 44, -64), ink, hole, 12) + lamp(dark, .84))

EDGE = next(p for p in ('C:/Program Files (x86)/Microsoft/Edge/Application/msedge.exe', 'C:/Program Files/Google/Chrome/Application/chrome.exe') if os.path.exists(p))
TMP = tempfile.mkdtemp()
def browser(page, *args):
    path = os.path.join(TMP, 'page.html'); open(path, 'w', encoding='utf8').write('<!doctype html><meta charset=utf8><style>body{margin:0}</style>' + page)
    return subprocess.run([EDGE, '--headless=new', '--disable-gpu', '--hide-scrollbars', '--allow-file-access-from-files', f'--user-data-dir={TMP}/profile', *args, 'file:///' + path.replace('\\', '/')], capture_output=True, timeout=60).stdout.decode('utf8', 'ignore')
def paint(svg, file, w, h=None, clear=True, mode=None):
    """Twice the size first, then down: the browser alone leaves small shapes rough."""
    h = h or w; big = os.path.join(TMP, 'big.png')
    browser(svg, f'--window-size={w * 2},{h * 2}', f'--screenshot={big}', *(['--default-background-color=00000000'] if clear else []))
    im = Image.open(big).convert('RGBA').crop((0, 0, w * 2, h * 2)).resize((w, h), Image.LANCZOS); im = im if clear else im.convert('RGB')
    im = im.convert(mode) if mode else im; os.makedirs(os.path.dirname(file), exist_ok=True); im.save(file); print(os.path.relpath(file, APP), im.size)
def pair(name):
    low = name.lower()
    open(os.path.join(ART, name + '.imageset', 'Contents.json'), 'w', newline='\n').write('{"images": [{"filename": "%s.png", "idiom": "universal"}, {"appearances": [{"appearance": "luminosity", "value": "dark"}], "filename": "%s-dark.png", "idiom": "universal"}], "info": {"author": "xcode", "version": 1}}' % (low, low))
def sheet(inner, w, box='0 0 1024 1024', h=None): return f'<svg xmlns="http://www.w3.org/2000/svg" width="{w}" height="{h or w}" viewBox="{box}" style="display:block">{inner}</svg>'
TIGHT = '66 66 892 892'; LAMP = 320; ROOM = 950      # room for a moon at the very side

def lettering(high=140):
    """The name as outlines, spaced by the browser with the font's own kerning. The dot of the i is kept apart: it is the lamp."""
    font = instantiateVariableFont(TTFont(os.path.join(HERE, 'Outfit.ttf')), {'wght': 800}); file = os.path.join(TMP, 'O.ttf'); font.save(file)
    out = browser("""<style>@font-face{font-family:O;src:url(O.ttf)}p{font:1000px O;margin:0;white-space:nowrap;width:9000px}</style><p id=p>LiveRadar</p><script>document.fonts.load('1000px O').then(()=>{const t=p.firstChild,r=document.createRange();
      document.title=[...t.data].map((_,k)=>{r.setStart(t,k);r.setEnd(t,k+1);return r.getBoundingClientRect().x}).join(',')+(document.fonts.check('1000px O')?'':'!')})</script>""", '--virtual-time-budget=5000', '--dump-dom')
    xs = [float(x) for x in re.search(r'<title>([\d.,]+)</title>', out).group(1).split(',')]
    glyphs = font.getGlyphSet(); names = font.getBestCmap(); k = 1000 / font['head'].unitsPerEm; ink = []; dot = None
    for ch, x in zip('LiveRadar', xs):
        pen = DecomposingRecordingPen(glyphs); glyphs[names[ord(ch)]].draw(pen); rings = []
        for op, a in pen.value:
            if op == 'moveTo': ring = [a[0]]
            elif op == 'lineTo': ring.append(a[0])
            elif op == 'qCurveTo':
                pts = list(a); start = ring[-1]
                for j in range(len(pts) - 1):
                    c = pts[j]; e = pts[-1] if j == len(pts) - 2 else ((pts[j][0] + pts[j + 1][0]) / 2, (pts[j][1] + pts[j + 1][1]) / 2)
                    ring += [((1 - t) ** 2 * start[0] + 2 * t * (1 - t) * c[0] + t * t * e[0], (1 - t) ** 2 * start[1] + 2 * t * (1 - t) * c[1] + t * t * e[1]) for t in (i / 7 for i in range(1, 8))]; start = e
            elif op == 'closePath': rings.append([(x + px * k, py * k) for px, py in ring])
        area = lambda r: sum(p[0] * q[1] - q[0] * p[1] for p, q in zip(r, r[1:] + r[:1])) / 2
        if ch == 'i' and not dot: rings.sort(key=lambda r: max(p[1] for p in r)); dot = Polygon(rings.pop()).bounds
        solidpart = unary_union([Polygon(r).buffer(0) for r in rings if area(r) < 0]); holes = [Polygon(r).buffer(0) for r in rings if area(r) > 0]
        ink.append(solidpart.difference(unary_union(holes)) if holes else solidpart)
    x0 = min(g.bounds[0] for g in ink); x1 = max(g.bounds[2] for g in ink); y0 = min(g.bounds[1] for g in ink); y1 = max([dot[3]] + [g.bounds[3] for g in ink]); s = high / (y1 - y0)
    at = lambda p: ((p[0] - x0) * s, (y1 - p[1]) * s)
    rings = [[at(p) for p in list(r.simplify(.6).coords)[:-1]] for g in ink for part in getattr(g, 'geoms', [g]) for r in [part.exterior, *part.interiors]]
    return rings, at(((dot[0] + dot[2]) / 2, (dot[1] + dot[3]) / 2)), (dot[2] - dot[0]) / 2 * s, (x1 - x0) * s, high
def word(shape, ink):
    rings, d, r, w, h = shape
    return f'<path fill="{ink}" fill-rule="evenodd" d="' + ''.join('M' + 'L'.join('%.2f %.2f' % p for p in ring) + 'Z' for ring in rings) + f'"/><circle cx="{d[0]:.2f}" cy="{d[1]:.2f}" r="{r:.2f}" fill="#FF2A35"/>'

if __name__ == '__main__':
    shape = lettering(); rings, d, r, w, h = shape
    with open(os.path.join(APP, 'UI', 'BrandShapes.swift'), 'w', encoding='utf8', newline='\n') as f:
        f.write('import CoreGraphics\n\n/// Written by `Support/Logo/brand.py`. Change it there.\nenum BrandShapes {\n' + f'    static let size = CGSize(width: {w:.1f}, height: {h})\n    static let dot = CGPoint(x: {d[0]:.1f}, y: {d[1]:.1f})\n    static let radius: CGFloat = {r:.1f}\n    static let letters: [[(CGFloat, CGFloat)]] = [\n'
                + '\n'.join('        [' + ', '.join(f'({x:.1f}, {y:.1f})' for x, y in ring) + '],' for ring in rings) + '\n    ]\n'
                + '    /// Everything in the mark is given for a mark one wide: angle, distance from the middle, and side of the picture.\n    static let lamp: CGFloat = %.4f\n' % (LAMP / ROOM)
                + '    static let moons: [[(name: String, angle: CGFloat, radius: CGFloat, side: CGFloat)]] = [\n' + '\n'.join('        [' + ', '.join(f'("Moon-{n}", {a}, {r / ROOM:.4f}, {q * 2.6 / ROOM:.4f})' for n, a, q, _ in ms) + '],' for r, _, ms in MOVING) + '\n    ]\n}\n')
    icon = lambda dark: sheet(f'<rect width="1024" height="1024" fill="{NIGHT if dark else PAPER}"/>' + mark(dark, NIGHT if dark else PAPER), 2048)
    at = lambda *p: os.path.join(ART, *p)
    paint(icon(False), at('AppIcon.appiconset', 'icon.png'), 1024, clear=False); paint(icon(True), at('AppIcon.appiconset', 'icon-dark.png'), 1024, clear=False); paint(icon(True), at('AppIcon.appiconset', 'icon-tinted.png'), 1024, clear=False, mode='L')
    for dark, tail in ((False, ''), (True, '-dark')):
        ink, hole = (W, NIGHT) if dark else (K, W)
        part = lambda name, art, w, box: (paint(sheet(art, w * 2, box), at(name + '.imageset', name.lower() + tail + '.png'), w), pair(name))
        for k, (r, wide, ms) in enumerate(MOVING):
            part(f'Orbit-{k}', orbit(r, wide, ms, ink, hole, only='ring'), 280, f'{512 - ROOM / 2} {512 - ROOM / 2} {ROOM} {ROOM}')
            for n, a, q, t in ms: (x, y), b = P(a, r), q * 1.3; part('Moon-' + n, moon(n, a, r, q, t, hole), 80, f'{x - b:.2f} {y - b:.2f} {2 * b:.2f} {2 * b:.2f}')
        part('Lamp', lamp(dark), 120, f'{512 - LAMP / 2} {512 - LAMP / 2} {LAMP} {LAMP}')
        paint(sheet(galaxy(dark), 2160, '22 22 980 980'), at('Galaxy.imageset', f'galaxy{tail}.png'), 1080)
        # The mark over the name, 200 points wide.
        paint(sheet(f'<g transform="translate(120 0) scale({360 / 892}) translate(-66 -66)">{mark(dark)}</g><g transform="translate(50 408) scale({500 / w})">{word(shape, W if dark else K)}</g>', 1200, '0 0 600 510', 1020), at('Launch.imageset', f'launch{tail}@3x.png'), 600, 510)
