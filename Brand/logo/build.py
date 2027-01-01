"""Writes the final Polykit logo files from shapes.py. Run: python3 build.py"""
import os, sys
here = os.path.dirname(os.path.abspath(__file__)); sys.dont_write_bytecode = True
sys.path.insert(0, here)
import shapes as b
from math import cos, sin, radians
RED, INK, WHITE = "#E33220", "#1E1413", "#FFFFFF"

def small():
    # Small cut for 32 px and below: three thicker blades, 45 degrees apart.
    px, py, w, L = 52, 204, 46, 188; h = w/2; out = []
    t = lambda pts, a: [(px+x*cos(radians(a))-y*sin(radians(a)), py+x*sin(radians(a))+y*cos(radians(a))) for x, y in pts]
    tips = [([(26,-h),(L,-h),(L,h),(26,h)], [0,h-.01,h-.01,0]), ([(26,-h),(L-h*1.1,-h),(L+4,0),(L-h*1.1,h),(26,h)], [0,5,5,5,0]), ([(26,-h),(L,-h),(L-w,h),(26,h)], [0,6,6,0])]
    for a, (q, r) in zip((-90,-45,0), tips): out.append(b.poly(t(q, a), r))
    return out + [b.circle(px, py, 38), b.hole(px, py, 16)]

p = lambda d, f: f'<path fill="{f}" d="{"".join(d)}"/>'
def save(name, body, w=256, h=256):
    open(os.path.join(here, name), "w").write(f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {w} {h}" width="{w}" height="{h}" role="img" aria-labelledby="t">\n  <title id="t">Polykit</title>\n  {body}\n</svg>\n')
def icon(name, plate, pivot=None, edge=False, mark=None):
    m = 540/224; x, y = 512-136*m, 512-126*m
    body = f'<rect x="100" y="100" width="824" height="824" rx="186" fill="{plate}"/>'
    if edge: body += '<rect x="105" y="105" width="814" height="814" rx="181" fill="none" stroke="#FFFFFF" stroke-opacity=".16" stroke-width="10"/>'
    dot = p([b.circle(52, 204, 13)], pivot) if pivot else ""
    save(name, body + f'<g transform="translate({x:.2f} {y:.2f}) scale({m:.5f})">{p(mark or b.tool(), WHITE)}{dot}</g>', 1024, 1024)

for n, c in (("red", RED), ("black", "#000000"), ("white", WHITE)): save(f"mark-{n}.svg", p(b.tool(), c)); save(f"mark-small-{n}.svg", p(small(), c))
save("mark-dark.svg", p(b.tool(), WHITE) + p([b.circle(52, 204, 13)], RED))
word, x = b.word(276)
for n, m, c in (("light", RED, INK), ("dark", WHITE, WHITE), ("black", "#000000", "#000000")):
    dot = p([b.circle(52, 204, 13)], RED) if n == "dark" else ""
    save(f"lockup-{n}.svg", p(b.tool(), m) + dot + p(word, c), round(x+16))
icon("app-icon.svg", RED); icon("app-icon-dark.svg", INK, RED, True)
icon("app-icon-small.svg", RED, mark=small()); icon("app-icon-dark-small.svg", INK, edge=True, mark=small())
